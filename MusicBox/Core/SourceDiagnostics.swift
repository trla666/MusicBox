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

    /// 这次拿哪首歌当样本。老板要求用「正在播的那首」，没在播才退回稻香
    var sample: String
    var steps: [Step]

    var ok: Bool { steps.allSatisfy { $0.passed } }

    var failedStep: Step? { steps.first { !$0.passed } }

    /// 一句话结论，直接挂在闪电和卡片标题上
    var headline: String {
        if ok { return "可用" }
        guard let failed = failedStep else { return "不可用" }
        switch failed.name {
        case "加载脚本":
            return "不可用：脚本没加载起来"
        case "上报平台":
            return "不可用：脚本没上报平台"
        default:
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
                     message: String?) -> SourceTestReport {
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
            return SourceTestReport(sample: sample, steps: steps)
        }

        let addressOK = (url?.isEmpty == false)
        steps.append(Step(name: addressStep,
                          passed: addressOK,
                          detail: addressOK ? "能出播放地址" : Self.shortReason(message)))

        return SourceTestReport(sample: sample, steps: steps)
    }

    /// 失败原因是给人看的一句话，不是给日志看的堆栈，长了就截掉
    static func shortReason(_ message: String?) -> String {
        guard let message,
              !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return "没有返回播放地址"
        }
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count > 40 ? String(trimmed.prefix(40)) + "…" : trimmed
    }
}
