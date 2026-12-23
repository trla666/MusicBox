import XCTest
@testable import MusicBox

/// 歌词解析与「现在是哪一句」的查找。
/// 这两段是纯逻辑，出过事的成本很高（歌词错位、滚动跳行），
/// 所以先在单测里钉死，改代码时不用等装机才发现。
final class LRCParserTests: XCTestCase {

    func testParsesBasicLines() {
        let lrc = """
        [00:01.00]第一句
        [00:03.50]第二句
        [01:02.25]第三句
        """
        let lines = LRCParser.parse(lrc)
        XCTAssertEqual(lines.count, 3)
        XCTAssertEqual(lines[0].text, "第一句")
        XCTAssertEqual(lines[0].time, 1.0, accuracy: 0.001)
        XCTAssertEqual(lines[1].time, 3.5, accuracy: 0.001)
        XCTAssertEqual(lines[2].time, 62.25, accuracy: 0.001)
    }

    func testExpandsMultipleTimestampsOnOneLine() {
        let lines = LRCParser.parse("[00:01.00][00:10.00]重复的一句")
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines[1].time, 10.0, accuracy: 0.001)
        XCTAssertTrue(lines.allSatisfy { $0.text == "重复的一句" })
    }

    /// 有的源用冒号分隔毫秒：[00:01:50] 应当等于 1.5 秒，不是 1 分 50 秒
    func testColonStyleFraction() {
        let lines = LRCParser.parse("[00:01:50]冒号毫秒")
        XCTAssertEqual(lines.count, 1)
        XCTAssertEqual(lines[0].time, 1.5, accuracy: 0.001)
    }

    func testSkipsEmptyAndUntimedLines() {
        let lines = LRCParser.parse("没有时间标签的一行\n\n[00:02.00]   ")
        XCTAssertTrue(lines.isEmpty)
    }

    func testIndexLookup() {
        let lines = LRCParser.parse("[00:01.00]a\n[00:05.00]b\n[00:09.00]c")
        XCTAssertNil(LRCParser.index(at: 0.5, in: lines))
        XCTAssertEqual(LRCParser.index(at: 1.0, in: lines), 0)
        XCTAssertEqual(LRCParser.index(at: 7.2, in: lines), 1)
        XCTAssertEqual(LRCParser.index(at: 100, in: lines), 2)
        XCTAssertNil(LRCParser.index(at: 3, in: []))
    }
}
