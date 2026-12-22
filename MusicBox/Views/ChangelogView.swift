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
        Entry(version: "0.72.0", date: "2026-12-23", items: [
            "新增外观设置：深色 / 浅色 / 跟随系统，在「设置 → 外观」里直接切，默认仍是深色",
            "全站配色改成跟随外观的动态色，卡片、文字、描边、底栏、提示一起变，不用重启",
            "浅色模式下卡片是干净的白卡 + 淡灰描边，深色保留原来的玻璃质感；播放页仍然是深色沉浸，不会变白",
            "下载页可以删歌了：长按某首「删除下载」，或点右上角「选择」进多选，勾好一次删掉",
            "批量删除会先问一句，删完提示删了几首；文件在后台删，列表不会跟着卡",
            "正在播的那首被删掉会自动跳下一首，不会去点一个已经没有文件的地址",
            "删歌会同时从收藏和歌单里移除（确认框里写清楚了）",
            "换了新图标：番茄红底上一只戴耳机的白猫，「设置」页顶部的品牌图也一起换成它，桌面和设置页终于对得上了",
            "安装包改名：以前那个工程代号 MusicBox.ipa 不用了，以后下载下来就叫 Trla.ipa"
        ]),
        Entry(version: "0.71.0", date: "2026-12-23", items: [
            "播放页不再发烫：以前进度每 0.25 秒把整页（背景模糊、封面投影、歌词）重算一遍，现在只有进度条和歌词自己刷新",
            "列表滚动更跟手：封面改成后台解码并按实际显示尺寸缩小，一屏几十张也不再卡主线程",
            "播放页色彩波浪降到 20fps、模糊收一半，开了「减弱动态效果」会自动放慢，更省电",
            "加载时不再空转圈：歌单广场、搜索结果、搜歌单都换成占位骨架，位置和加载完一致，不会先空一片再跳出来",
            "收藏、记录播放改成攒 0.5 秒合并写盘、后台编码；下载进度刷新也降到每秒 4 次以内，连着下多首也不抖",
            "诊断页重做：顶部一句话说清有没有毛病；点一下「播放不了 / 搜不到歌 / 闪退」就把版本、机型、错误和最近日志打包好，复制粘出来就行",
            "诊断页会自己认出「上次没正常退出」，不用靠回忆；原始日志支持搜索、只看错误",
            "在线歌单详情页的播放 / 随机 / 下载 / 收藏四个按钮独立成一行，窄屏不再被挤扁",
            "区块标题全站统一成 17 号粗体 + 品牌色竖条、留白 18；标题样式只维护一处",
            "卡片和按钮加了一点按压缩放的手感",
            "弱信息（歌手、时长、播放量、说明、计数）整体提亮，深色底上不再糊成一片；底栏换成实色底，滚动更省",
            "从封面切到歌词页会直接停在正在唱的那一句；提示气泡的位置、圆角、淡入节奏全站一致"
        ]),
        Entry(version: "0.70.0", date: "2026-12-23", items: [
            "彻底修复发现页闪烁：真凶是播放进度每 0.25 秒把整页重建一次，现在只刷新小范围",
            "玻璃卡片改成不透明实色 + 去投影，滚动时不再需要每帧重算",
            "发现页歌单卡片右下角加了心形按钮，可以收藏在线歌单",
            "在线歌单详情页也能收藏；收藏的歌单进「收藏 → 收藏的歌单」，长按可取消",
            "切换底栏标签不再整页重建，不闪",
            "搜索页新增「歌曲 / 歌单」切换：可以直接搜歌单，点开就能播放或收藏"
        ]),
        Entry(version: "0.69.0", date: "2026-12-23", items: [
            "正在播放的那首歌，列表右侧的静态波形换成三根跳动小柱，一眼分得出在哪在唱",
            "当前歌封面加品牌色细边，时长数字改等宽对齐"
        ]),
        Entry(version: "0.68.0", date: "2026-12-23", items: [
            "迷你播放条的播放键换成品牌渐变圆钮，不再是漂在玻璃上的裸图标",
            "顶部细进度条加厚到 2.5pt，轨道更暗，进度更清楚"
        ]),
        Entry(version: "0.67.0", date: "2026-12-23", items: [
            "搜不到或平台报错时，直接给四家平台的快捷切换钮，点一下就换家重搜"
        ]),
        Entry(version: "0.66.0", date: "2026-12-23", items: [
            "播放页封面背后加了跟封面主色的光晕，歌一换颜色跟着换，播放时会亮一点",
            "封面加了一道细高光边，跟深色背景分得开了"
        ]),
        Entry(version: "0.65.0", date: "2026-12-23", items: [
            "发现页顶部重排：标题独占一行，音源切换沉到筛选行跟分类并排，不再跟标题抢地方",
            "区块标题加品牌色竖条，歌单页的小组标题也统一成了同一套"
        ]),
        Entry(version: "0.64.0", date: "2026-12-23", items: [
            "搜索框支持联想了：输入后 0.22 秒弹出候选词，点一下直接搜",
            "联想来自网易云 /api/search/suggest/web，跟搜索结果同一个源"
        ]),
        Entry(version: "0.63.0", date: "2026-12-23", items: [
            "切 tab 不再是硬切：新页面淡入 + 轻微从右边进来",
            "冷启动从启动屏底色淡入首屏，不再是“啪”一下"
        ]),
        Entry(version: "0.62.0", date: "2026-12-23", items: [
            "专辑页 / 歌手页 / 在线歌单页的背景从纯黑换成跟主界面一样的深紫黑渐变",
            "这三个页的空态也并入统一视觉"
        ]),
        Entry(version: "0.61.0", date: "2026-12-23", items: [
            "歌单竖版卡的播放量挪到封面左下角做成小徽章，卡片变矮、密度变高",
            "「播放全部」白底换成品牌渐变，跟空态里的主按钮统一"
        ]),
        Entry(version: "0.60.0", date: "2026-12-23", items: [
            "最后三处实时毛玻璃浮层（歌单 toast / 添加到歌单 / 探索页悬浮按钮）换成实色胶囊"
        ]),
        Entry(version: "0.59.0", date: "2026-12-23", items: [
            "启动屏背景跟 App 底色对齐，冷启动不再是一闪纯黑"
        ]),
        Entry(version: "0.58.0", date: "2026-12-23", items: [
            "发现页大标题跟收藏/设置对齐到 32pt，四个页面标题一个尺寸",
            "播放页控制面板加上下渐层和顶部很淡的品牌色，不再是一块灰"
        ]),
        Entry(version: "0.57.0", date: "2026-12-23", items: [
            "设置页重做行样式：图标加圆角底块、行间加细分隔线",
            "整个设置页不再是一堆字挤在一起"
        ]),
        Entry(version: "0.56.0", date: "2026-12-23", items: [
            "搜索页平台胶囊选中态换成品牌渐变，不再是一块白底",
            "搜索页初始提示并入统一空态视觉"
        ]),
        Entry(version: "0.55.0", date: "2026-12-23", items: [
            "收藏页顶部加家底三格：我喜欢 / 歌单 / 已下载，一眼看到多少家当",
            "统一品牌色：之前歌曲行里跑出来的系统蓝字全部归位到 Trla 粉"
        ]),
        Entry(version: "0.54.0", date: "2026-12-23", items: [
            "空态全部重做：一枚渐变光环图标 + 标题 + 提示 + 可点入口",
            "收藏 / 下载 / 歌单 / 脚本 / 评论 / 听歌统计 六处统一视觉，不再各写各的"
        ]),
        Entry(version: "0.53.0", date: "2026-12-23", items: [
            "修掉发现页玻璃闪烁：列表卡片不再用实时毛玻璃，改成叠层玻璃",
            "只有 tab 栏、迷你条、搜索栏这种不动的浮层保留真毛玻璃",
            "背景辉光换成渐变层，滚动不再跟着重算模糊",
            "歌词行去掉逐行模糊改透明度，滚动更跟手",
            "发现页标题下加一行副标题，右上角按钮加细描边"
        ]),
        Entry(version: "0.52.0", date: "2026-12-22", items: [
            "列表里长按任何一首歌都能「看评论」，不用先进歌曲信息"
        ]),
        Entry(version: "0.51.0", date: "2026-12-22", items: [
            "新增「看评论」：网易云曲库的歌能看热评和最新评论，点歌曲信息面板进去",
            "非网易云的歌直说「评论只支持网易云曲库」，不假装能查"
        ]),
        Entry(version: "0.50.0", date: "2026-12-22", items: [
            "歌词解析加了缓存：以前每秒把整份歌词重解析好几次，现在只解一次",
            "正则只编一次，切歌更快"
        ]),
        Entry(version: "0.49.0", date: "2026-12-22", items: [
            "迷你播放条长按弹菜单：上一首 / 下一首 / 下载 / 复制歌名",
            "更新记录补到当前版本，中间二十几版不再缺口"
        ]),
        Entry(version: "0.48.0", date: "2026-12-22", items: [
            "错误提示全改成人话：HTTP 500 会说「对方服务器自己出错，换个平台再试」",
            "设置页进来自动体检音源，12 小时才跑一次，那行直接显示上次结论",
        ]),
        Entry(version: "0.47.1", date: "2026-12-22", items: [
            "修掉音源检测里平台名写错导致编译不过",
        ]),
        Entry(version: "0.47.0", date: "2026-12-22", items: [
            "音源检测可一键复制成文字，直接发给我定位",
            "设置页显示「上次几项不通」，不用点进去",
        ]),
        Entry(version: "0.46.0", date: "2026-12-22", items: [
            "平台搜不到就自动换网易云再搜一遍，不再只给你一句报错",
        ]),
        Entry(version: "0.45.0", date: "2026-12-22", items: [
            "收藏页补上歌单区，空的时候也能当场新建歌单",
            "QQ 搜索被收紧后走精简兜底，不再整页空白",
            "新增「音源可用性检测」，六项一次测完",
        ]),
        Entry(version: "0.44.1", date: "2026-12-22", items: [
            "修 0.44.0 的三处编译错误",
        ]),
        Entry(version: "0.44.0", date: "2026-12-22", items: [
            "歌曲信息面板，能看见音源、音质、真实地址",
            "面板里一键复制诊断",
        ]),
        Entry(version: "0.43.0", date: "2026-12-22", items: [
            "没歌词的时候可以「去网上找歌词」",
        ]),
        Entry(version: "0.42.0", date: "2026-12-22", items: [
            "歌单详情支持多选批量：加队列、下载、移除",
        ]),
        Entry(version: "0.41.0", date: "2026-12-22", items: [
            "播放页加音质和实际音源胶囊，不装作是网易云原曲",
        ]),
        Entry(version: "0.40.0", date: "2026-12-22", items: [
            "歌单详情页加头部信息卡，含总时长",
        ]),
        Entry(version: "0.39.0", date: "2026-12-22", items: [
            "下载失败能重试",
        ]),
        Entry(version: "0.38.0", date: "2026-12-22", items: [
            "迷你条可以跟着歌词走",
        ]),
        Entry(version: "0.37.0", date: "2026-12-22", items: [
            "播放页底部换成独立玻璃控制面板",
        ]),
        Entry(version: "0.36.0", date: "2026-12-22", items: [
            "聆听统计：最常听的歌手和歌",
        ]),
        Entry(version: "0.35.0", date: "2026-12-22", items: [
            "歌单封面改四宫格拼图",
        ]),
        Entry(version: "0.34.0", date: "2026-12-22", items: [
            "没导音源时首页给一张引导卡",
        ]),
        Entry(version: "0.33.0", date: "2026-12-22", items: [
            "歌词分享卡片",
        ]),
        Entry(version: "0.32.0", date: "2026-12-22", items: [
            "最近播放可清空、可单条移除",
        ]),
        Entry(version: "0.31.0", date: "2026-12-22", items: [
            "「加到歌单」全站打通",
        ]),
        Entry(version: "0.30.0", date: "2026-12-22", items: [
            "队列放完自动按当前歌手续歌",
        ]),
        Entry(version: "0.29.0", date: "2026-12-22", items: [
            "歌单能改名、移歌、批量下载",
        ]),
        Entry(version: "0.28.0", date: "2026-12-22", items: [
            "播放页显示真实来源",
        ]),
        Entry(version: "0.27.0", date: "2026-12-22", items: [
            "下载限并发，不再一堆一起抢带宽",
        ]),
        Entry(version: "0.26.0", date: "2026-12-22", items: [
            "长列表改懒加载，滚动更顺",
        ]),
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
                    Text("0.14 → 现在，每一步都记在这里。")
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
        .preferredColorScheme(TrlaAppearance.storedScheme)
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
