import Foundation
import Combine
import Network

/// 现在这条网「贵不贵」。
///
/// 用来决定要不要把码率压下来：320k 一首 4 分钟约 9.6 MB，128k 才 3.8 MB，
/// 差距六成。走 Wi-Fi 就按用户选的档位给，走蜂窝（或个人热点、
/// 系统开了低数据模式）就压到 128k，省下的流量是实打实的。
///
/// 只观察、不改设置：设置页显示的仍然是用户选的档位，
/// 这里只影响「这一次取地址要什么码率」。
final class NetworkCondition: ObservableObject {

    static let shared = NetworkCondition()

    /// 蜂窝 / 个人热点
    @Published private(set) var isExpensive = false
    /// 系统「低数据模式」
    @Published private(set) var isConstrained = false

    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "trla.network.condition", qos: .utility)

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let expensive = path.isExpensive
            let constrained = path.isConstrained
            DispatchQueue.main.async {
                guard let self else { return }
                if self.isExpensive != expensive { self.isExpensive = expensive }
                if self.isConstrained != constrained { self.isConstrained = constrained }
            }
        }
        monitor.start(queue: queue)
    }

    /// 该不该为了省流量压码率
    var shouldSaveData: Bool { isExpensive || isConstrained }

    /// 一句话说明当前判断依据，给排气泡和日志用
    var reasonText: String {
        if isConstrained { return "低数据模式" }
        if isExpensive { return "蜂窝网络" }
        return "Wi-Fi"
    }
}
