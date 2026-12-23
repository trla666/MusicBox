import Foundation
import JavaScriptCore

/// 一个洛雪音源脚本的运行沙盒。
/// 负责：注入 lx 对象、补齐脚本需要的浏览器 API、把 lx.request 桥到 URLSession。
final class JSSandbox {

    private let context: JSContext
    private var requestHandler: JSValue?

    /// 脚本上报 inited 时回调（sources 字典）
    var onInited: (([String: Any]) -> Void)?
    /// 脚本 console 输出
    var onLog: ((String) -> Void)?
    /// 脚本异常
    var onError: ((String) -> Void)?

    private(set) var isReady = false

    private static let mobileUA = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

    init?() {
        guard let ctx = JSContext() else { return nil }
        context = ctx
        setupBridge()
        evalBootstrap()
    }

    // MARK: - 桥接

    private func setupBridge() {
        context.exceptionHandler = { [weak self] _, exception in
            let message = exception?.toString() ?? "unknown"
            self?.onError?("JS 异常: \(message)")
        }

        let nativeOn: @convention(block) (String, JSValue) -> Void = { [weak self] name, handler in
            guard let self else { return }
            if name == "request" {
                self.requestHandler = handler
            }
        }
        context.setObject(nativeOn, forKeyedSubscript: "__nativeOn__" as NSString)

        let nativeSend: @convention(block) (String, String) -> Void = { [weak self] name, json in
            guard let self else { return }
            if name == "inited" {
                self.handleInited(json)
            }
        }
        context.setObject(nativeSend, forKeyedSubscript: "__nativeSend__" as NSString)

        let nativeRequest: @convention(block) (String, String, JSValue) -> Void = { [weak self] url, options, callback in
            guard let self else { return }
            self.performRequest(urlString: url, optionsJSON: options, callback: callback)
        }
        context.setObject(nativeRequest, forKeyedSubscript: "__nativeRequest__" as NSString)

        let nativeTimer: @convention(block) (Int, Double) -> Void = { [weak self] id, delay in
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, delay) / 1000.0) {
                guard let self else { return }
                let fire = self.context.objectForKeyedSubscript("__fireTimer__")
                _ = fire?.call(withArguments: [id])
            }
        }
        context.setObject(nativeTimer, forKeyedSubscript: "__nativeSetTimer__" as NSString)

        let nativeBtoa: @convention(block) (String) -> String = { text in
            Data(text.utf8).base64EncodedString()
        }
        context.setObject(nativeBtoa, forKeyedSubscript: "__nativeBtoa__" as NSString)

        let nativeAtob: @convention(block) (String) -> String = { text in
            guard let data = Data(base64Encoded: text) else { return "" }
            return String(data: data, encoding: .utf8) ?? ""
        }
        context.setObject(nativeAtob, forKeyedSubscript: "__nativeAtob__" as NSString)

        let nativeLog: @convention(block) (String) -> Void = { [weak self] line in
            self?.onLog?(line)
        }
        context.setObject(nativeLog, forKeyedSubscript: "__nativeLog__" as NSString)
    }

    private func evalBootstrap() {
        context.evaluateScript(Self.bootstrap)
    }

    // MARK: - 加载脚本

    /// 加载音源脚本，返回是否成功上报 inited
    @discardableResult
    func load(script: String, name: String) -> Bool {
        context.evaluateScript(script)

        // 脚本加载期的异常必须抓出来落盘，否则只看到一句 |this| is not a Promise
        if let exception = context.exception {
            let message = exception.toString() ?? "未知异常"
            let stack = exception.objectForKeyedSubscript("stack")?.toString() ?? ""
            onError?("JS 异常：\(message)")
            Diagnostics.error("脚本.加载异常", "\(name) → \(message)")
            if !stack.isEmpty {
                Diagnostics.log("脚本.堆栈", String(stack.prefix(1500)))
            }
            context.exception = nil
        }

        if !isReady {
            onError?("脚本未上报 inited：\(name)")
            Diagnostics.error("脚本.未初始化", name)
        }
        return isReady
    }

    private func handleInited(_ json: String) {
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            onError?("inited 数据无法解析")
            return
        }
        isReady = true
        let sources = object["sources"] as? [String: Any] ?? [:]
        onInited?(sources)
    }

    // MARK: - 网络桥

    private func performRequest(urlString: String, optionsJSON: String, callback: JSValue) {
        guard let url = URL(string: urlString) else {
            invokeCallback(callback, errorMessage: "invalid url", responseJSON: nil)
            return
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 15

        if let data = optionsJSON.data(using: .utf8),
           let options = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let method = options["method"] as? String, !method.isEmpty {
                request.httpMethod = method.uppercased()
            }
            if let headers = options["headers"] as? [String: Any] {
                for (key, value) in headers {
                    request.setValue(String(describing: value), forHTTPHeaderField: key)
                }
            }
            if let body = options["body"] as? String, !body.isEmpty {
                request.httpBody = body.data(using: .utf8)
            }
            if let timeout = options["timeout"] as? Double, timeout > 0 {
                request.timeoutInterval = max(3, timeout / 1000.0)
            }
        }

        // 有些音源接口对没有 UA 的请求会返回空数据，统一补一个移动端 UA
        if request.value(forHTTPHeaderField: "User-Agent") == nil {
            request.setValue(Self.mobileUA, forHTTPHeaderField: "User-Agent")
        }

        let task = URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            DispatchQueue.main.async {
                guard let self else { return }

                if let error {
                    self.invokeCallback(callback,
                                        errorMessage: error.localizedDescription,
                                        responseJSON: nil)
                    return
                }

                let http = response as? HTTPURLResponse
                let body = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""

                var headers: [String: String] = [:]
                if let all = http?.allHeaderFields {
                    for (key, value) in all {
                        headers[String(describing: key)] = String(describing: value)
                    }
                }

                let payload: [String: Any] = [
                    "body": body,
                    "statusCode": http?.statusCode ?? 0,
                    "url": http?.url?.absoluteString ?? url.absoluteString,
                    "headers": headers
                ]

                guard let jsonData = try? JSONSerialization.data(withJSONObject: payload),
                      let json = String(data: jsonData, encoding: .utf8) else {
                    self.invokeCallback(callback, errorMessage: "response encode failed", responseJSON: nil)
                    return
                }
                self.invokeCallback(callback, errorMessage: nil, responseJSON: json)
            }
        }
        task.resume()
    }

    private func invokeCallback(_ callback: JSValue, errorMessage: String?, responseJSON: String?) {
        guard !callback.isUndefined, !callback.isNull else { return }
        if let errorMessage {
            callback.call(withArguments: [errorMessage, NSNull()])
        } else {
            callback.call(withArguments: [NSNull(), responseJSON ?? "{}"])
        }
        pumpMicrotasks()
    }

    /// 进 JS 空跑一次，把 Promise 的 microtask 队列推完。
    /// JSC 只在 JSLock 释放时排空 microtask，原生回调进来后不泵一下，then 永远不会执行。
    private func pumpMicrotasks() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.context.evaluateScript("void 0")
        }
    }

    // MARK: - 加密档识别

    /// QQ 音乐（以及少数几个平台）会返回自家加密音频格式：
    /// `.mgg` / `.mflac` 是 QMC 加密，AVPlayer 拿到的是一堆噪声；
    /// `.qmc*` / `.bkc*` 同理。这些地址一律视为「没拿到可播地址」，
    /// 让上层换脚本或换平台，而不是硬着头皮播。
    private static let encryptedAudioExtensions: Set<String> = [
        "mgg", "mgg0", "mgg1", "mggl",
        "mflac", "mflac0", "mflac1",
        "qmcflac", "qmc0", "qmc2", "qmc3", "qmcogg", "qmcra",
        "bkcmp3", "bkcflac",
        "tkm"
    ]

    static func encryptedAudioExtension(of url: String) -> String? {
        guard let question = url.firstIndex(of: "?") else {
            let path = url
            let ext = (path as NSString).pathExtension.lowercased()
            return encryptedAudioExtensions.contains(ext) ? ext : nil
        }
        let path = String(url[url.startIndex..<question])
        let ext = (path as NSString).pathExtension.lowercased()
        return encryptedAudioExtensions.contains(ext) ? ext : nil
    }

    // MARK: - 调用 musicUrl

    /// completion(播放地址, 错误说明)
    func requestMusicURL(source: String,
                         musicInfo: [String: Any],
                         quality: String,
                         completion: @escaping (String?, String?) -> Void) {
        guard requestHandler != nil else {
            completion(nil, "脚本没有注册 request")
            return
        }

        let payload: [String: Any] = [
            "action": "musicUrl",
            "source": source,
            "info": [
                "type": quality,
                "musicInfo": musicInfo
            ]
        ]

        guard let payloadData = try? JSONSerialization.data(withJSONObject: payload),
              let payloadJSON = String(data: payloadData, encoding: .utf8) else {
            completion(nil, "参数编码失败")
            return
        }

        let invoke = context.objectForKeyedSubscript("__invokeMusicUrl__")
        guard let promise = invoke?.call(withArguments: [payloadJSON]), promise.isObject else {
            completion(nil, "调用脚本失败")
            return
        }

        let onFulfilled: @convention(block) (String) -> Void = { value in
            let url = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if url.isEmpty {
                completion(nil, "脚本返回空地址")
                return
            }
            // QQ 音乐等平台会回加密档（.mgg / .mflac），播放器解不了。
            // 当成「这一家没给出可播地址」往上抛，让上层继续试下一个脚本，
            // 而不是把加密地址丢给 AVPlayer 播出一个空音轨。
            if let ext = Self.encryptedAudioExtension(of: url) {
                Diagnostics.error("音源脚本", "\(source) 返回加密档 .\(ext)，跳过：\(url.prefix(60))")
                completion(nil, "给的是加密档（.\(ext)），播放器解不了")
                return
            }
            completion(url, nil)
        }

        let onRejected: @convention(block) (String) -> Void = { message in
            completion(nil, message.isEmpty ? "脚本执行失败" : message)
        }

        guard let fulfilled = JSValue(object: onFulfilled, in: context),
              let rejected = JSValue(object: onRejected, in: context) else {
            completion(nil, "回调创建失败")
            return
        }

        // 交给 JS 侧的 __takeResult__ 做 Promise 规范化，
        // 直接调 promise.then 在非真 Promise 上会抛 |this| is not a Promise
        guard let takeResult = context.objectForKeyedSubscript("__takeResult__"),
              !takeResult.isUndefined else {
            completion(nil, "沙盒缺少结果入口")
            return
        }
        _ = takeResult.call(withArguments: [promise, fulfilled, rejected])
        pumpMicrotasks()
    }

    // MARK: - 引导脚本

    private static let bootstrap: String = #"""
    (function() {
      var eventNames = { request: 'request', inited: 'inited' };

      globalThis.__requestHandler__ = null;
      globalThis.__timerFns__ = {};
      globalThis.__timerSeq__ = 1;

      globalThis.__fireTimer__ = function(id) {
        var fn = globalThis.__timerFns__[id];
        delete globalThis.__timerFns__[id];
        if (typeof fn === 'function') {
          try { fn(); } catch (e) { }
        }
      };

      globalThis.setTimeout = function(fn, delay) {
        var id = globalThis.__timerSeq__++;
        var args = Array.prototype.slice.call(arguments, 2);
        globalThis.__timerFns__[id] = function() {
          if (typeof fn === 'function') { fn.apply(null, args); }
        };
        __nativeSetTimer__(id, Math.max(0, Number(delay) || 0));
        return id;
      };

      globalThis.clearTimeout = function(id) {
        delete globalThis.__timerFns__[id];
      };

      globalThis.setInterval = function(fn, delay) {
        return globalThis.setTimeout(fn, delay);
      };

      globalThis.console = {
        log: function() { __nativeLog__(Array.prototype.slice.call(arguments).map(function(v) { return String(v); }).join(' ')); },
        info: function() { __nativeLog__(Array.prototype.slice.call(arguments).map(function(v) { return String(v); }).join(' ')); },
        warn: function() { __nativeLog__(Array.prototype.slice.call(arguments).map(function(v) { return String(v); }).join(' ')); },
        error: function() { __nativeLog__(Array.prototype.slice.call(arguments).map(function(v) { return String(v); }).join(' ')); },
        debug: function() { }
      };

      if (typeof globalThis.btoa !== 'function') {
        globalThis.btoa = function(s) { return __nativeBtoa__(String(s)); };
      }
      if (typeof globalThis.atob !== 'function') {
        globalThis.atob = function(s) { return __nativeAtob__(String(s)); };
      }

      function __utf8ToBinary__(str) {
        var out = '', i = 0;
        while (i < str.length) {
          var c = str.charCodeAt(i++);
          if (c < 0x80) { out += String.fromCharCode(c); }
          else if (c < 0x800) { out += String.fromCharCode(0xC0 | (c >> 6), 0x80 | (c & 0x3F)); }
          else if (c >= 0xD800 && c <= 0xDBFF && i < str.length) {
            var c2 = str.charCodeAt(i++);
            var cp = 0x10000 + ((c - 0xD800) << 10) + (c2 - 0xDC00);
            out += String.fromCharCode(0xF0 | (cp >> 18), 0x80 | ((cp >> 12) & 0x3F), 0x80 | ((cp >> 6) & 0x3F), 0x80 | (cp & 0x3F));
          } else {
            out += String.fromCharCode(0xE0 | (c >> 12), 0x80 | ((c >> 6) & 0x3F), 0x80 | (c & 0x3F));
          }
        }
        return out;
      }
      function __binaryToUtf8__(bin) {
        var out = '', i = 0;
        while (i < bin.length) {
          var c = bin.charCodeAt(i++);
          if (c < 0x80) { out += String.fromCharCode(c); }
          else if (c >= 0xC0 && c < 0xE0) { out += String.fromCharCode(((c & 0x1F) << 6) | (bin.charCodeAt(i++) & 0x3F)); }
          else if (c >= 0xE0 && c < 0xF0) { out += String.fromCharCode(((c & 0x0F) << 12) | ((bin.charCodeAt(i++) & 0x3F) << 6) | (bin.charCodeAt(i++) & 0x3F)); }
          else {
            var cp = ((c & 0x07) << 18) | ((bin.charCodeAt(i++) & 0x3F) << 12) | ((bin.charCodeAt(i++) & 0x3F) << 6) | (bin.charCodeAt(i++) & 0x3F);
            cp -= 0x10000;
            out += String.fromCharCode(0xD800 + (cp >> 10), 0xDC00 + (cp & 0x3FF));
          }
        }
        return out;
      }
      var __B64__ = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
      function __binaryToBase64__(bin) {
        var out = '', i = 0;
        for (; i + 2 < bin.length; i += 3) {
          var n = (bin.charCodeAt(i) << 16) | (bin.charCodeAt(i + 1) << 8) | bin.charCodeAt(i + 2);
          out += __B64__[(n >> 18) & 63] + __B64__[(n >> 12) & 63] + __B64__[(n >> 6) & 63] + __B64__[n & 63];
        }
        var rest = bin.length - i;
        if (rest === 1) {
          var a = bin.charCodeAt(i) << 16;
          out += __B64__[(a >> 18) & 63] + __B64__[(a >> 12) & 63] + '==';
        } else if (rest === 2) {
          var b = (bin.charCodeAt(i) << 16) | (bin.charCodeAt(i + 1) << 8);
          out += __B64__[(b >> 18) & 63] + __B64__[(b >> 12) & 63] + __B64__[(b >> 6) & 63] + '=';
        }
        return out;
      }
      function __base64ToBinary__(b64) {
        var clean = String(b64).replace(/[^A-Za-z0-9+/=]/g, '');
        var out = '', i = 0;
        for (; i < clean.length; i += 4) {
          var c1 = __B64__.indexOf(clean.charAt(i));
          var c2 = __B64__.indexOf(clean.charAt(i + 1));
          var c3 = __B64__.indexOf(clean.charAt(i + 2));
          var c4 = __B64__.indexOf(clean.charAt(i + 3));
          var n = (c1 << 18) | (c2 << 12) | ((c3 & 63) << 6) | (c4 & 63);
          out += String.fromCharCode((n >> 16) & 0xFF);
          if (clean.charAt(i + 2) !== '=') out += String.fromCharCode((n >> 8) & 0xFF);
          if (clean.charAt(i + 3) !== '=') out += String.fromCharCode(n & 0xFF);
        }
        return out;
      }
      function __binaryToHex__(bin) {
        var out = '';
        for (var i = 0; i < bin.length; i++) {
          var h = bin.charCodeAt(i).toString(16);
          out += h.length === 1 ? '0' + h : h;
        }
        return out;
      }
      function __hexToBinary__(hex) {
        var out = '';
        var text = String(hex);
        for (var i = 0; i + 1 < text.length; i += 2) out += String.fromCharCode(parseInt(text.substr(i, 2), 16));
        return out;
      }

      // 真正的请求实现：纯回调式
      globalThis.__doRequest__ = function(url, options, callback) {
        var method = 'GET', headers = {}, bodyText = null, timeoutMs = 12000;
        try {
          if (options && typeof options === 'object') {
            method = String(options.method || 'GET').toUpperCase();
            headers = options.headers || {};
            timeoutMs = Number(options.timeout) || 12000;
            if (typeof options.body === 'string') {
              bodyText = options.body;
            } else if (options.body && typeof options.body === 'object') {
              bodyText = JSON.stringify(options.body);
              if (!headers['Content-Type'] && !headers['content-type']) headers['Content-Type'] = 'application/json';
            } else if (options.form && typeof options.form === 'object') {
              var parts = [];
              for (var k in options.form) {
                if (!Object.prototype.hasOwnProperty.call(options.form, k)) continue;
                var v = options.form[k];
                parts.push(encodeURIComponent(k) + '=' + encodeURIComponent(typeof v === 'object' ? JSON.stringify(v) : String(v)));
              }
              bodyText = parts.join('&');
              if (!headers['Content-Type'] && !headers['content-type']) headers['Content-Type'] = 'application/x-www-form-urlencoded';
            }
          }
        } catch (e) { }

        __nativeRequest__(String(url), JSON.stringify({
          method: method,
          headers: headers,
          body: bodyText,
          timeout: timeoutMs,
          follow_max: Number(options && options.follow_max) || 5
        }), function(errMsg, resJson) {
          if (errMsg) {
            callback(new Error(String(errMsg)), null, null);
            return;
          }
          var raw = null;
          try { raw = JSON.parse(resJson || '{}'); } catch (e) { raw = {}; }
          var bodyTextOut = String(raw.body || '');
          var parsed = bodyTextOut;
          var head = bodyTextOut.replace(/^\s+/, '').charAt(0);
          if (head === '{' || head === '[') {
            try { parsed = JSON.parse(bodyTextOut); } catch (e) { parsed = bodyTextOut; }
          }
          var resp = {
            statusCode: raw.statusCode || 0,
            headers: raw.headers || {},
            url: raw.url || String(url),
            raw: bodyTextOut,
            body: parsed,
            bytes: null
          };
          callback(null, resp, parsed);
        });
      };

      globalThis.lx = {
        EVENT_NAMES: eventNames,
        env: 'mobile',
        version: '2.0.0',
        utils: {
          buffer: {
            from: function(input, format) {
              var text = (typeof input === 'string') ? input : String(input);
              var bin;
              if (format === 'hex') bin = __hexToBinary__(text);
              else if (format === 'base64') bin = __base64ToBinary__(text);
              else bin = __utf8ToBinary__(text);
              var arr = new Uint8Array(bin.length);
              for (var i = 0; i < bin.length; i++) arr[i] = bin.charCodeAt(i) & 0xFF;
              return arr;
            },
            bufToString: function(buf, format) {
              var bin = '';
              for (var i = 0; i < buf.length; i++) bin += String.fromCharCode(buf[i] & 0xFF);
              if (format === 'hex') return __binaryToHex__(bin);
              if (format === 'base64') return __binaryToBase64__(bin);
              return __binaryToUtf8__(bin);
            }
          }
        },
        // 双模式：传了 callback 就走回调；没传就返回 Promise
        // 新脚本（墨澜 / 豆包聚合）都是按 Promise 用的，只给回调会抛 |this| is not a Promise
        request: function(url, options, callback) {
          if (typeof callback !== 'function') {
            return new Promise(function(resolve, reject) {
              globalThis.__doRequest__(url, options, function(err, resp) {
                if (err) { reject(err); } else { resolve(resp); }
              });
            });
          }
          globalThis.__doRequest__(url, options, callback);
        },
        on: function(name, handler) {
          if (name === eventNames.request) {
            globalThis.__requestHandler__ = handler;
          }
          __nativeOn__(String(name), handler);
        },
        send: function(name, data) {
          var json = '{}';
          try { json = JSON.stringify(data || {}); } catch (e) { }
          __nativeSend__(String(name), json);
        }
      };

      // 统一取结果：无论脚本返回真 Promise、自定义 thenable 还是字符串，都规范成回调
      globalThis.__takeResult__ = function(promise, onOk, onErr) {
        var fail = function(err) {
          var msg = String((err && (err.message || err)) || '脚本执行失败');
          try { onErr(msg); } catch (e) { }
        };
        try {
          Promise.resolve(promise).then(function(v) {
            var text = (v === null || v === undefined) ? '' : String(v);
            try { onOk(text); } catch (e) { }
          }, fail);
        } catch (e) {
          fail(e);
        }
      };

      globalThis.__invokeMusicUrl__ = function(payloadJson) {
        return new Promise(function(resolve, reject) {
          if (typeof globalThis.__requestHandler__ !== 'function') {
            reject(new Error('脚本没有注册 request'));
            return;
          }
          var payload = null;
          try { payload = JSON.parse(payloadJson); }
          catch (e) { reject(new Error('参数解析失败')); return; }

          var result = null;
          try {
            result = globalThis.__requestHandler__(payload);
          } catch (e) {
            reject(new Error(String((e && e.message) || e)));
            return;
          }

          if (result && typeof result.then === 'function') {
            // 用 Promise.resolve 规范化：脚本可能返回自定义 thenable，
            // 直接调 .then 会触发 JSC 的 |this| is not a Promise
            try {
              Promise.resolve(result).then(resolve, function(err) {
                reject(new Error(String((err && (err.message || err)) || '脚本执行失败')));
              });
            } catch (e) {
              try {
                result.then(resolve, reject);
              } catch (e2) {
                reject(new Error(String((e2 && e2.message) || e2)));
              }
            }
          } else if (typeof result === 'string' && result.length > 0) {
            resolve(result);
          } else if (result && typeof result === 'object' && typeof result.url === 'string' && result.url.length > 0) {
            resolve(result.url);
          } else {
            reject(new Error('脚本没有返回可用地址'));
          }
        });
      };
    })();
    """#
}
