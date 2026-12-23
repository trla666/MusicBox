import XCTest
@testable import MusicBox

/// QQ 音乐这条链上几个「错一次就全崩」的纯函数。
/// 出过的坑：时长字段是 "3分43秒" 而不是秒数；封面是 http 到 iOS 上被 ATS 拦；
/// 歌单广场接口回 GBK，按 UTF-8 解全是乱码。都在这里钉死。
final class QQSourceTests: XCTestCase {

    // MARK: - 时长

    func testIntervalTextVariants() {
        XCTAssertEqual(QQMusicService.seconds(fromIntervalText: "3分43秒"), 223, accuracy: 0.01)
        XCTAssertEqual(QQMusicService.seconds(fromIntervalText: "4分"), 240, accuracy: 0.01)
        XCTAssertEqual(QQMusicService.seconds(fromIntervalText: "45秒"), 45, accuracy: 0.01)
        XCTAssertEqual(QQMusicService.seconds(fromIntervalText: "3:43"), 223, accuracy: 0.01)
    }

    func testIntervalTextFallbacks() {
        XCTAssertEqual(QQMusicService.seconds(fromIntervalText: nil), 0, accuracy: 0.01)
        XCTAssertEqual(QQMusicService.seconds(fromIntervalText: ""), 0, accuracy: 0.01)
        XCTAssertEqual(QQMusicService.seconds(fromIntervalText: "未知"), 0, accuracy: 0.01)
    }

    // MARK: - 封面协议

    func testHTTPCoverUpgradedToHTTPS() {
        let raw = "http://qpic.y.qq.com/music_cover/abc.jpg"
        XCTAssertEqual(QQMusicService.httpsURL(raw), "https://qpic.y.qq.com/music_cover/abc.jpg")
    }

    func testHTTPSAndEmptyInputs() {
        XCTAssertEqual(QQMusicService.httpsURL("https://qpic.y.qq.com/a.jpg"),
                       "https://qpic.y.qq.com/a.jpg")
        XCTAssertEqual(QQMusicService.httpsURL("//qpic.y.qq.com/a.jpg"),
                       "https://qpic.y.qq.com/a.jpg")
        // 没有协议头的原样返回，交给上层决定要不要用
        XCTAssertEqual(QQMusicService.httpsURL("qpic.y.qq.com/no-scheme.jpg"),
                       "qpic.y.qq.com/no-scheme.jpg")
        XCTAssertNil(QQMusicService.httpsURL(""))
        XCTAssertNil(QQMusicService.httpsURL("   "))
    }

    // MARK: - GBK 解码

    func testDecodesGBKPlaylistNames() {
        let cf = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(0x0632))
        let gbk = String.Encoding(rawValue: cf)
        guard let data = "周杰伦·夜曲".data(using: gbk) else {
            return XCTFail("构造 GBK 字节失败")
        }
        // 同一段字节按 UTF-8 解必然是乱码/失败，按 GB18030 解才对
        XCTAssertNotEqual(String(data: data, encoding: .utf8), "周杰伦·夜曲")
        XCTAssertEqual(QQMusicService.decodeGBK(data), "周杰伦·夜曲")
    }

    func testDecodesUTF8AsLastResort() {
        let data = Data("起风了".utf8)
        XCTAssertEqual(QQMusicService.decodeGBK(data), "起风了")
    }

    // MARK: - 前缀

    func testIDPrefixesAreDistinct() {
        XCTAssertEqual(QQMusicService.playlistPrefix, "tx-diss-")
        XCTAssertEqual(QQMusicService.toplistPrefix, "tx-top-")
        XCTAssertFalse(QQMusicService.playlistPrefix.hasPrefix(QQMusicService.toplistPrefix))
    }
}
