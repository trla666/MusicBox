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
        if !isReady {
            onError?("脚本未上报 inited：\(name)")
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
    }

    // MARK: - 调用 musicUrl

    func requestMusicURL(source: String,
                         musicInfo: [String: Any],
                         quality: String,
                         completion: @escaping (Result<String, String>) -> Void) {
        guard requestHandler != nil else {
            completion(.failure("脚本没有注册 request"))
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
            completion(.failure("参数编码失败"))
            return
        }

        let invoke = context.objectForKeyedSubscript("__invokeMusicUrl__")
        guard let promise = invoke?.call(withArguments: [payloadJSON]), promise.isObject else {
            completion(.failure("调用脚本失败"))
            return
        }

        let onFulfilled: @convention(block) (JSValue) -> Void = { value in
            let url = value.toString() ?? ""
            if url.isEmpty {
                completion(.failure("脚本返回空地址"))
            } else {
                completion(.success(url))
            }
        }

        let onRejected: @convention(block) (JSValue) -> Void = { error in
            var message = error.toString() ?? "未知错误"
            if let detail = error.objectForKeyedSubscript("message")?.toString(), !detail.isEmpty {
                message = detail
            }
            completion(.failure(message))
        }

        guard let fulfilled = JSValue(object: onFulfilled, in: context),
              let rejected = JSValue(object: onRejected, in: context) else {
            completion(.failure("回调创建失败"))
            return
        }

        let thenFn = promise.objectForKeyedSubscript("then")
        _ = thenFn?.call(withArguments: [fulfilled, rejected])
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

      globalThis.lx = {
        EVENT_NAMES: eventNames,
        env: 'mobile',
        version: '2.0.0',
        utils: {},
        request: function(url, options, callback) {
          var opts = '{}';
          try {
            if (options && typeof options === 'object') {
              opts = JSON.stringify({
                method: options.method || 'GET',
                headers: options.headers || {},
                body: (typeof options.body === 'string') ? options.body : null,
                timeout: Number(options.timeout) || 10000,
                follow_max: Number(options.follow_max) || 3
              });
            }
          } catch (e) { }
          __nativeRequest__(String(url), opts, function(errMsg, resJson) {
            if (errMsg) {
              callback(new Error(String(errMsg)), null);
              return;
            }
            var res = null;
            try { res = JSON.parse(resJson || '{}'); }
            catch (e) { res = { body: '', statusCode: 0, headers: {}, url: String(url) }; }
            callback(null, res);
          });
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
            reject(e);
            return;
          }
          if (result && typeof result.then === 'function') {
            result.then(resolve, reject);
          } else if (typeof result === 'string' && result.length > 0) {
            resolve(result);
          } else {
            reject(new Error('脚本没有返回可用地址'));
          }
        });
      };
    })();
    """#
}
