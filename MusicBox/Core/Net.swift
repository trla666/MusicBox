import Foundation

/// 全站唯一的网络出口。
///
/// 为什么不再直接用 `URLSession.shared`：它的默认配置是「一没网就立刻失败」，
/// 地铁里切一次基站、Wi-Fi 掉一秒，用户看到的就是满屏「加载失败」，还得自己点重试。
/// 这里把它换成愿意等、超时可控，并把「重试」这件事收到一个地方，
/// 调用的业务代码不用再各自写一遍 if error { 再来一次 }。
enum Net {

    static let session: URLSession = {
        let config = URLSessionConfiguration.default
        // 没有网络连接时等一等，而不是立刻抛 -1009
        config.waitsForConnectivity = true
        config.timeoutIntervalForRequest = 14
        config.timeoutIntervalForResource = 40
        // 并发别太贪：音源脚本经常一口气发好几个请求，排太满反而更慢也更费电
        config.httpMaximumConnectionsPerHost = 6
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }()

    /// 带退避重试的 GET。
    ///
    /// 只重试「看起来是临时故障」的情况：传输层错误、超时、5xx、429，
    /// 以及传了 validate 但内容不合预期（比如接口风控时给一个空列表）。
    /// 4xx 一律不重试——那是请求本身的问题，重试只会在用户眼皮底下多转两圈。
    static func get(_ request: URLRequest,
                    tries: Int = 3,
                    validate: ((Data, HTTPURLResponse) -> Bool)? = nil,
                    completion: @escaping (Data?, HTTPURLResponse?, Error?) -> Void) {
        attempt(request, remaining: max(1, tries), validate: validate, completion: completion)
    }

    static func get(_ url: URL,
                    tries: Int = 3,
                    validate: ((Data, HTTPURLResponse) -> Bool)? = nil,
                    completion: @escaping (Data?, HTTPURLResponse?, Error?) -> Void) {
        get(URLRequest(url: url, timeoutInterval: 14),
            tries: tries,
            validate: validate,
            completion: completion)
    }

    private static func attempt(_ request: URLRequest,
                                remaining: Int,
                                validate: ((Data, HTTPURLResponse) -> Bool)?,
                                completion: @escaping (Data?, HTTPURLResponse?, Error?) -> Void) {
        session.dataTask(with: request) { data, response, error in
            let http = response as? HTTPURLResponse
            let payload = data ?? Data()

            var retryable = false
            if error != nil {
                retryable = true
            } else if let http {
                if http.statusCode >= 500 || http.statusCode == 429 {
                    retryable = true
                } else if http.statusCode < 300, let validate, !validate(payload, http) {
                    retryable = true
                }
            } else {
                retryable = true
            }

            if retryable, remaining > 1 {
                let attemptIndex = 3 - remaining          // 0, 1
                let delay = 0.6 * Double(attemptIndex + 1) // 0.6s → 1.2s
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay) {
                    attempt(request,
                            remaining: remaining - 1,
                            validate: validate,
                            completion: completion)
                }
                return
            }
            completion(data, http, error)
        }.resume()
    }

    /// 把「HTTP 状态正常但内容是空的 / 解析不出东西」也算作需要重试
    static func nonEmpty(_ data: Data, _ http: HTTPURLResponse) -> Bool {
        http.statusCode < 300 && !data.isEmpty
    }
}
