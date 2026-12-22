import Foundation
import Combine

/// 播放进度的独立广播口。
///
/// 为什么单独拆出来：`PlayerEngine.currentTime` 每 0.25 秒变一次，
/// 只要视图订阅了 `PlayerEngine`，整个播放页（背景 110 半径模糊 + 封面投影 + 60 行歌词）
/// 就得跟着重算一遍 —— 播放页发热、滚歌词掉帧，根子在这。
/// 现在只有真正要显示进度的那几个小组件订阅这里，播放页主体不再被进度拖着走。
final class PlaybackProgress: ObservableObject {

    static let shared = PlaybackProgress()

    @Published private(set) var time: Double = 0

    private init() {}

    func update(_ value: Double) {
        // 0.08 秒以内当成没变，避免无意义的刷新
        guard abs(value - time) > 0.08 else { return }
        time = value
    }
}
