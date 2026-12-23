import XCTest
@testable import MusicBox

/// 音源检测报告的三步判定。
/// 判定逻辑抽成了纯函数，就是为了这里能一行一行验证：
/// 哪一步不通，闪电应当变成什么样、卡片上该写什么话，全钉住。
final class SourceTestReportTests: XCTestCase {

    func testAllStepsPassed() {
        let report = SourceTestReport.make(sample: "晴天 · 周杰伦",
                                           sandboxLoaded: true,
                                           capabilitySummary: "wy · 320k",
                                           url: "https://example.com/a.mp3",
                                           message: nil)
        XCTAssertTrue(report.ok)
        XCTAssertEqual(report.headline, "可用")
        XCTAssertEqual(report.summary, "能出播放地址")
        XCTAssertEqual(report.steps.count, 3)
    }

    func testSandboxNotLoaded() {
        let report = SourceTestReport.make(sample: "晴天 · 周杰伦",
                                           sandboxLoaded: false,
                                           capabilitySummary: "",
                                           url: nil,
                                           message: nil)
        XCTAssertFalse(report.ok)
        XCTAssertEqual(report.headline, "不可用：脚本没加载起来")
        XCTAssertEqual(report.failedStep?.name, SourceTestReport.sandboxStep)
    }

    func testNoCapability() {
        let report = SourceTestReport.make(sample: "晴天 · 周杰伦",
                                           sandboxLoaded: true,
                                           capabilitySummary: "",
                                           url: nil,
                                           message: nil)
        XCTAssertFalse(report.ok)
        XCTAssertEqual(report.headline, "不可用：脚本没上报平台")
        XCTAssertEqual(report.failedStep?.name, SourceTestReport.capabilityStep)
    }

    func testAddressFailed() {
        let report = SourceTestReport.make(sample: "晴天 · 周杰伦",
                                           sandboxLoaded: true,
                                           capabilitySummary: "wy · 320k",
                                           url: nil,
                                           message: "接口返回 404")
        XCTAssertFalse(report.ok)
        XCTAssertEqual(report.headline, "不可用：取不到地址")
        XCTAssertEqual(report.summary, "接口返回 404")
        XCTAssertEqual(report.failedStep?.name, SourceTestReport.addressStep)
    }

    /// 失败原因要是一句话，别把整段报错糊到卡片上
    func testShortReasonTruncates() {
        let long = String(repeating: "很长的错误", count: 20)
        let short = SourceTestReport.shortReason(long)
        XCTAssertLessThanOrEqual(short.count, 41)
        XCTAssertTrue(short.hasSuffix("…"))
    }

    func testShortReasonFallsBack() {
        XCTAssertEqual(SourceTestReport.shortReason(nil), "没有返回播放地址")
        XCTAssertEqual(SourceTestReport.shortReason("   "), "没有返回播放地址")
    }
}
