import SwiftUI

/// 更新记录：装完新版想知道改了什么，不用回头翻聊天记录。
/// 版本列表直接写在代码里，随包走，不联网。
struct ChangelogView: View {
    @Environment(\.dismiss) private var dismiss

    private struct Entry: Identifiable {
        let version: String
        let date: String
        let items: [String]
        var id: String { version }
    }

    private let entries: [Entry] = [
        Entry(version: "0.25.0", date: "2026-12-22", items: [
            "「我喜欢」标题旁加了随机播放",
            "设置里新增这一页，改了什么能自己看"
        ]),
        Entry(version: "0.24.0", date: "2026-12-22", items: [
            "播放页歌名下的专辑名可点，进去是整张专辑",
            "专辑名对不上时标注「模糊匹配」，不装作精确"
        ]),
        Entry(version: "0.23.0", date: "2026-12-22", items: [
            "封面长按可存进相册",
            "酷狗取链三条路实测全部被风控拦死，定案只做搜索源"
        ]),
        Entry(version: "0.22.0", date: "2026-12-22", items: [
            "首页新增「猜你喜欢」：按收藏和常听歌手去在线源捞新歌",
            "顺手修掉一个多线程计数竞态"
        ]),
        Entry(version: "0.21.0", date: "2026-12-22", items: [
            "歌词能手动校准 ±0.3 / ±0.5 / ±1.0 秒，记住你的选择"
        ]),
        Entry(version: "0.20.0", date: "2026-12-22", items: [
            "搜索结果可「全部播放」或一次性排队",
            "重复的歌不会重复塞进队列"
        ]),
        Entry(version: "0.19.0", date: "2026-12-22", items: [
            "可视化主题新增「跟着封面」，背景取封面主色"
        ]),
        Entry(version: "0.18.0", date: "2026-12-22", items: [
            "歌单 / 收藏 / 历史可导出成 JSON 备份",
            "从备份恢复只增不删，不覆盖现有数据"
        ]),
        Entry(version: "0.17.0", date: "2026-12-22", items: [
            "来电话被打断，挂断后自己接着播",
            "拔耳机自动暂停，不再突然外放",
            "睡眠定时最后 30 秒渐弱收尾"
        ]),
        Entry(version: "0.16.0", date: "2026-12-22", items: [
            "补上 App 图标（液态玻璃声波）",
            "设置页顶部品牌卡，版本号改为自动读取"
        ]),
        Entry(version: "0.15.0", date: "2026-12-22", items: [
            "在线歌单可随机播放 / 全部下载",
            "设置页存储管理：占用统计、清理没用的封面、清崩溃日志"
        ]),
        Entry(version: "0.14.0", date: "2026-12-22", items: [
            "封面长按菜单：收藏、下一首、下载、复制歌名",
            "收藏页可一键全部下载",
            "搜索页显示热门搜索"
        ])
    ]

    var body: some View {
        ZStack {
            Trla.backdrop

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 22) {
                    Text("从 0.14 开始往前推，每一步都记在这里。")
                        .font(.system(size: 12))
                        .foregroundStyle(Trla.ink3)
                        .padding(.top, 6)

                    ForEach(entries) { entry in
                        row(entry)
                    }

                    Color.clear.frame(height: 24)
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
            }
        }
        .preferredColorScheme(.dark)
        .navigationTitle("更新记录")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("关闭") { dismiss() }
                    .foregroundStyle(Trla.ink2)
            }
        }
    }

    private func row(_ entry: Entry) -> some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.version)
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(Trla.accent)
                Text(entry.date)
                    .font(.system(size: 9.5))
                    .foregroundStyle(Trla.ink4)
            }
            .frame(width: 62, alignment: .leading)

            VStack(alignment: .leading, spacing: 7) {
                ForEach(Array(entry.items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .top, spacing: 7) {
                        Circle()
                            .fill(Trla.ink4)
                            .frame(width: 3.5, height: 3.5)
                            .padding(.top, 6.5)
                        Text(item)
                            .font(.system(size: 12.5))
                            .foregroundStyle(Trla.ink2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .modifier(GlassPanel(radius: Trla.r18, stroke: true))
    }
}
