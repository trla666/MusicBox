import SwiftUI

/// 免责声明。正式文本放在这里，只在设置 → 关于里进，不弹窗打扰。
struct DisclaimerView: View {

    @Environment(\.dismiss) private var dismiss

    private let sections: [(String, String)] = [
        ("一、性质与用途",
         "本应用为个人技术学习与研究项目，仅供学习 iOS 应用开发、SwiftUI 界面构建及基于 JavaScriptCore 的脚本运行机制等技术水平之用，不以任何形式提供商业服务。"),
        ("二、内容来源",
         "本应用不提供、不存储、不托管，亦不分发任何音视频内容。应用中呈现的全部音频、歌词、封面及其他素材，均来自使用者自行配置的第三方脚本所指向的外部网络地址，其著作权及相关权利归原权利人所有。本应用不对上述内容的合法性、准确性、完整性及可用性作出任何明示或默示的保证。"),
        ("三、使用与卸载",
         "使用者应在下载或安装本应用后二十四（24）小时内，自行将其自设备中完全卸载，并删除全部相关数据与缓存。"),
        ("四、风险承担",
         "使用者应自行判断并承担使用本应用的全部风险与后果。因下载、安装、使用或无法使用本应用所导致的任何直接或间接损失，包括但不限于数据丢失、设备损坏、账号受限、第三方权利主张及任何法律责任，均由使用者自行承担，与作者及本项目的任何贡献者无关。"),
        ("五、权利通知",
         "如权利人认为本项目侵犯其合法权益，请与作者联系，作者将在核实后及时处理。"),
        ("六、其他",
         "作者保留随时修改、中止或终止本项目的权利。本声明自使用者下载或安装本应用之日起生效。")
    ]

    var body: some View {
        ZStack {
            Trla.backdrop

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    Text("免责声明")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(Trla.ink)

                    Text("最后更新：2026 年 12 月")
                        .font(.system(size: 12))
                        .foregroundStyle(Trla.ink3)

                    ForEach(sections, id: \.0) { section in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(section.0)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Trla.ink)
                            Text(section.1)
                                .font(.system(size: 13.5))
                                .foregroundStyle(Trla.ink2)
                                .lineSpacing(5)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    Divider().overlay(Trla.ink3.opacity(0.25))

                    Text("本项目由 trla 发起，AI 助手（小逗）参与协作开发。")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Trla.ink3)
                        .padding(.bottom, 24)
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
            }
        }
        .navigationTitle("免责声明")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("完成") { dismiss() }
            }
        }
    }
}
