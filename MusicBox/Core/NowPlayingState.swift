import Foundation
import Combine

/// 「现在播的是哪首、在不在播」的轻量广播。
///
/// 为什么要单独有这么个东西：`PlayerEngine` 里 `currentTime` 每 0.25 秒变一次，
/// 任何订阅了 PlayerEngine 的视图都会被 4Hz 拖着重算。列表行只要显示"是否正在播放"，
/// 根本不需要进度，所以这里只广播两个低频状态（切歌 / 播放暂停）。
final class NowPlayingState: ObservableObject {
    static let shared = NowPlayingState()

    /// 当前歌曲 id，没有就是 nil
    @Published private(set) var currentSongID: String?
    /// 是否正在播放
    @Published private(set) var isPlaying = false

    private init() {}

    func update(songID: String?, playing: Bool) {
        if currentSongID != songID { currentSongID = songID }
        if isPlaying != playing { isPlaying = playing }
    }
}
