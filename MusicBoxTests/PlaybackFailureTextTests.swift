import XCTest
@testable import MusicBox

/// 播放全挂时给用户看的那句话。
/// 原始原因是音源脚本 + 各平台错误拼起来的长串（加密档 / 410 / 没有歌曲ID），
/// 直接甩出去像 App 坏了，所以这里钉住「技术原因 → 人话」的映射。
final class PlaybackFailureTextTests: XCTestCase {

    func testEncryptedFormat() {
        let raw = "给的是加密档（.mgg/.mflac），播不了"
        let friendly = PlayerEngine.friendlyFailure(raw)
        XCTAssertTrue(friendly.contains("加密格式"))
        XCTAssertFalse(friendly.contains(".mgg"))
    }

    func testExpiredSignature() {
        let friendly = PlayerEngine.friendlyFailure("溯音酷我签名URL已过期(CDN 410)")
        XCTAssertTrue(friendly.contains("过期"))
    }

    func testMissingSongID() {
        let friendly = PlayerEngine.friendlyFailure("网易云：无法获取歌曲ID")
        XCTAssertTrue(friendly.contains("没对上号"))
    }

    func testScriptTimeout() {
        let friendly = PlayerEngine.friendlyFailure("音源脚本没在 14 秒内返回结果")
        XCTAssertTrue(friendly.contains("重载"))
    }

    func testEmptyAndUnknown() {
        XCTAssertFalse(PlayerEngine.friendlyFailure("").isEmpty)
        XCTAssertEqual(PlayerEngine.friendlyFailure("某个没人见过的新错误"), "某个没人见过的新错误")
    }

    /// 太长的原文要截断，别把一整屏堆到弹条上
    func testLongTextTruncated() {
        let raw = String(repeating: "错误", count: 200)
        let friendly = PlayerEngine.friendlyFailure(raw)
        XCTAssertLessThanOrEqual(friendly.count, 121)
        XCTAssertTrue(friendly.hasSuffix("…"))
    }
}
