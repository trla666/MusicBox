import Foundation

/// 这首歌的声音，到底是谁给的。
///
/// 以前播放页那个小标签是按「我们向哪个平台发起了请求」打的：脚本拿 `tx` 去请求，
/// 回来一串 `kw-bj.kuwo.cn`，标签照样写「原源 tx 直出」。日志里八首歌全落在酷我，
/// 页面上八首都是「原源直出」—— 标签在撒谎，加上「听着像盗版」「播出来是段登录提示音」
/// 这两种现象，排查时会把方向整个带偏。
///
/// 现在统一按**真实域名**判来源，再把「哪个脚本给的」拼在前头，显示成
/// 「豆包定制 · 酷我」这种。用户一眼知道是谁在供声。
enum SourceAttribution {

    enum Origin: String {
        case qq = "QQ"
        case netease = "网易云"
        case kuwo = "酷我"
        case kugou = "酷狗"
        case migu = "咪咕"
        case bilibili = "B站"
        case local = "本地"
        case unknown = "未知"
    }

    /// 从 URL 判断真实来源。只认域名特征，不看请求参数 ——
    /// 酷我的 CDN 有 kw-er / kw-bj / kw-lv 好几个前置，但都带 `kuwo.cn`。
    static func origin(of url: String) -> Origin {
        let lower = url.lowercased()

        if lower.hasPrefix("file://") { return .local }
        if lower.contains("kuwo.cn") { return .kuwo }
        if lower.contains("qqmusic") || lower.contains("y.qq.com") || lower.contains("stream.qq") { return .qq }
        if lower.contains("126.net") || lower.contains("163.com") { return .netease }
        if lower.contains("kugou") { return .kugou }
        if lower.contains("migu") { return .migu }
        if lower.contains("bilivideo") || lower.contains("bilibili") { return .bilibili }
        return .unknown
    }

    /// 「豆包定制 · 酷我」。
    /// 拿不到脚本名（本地文件、直链兜底）就只显示来源，不编一个假名字上去。
    static func label(url: String, servedBy: String?) -> String {
        let o = origin(of: url)
        guard let servedBy, !servedBy.isEmpty else { return o.rawValue }
        if o == .unknown { return servedBy }
        // 链路名本身就带着来源名（「酷我借壳」+ 酷我 CDN）就别写两遍
        if servedBy.contains(o.rawValue) { return servedBy }
        return "\(servedBy) · \(o.rawValue)"
    }
}
