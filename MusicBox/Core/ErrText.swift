import Foundation

/// 把技术错误翻成人话。
/// 老板不需要看懂 -1009、HTTP 500、CDN 403 —— 他只需要知道「是我网的问题，还是源那边变了，还是这首歌本来就下不了」。
enum ErrText {

    static func human(_ raw: String?) -> String {
        guard let raw else { return "出了点问题，再试一次" }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "出了点问题，再试一次" }
        let lower = text.lowercased()

        // 网络层
        if lower.contains("-1009") || lower.contains("offline") || lower.contains("not connected")
            || lower.contains("网络连接已断开") || lower.contains("似乎已断开") {
            return "网络断了，先看看 Wi-Fi 或流量"
        }
        if lower.contains("-1001") || lower.contains("timed out") || lower.contains("超时") {
            return "对方太久没回应，等一会儿再试"
        }
        if lower.contains("-1003") || lower.contains("-1004") || lower.contains("cannot find host")
            || lower.contains("cannot connect") || lower.contains("找不到服务器") {
            return "连不上对方的服务器，可能是源改了地址"
        }
        if lower.contains("-1005") || lower.contains("lost connection") {
            return "连接被对方掐断了，再点一次试试"
        }
        if lower.contains("-1200") || lower.contains("-1202") || lower.contains("ssl") || lower.contains("证书") {
            return "安全连接没建起来，可能是网络被中间层拦了"
        }

        // 接口层
        if lower.contains("http 500") || lower.contains("code 500") || lower.contains("(500)") {
            return "对方服务器自己出错了（HTTP 500），换一个平台或过会儿再来"
        }
        if lower.contains("http 502") || lower.contains("http 503") || lower.contains("http 504") {
            return "对方临时不可用（5xx），歇一会儿再试"
        }
        if lower.contains("http 403") || lower.contains("(403)") {
            return "对方拒绝了这次请求（403），大概率开始限制未登录访问"
        }
        if lower.contains("http 404") || lower.contains("(404)") {
            return "这个接口没了（404），源那边改版了"
        }
        if lower.contains("http 429") || lower.contains("(429)") || lower.contains("too many") {
            return "请求太密被限流了（429），歇一分钟"
        }

        // 播放层
        if lower.contains("cdn") || lower.contains("地址已失效") {
            return "音源给的播放地址被 CDN 拒了，这条链无效 —— 换一首或换个平台"
        }
        if lower.contains("-11800") || lower.contains("cannot decode") || lower.contains("无法解码") || lower.contains("解不开") {
            return "这段音频解不开，可能被分段加密了，换一首试试"
        }
        if lower.contains("-1102") || lower.contains("unsupported") || lower.contains("格式") {
            return "这个音频格式播不了，换一首或换音质"
        }

        // 解析层
        if lower.contains("json") || lower.contains("解析") || lower.contains("unexpected") {
            return "对方返回的数据变样了，接口大概率改版"
        }
        if lower.contains("没有搜到") || lower.contains("空结果") {
            return text
        }

        // 兜底：原样给，但补一句人话
        return text
    }
}
