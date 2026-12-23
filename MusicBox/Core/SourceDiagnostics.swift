import Foundation

/// 一条音源的检测报告。
///
/// 以前点「测一首」只回一句「能出地址 / 没返回」，中间哪一环断了看不出来：
/// 是脚本压根没加载，还是加载了但没声明平台，还是平台正常但取不到链接。
/// 这里把三步拆开，一步一个勾，最后再给一句人话结论。
struct SourceTestReport {
    struct Step {
        let name: String
        let passed: Bool
        let detail: String
    }

    /// 一条源支持的平台可能有好几个（聚合源常有七八个），
    /// 逐个试一遍的记录。只要有一个能出地址，这条源就算可用
    struct PlatformTrial {
        let platform: String
        let ok: Bool
        let message: String?
    }

    /// 这次拿哪首歌当样本。老板要求用「正在播的那首」，没在播才退回稻香
    var sample: String
    var steps: [Step]
    /// 第三步里实际试过的平台，按尝试顺序
    var trials: [PlatformTrial] = []

    /// 哪个平台真的出了地址。聚合源里「哪个平台能用」比「整条源能不能用」更有信息量
    var hitPlatform: String? { trials.first(where: { $0.ok })?.platform }

    /// 试过但全挂的平台名，用来跟老板说清「不是没测，是都试了」
    var failedPlatforms: [String] { trials.filter { !$0.ok }.map { $0.platform } }

    var ok: Bool { steps.allSatisfy { $0.passed } }

    var failedStep: Step? { steps.first { !$0.passed } }

    /// 一句话结论，直接挂在闪电和卡片标题上
    var headline: String {
        if ok {
            if let hit = hitPlatform, trials.count > 1 { return "可用（\(hit) 出地址）" }
            return "可用"
        }
        guard let failed = failedStep else { return "不可用" }
        switch failed.name {
        case "加载脚本":
            return "不可用：脚本没加载起来"
        case "上报平台":
            return "不可用：脚本没上报平台"
        default:
            if trials.count > 1 { return "不可用：\(trials.count) 个平台都试了" }
            return "不可用：取不到地址"
        }
    }
    /// 展开卡片里那句短的说明
    var summary: String {
        if ok { return "能出播放地址" }
        return failedStep?.detail ?? "不可用"
    }

    static let sandboxStep = "加载脚本"
    static let capabilityStep = "上报平台"
    static let addressStep = "取播放地址"

    /// 纯函数：三步的原始结果 → 报告。抽出来是为了能在单测里直接验，
    /// 不用起 App、不用真连网络
    static func make(sample: String,
                     sandboxLoaded: Bool,
                     capabilitySummary: String,
                     url: String?,
                     message: String?,
                     trials: [PlatformTrial] = []) -> SourceTestReport {
        var steps: [SourceTestReport.Step] = []

        steps.append(Step(name: sandboxStep,
                          passed: sandboxLoaded,
                          detail: sandboxLoaded ? "脚本已装载" : "脚本没有加载成功"))

        let hasPlatform = !capabilitySummary.isEmpty
        steps.append(Step(name: capabilityStep,
                          passed: hasPlatform,
                          detail: hasPlatform ? capabilitySummary : "没有上报任何可用平台"))

        // 前两步没过就别再往下判，第三步直接记未验证
        if !sandboxLoaded || !hasPlatform {
            steps.append(Step(name: addressStep,
                              passed: false,
                              detail: "前两步没过，没往下试"))
            return SourceTestReport(sample: sample, steps: steps, trials: trials)
        }

        let addressOK = (url?.isEmpty == false)
        let hit = trials.first(where: { $0.ok })?.platform
        var detail: String
        if addressOK {
            // 聚合源说清是哪家出的地址：wy 通、kw 挂这种差别，老板是要看出来的
            if let hit, trials.count > 1 {
                detail = "能出播放地址（\(hit)）"
            } else {
                detail = "能出播放地址"
            }
        } else {
            detail = Self.shortReason(message)
            let tried = trials.map { $0.platform }
            if tried.count > 1 {
                detail += "（试过 \(tried.joined(separator: "/"))）"
            }
        }
        steps.append(Step(name: addressStep, passed: addressOK, detail: detail))

        return SourceTestReport(sample: sample, steps: steps, trials: trials)
    }

    /// 失败原因是给人看的一句话，不是给日志看的堆栈，长了就截掉
    static func shortReason(_ message: String?) -> String {
        guard let message,
              !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return "没有返回播放地址"
        }
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        // 脚本的原话太像程序报错，翻成人话
        let plain: String
        if trimmed.contains("无法获取歌曲ID") {
            plain = "脚本只认歌曲 ID，这首没换到该平台的 ID"
        } else if trimmed.contains("所有后端均失败") {
            plain = "这一家的几个后端都挂了"
        } else {
            plain = trimmed
        }
        return plain.count > 40 ? String(plain.prefix(40)) + "…" : plain
    }
}
