import AppKit
import SwiftUI

@MainActor
enum SnapshotPreviewRenderer {
    static func renderAll(to outputDir: URL) throws {
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

        // 1. All 5 skins x 4 moods matrix
        try savePNG(
            view: skinsMatrixView,
            to: outputDir.appendingPathComponent("01_all_skins_matrix.png")
        )

        // 2. Compact Notch Island states across skins
        try savePNG(
            view: notchShowcaseView,
            to: outputDir.appendingPathComponent("02_notch_compact_bars.png")
        )

        // 3. Expanded Dynamic Island — Duoduo (Attention + Working + Done)
        try savePNG(
            view: expandedIslandPreview(theme: .minimalCat, mood: .attention, isNotch: true),
            to: outputDir.appendingPathComponent("03_expanded_duoduo.png")
        )

        // 4. Expanded Dynamic Island — DeepSeek Whale (Working / Done)
        try savePNG(
            view: expandedIslandPreview(theme: .deepseekWhale, mood: .done, isNotch: false),
            to: outputDir.appendingPathComponent("04_expanded_whale.png")
        )

        // 5. Multi-frame motion filmstrip showing lively left-wing pet patrol, paw-wave & celebration
        try savePNG(
            view: motionFilmstripView,
            to: outputDir.appendingPathComponent("05_pet_motion_strip.png")
        )

        // 6. Full-island perimeter DeepSeek Whale ("大肥鱼") swim sequence across compact notch bar
        try savePNG(
            view: whalePerimeterSwimShowcaseView,
            to: outputDir.appendingPathComponent("06_whale_island_swim.png")
        )

        // 7. Full-island playful Duoduo ("多多") desktop-pet showcase (Exit -> Run -> Jump -> Cute -> Lick -> Landing!)
        try savePNG(
            view: duoduoCatwalkShowcaseView,
            to: outputDir.appendingPathComponent("07_duoduo_island_play.png")
        )

        // 8. Unified 5-skin Excursion + Smooth Return-to-Box Splash + Instant Attention Return showcase
        try savePNG(
            view: allSkinsExcursionShowcaseView,
            to: outputDir.appendingPathComponent("08_all_skins_excursion.png")
        )
    }

    private static var allSkinsExcursionShowcaseView: some View {
        let rows: [(String, IslandTheme, IslandMood, Double)] = [
            ("多多 · 进行中绕岛奔跑（左侧留毛线球小窝，奔跑带粉脚印+小蝴蝶）", .minimalCat, .working, 6.85),
            ("GPT · 进行中绕岛巡游（左框留 OpenAI 六瓣星结 Logo，带银白光流）", .pixelPet, .working, 7.60),
            ("Gemini · 进行中绕岛巡游（左框留蓝紫四芒星 Logo，带星光拖尾）", .mochiGhost, .working, 8.20),
            ("Claude · 进行中绕岛暖橘巡游（左框留八角星芒 Logo，带暖金光流）", .appleAura, .working, 7.80),
            ("DeepSeek · 进行中绕岛赛博巡游（左框留蓝色小鲸鱼 Logo，带发光舞台与音符）", .deepseekWhale, .working, 10.20),
            ("回框瞬间特效 · 跳回左框果冻回弹 + 双重涟漪光环 + 爱心星光迸发", .minimalCat, .working, 21.56),
            ("待处理规则 · 一旦出现红灯提醒，立刻回到左框进入待处理状态", .minimalCat, .attention, 8.50)
        ]

        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("全 5 款皮肤 · 统一「左框 ↔ 绕岛跑 1~2 圈 ↔ 涟漪回框」与待处理归位")
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Text("进行中定时跳出左框绕岛玩耍，回框带果冻回弹+光环星光；一旦有待处理任务，瞬间回框醒目提醒")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.68))
            }

            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                excursionDemoRow(label: row.0, theme: row.1, mood: row.2, time: row.3)
            }
        }
        .padding(22)
        .background(
            LinearGradient(
                colors: [Color(red: 0.14, green: 0.16, blue: 0.26), Color(red: 0.09, green: 0.10, blue: 0.18)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .preferredColorScheme(.dark)
    }

    private static func excursionDemoRow(label: String, theme: IslandTheme, mood: IslandMood, time: Double) -> some View {
        let coord = MonitorCoordinator()
        coord.theme = theme
        coord.hasNotchScreen = true
        coord.dockMode = .notch
        coord.notchPhysicalWidth = 176
        coord.notchHeight = 32
        coord.previewMoodOverride = mood
        coord.isDrawerOpen = false

        let size = IslandMetrics.compactIslandSize(for: coord)
        let overlayW = size.width + IslandPerimeterMetrics.sideMargin * 2
        let overlayH = size.height + IslandPerimeterMetrics.bottomMargin + 6

        return VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.80))

            ZStack(alignment: .top) {
                VStack(spacing: 0) {
                    LinearGradient(
                        colors: [Color(red: 0.56, green: 0.84, blue: 0.92), Color(red: 0.66, green: 0.88, blue: 0.95)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(height: 32)
                    Color(red: 0.78, green: 0.92, blue: 0.96)
                        .frame(height: 38)
                }
                .frame(width: 560, height: 70)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                DynamicIslandView(
                    coordinator: coord,
                    onTapExpand: { _ in },
                    onHoverChanged: { _ in },
                    onCycleDockMode: {},
                    onResetPosition: {},
                    onClose: {},
                    staticTime: time
                )
                .frame(width: size.width, height: size.height + 6, alignment: .top)

                WhalePerimeterOverlayView(coordinator: coord, staticTime: time)
                    .frame(width: overlayW, height: overlayH, alignment: .top)
            }
            .frame(width: 560, height: 70, alignment: .top)
        }
    }

    private static var duoduoCatwalkShowcaseView: some View {
        let frames: [(String, IslandMood, Double)] = [
            ("1. 跳出左框 · 从左边小框腾空跃出（留毛线球小窝+星光环）", .working, 4.95),
            ("2. 撒欢奔跑 · 追着小蝴蝶冲过刘海底边（带粉色小脚印）", .working, 6.85),
            ("3. 腾空跳跃 · 举起粉肉垫扑向小蝴蝶（爆出金粉星光）", .working, 8.95),
            ("4. 歪头卖萌 · 揣起小爪爪水汪汪放电（飘起粉红爱心）", .working, 11.20),
            ("5. 坐下舔毛 · 眯眼吐小粉舌舔爪子（冒闪亮星星）", .working, 16.50),
            ("6. 丝滑回框 · 跳回左框瞬间果冻回弹 + 粉金涟漪星光", .working, 21.56)
        ]

        return VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("多多 · 全灵动岛漫步 4 大招宠动效")
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Text("左侧留毛线球小窝，多多沿整个灵动岛底边自由来回跑、跳、舔毛、卖萌切换（完全点击穿透）")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.68))
            }

            ForEach(Array(frames.enumerated()), id: \.offset) { _, item in
                duoduoNotchPlayRow(label: item.0, mood: item.1, time: item.2)
            }
        }
        .padding(24)
        .background(
            LinearGradient(
                colors: [Color(red: 0.16, green: 0.15, blue: 0.24), Color(red: 0.10, green: 0.10, blue: 0.17)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .preferredColorScheme(.dark)
    }

    private static func duoduoNotchPlayRow(label: String, mood: IslandMood, time: Double) -> some View {
        let coord = MonitorCoordinator()
        coord.theme = .minimalCat
        coord.hasNotchScreen = true
        coord.dockMode = .notch
        coord.notchPhysicalWidth = 176
        coord.notchHeight = 32
        coord.previewMoodOverride = mood
        coord.isDrawerOpen = false

        let size = IslandMetrics.compactIslandSize(for: coord)
        let overlayW = size.width + IslandPerimeterMetrics.sideMargin * 2
        let overlayH = size.height + IslandPerimeterMetrics.bottomMargin + 6

        return VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.78))

            ZStack(alignment: .top) {
                VStack(spacing: 0) {
                    LinearGradient(
                        colors: [Color(red: 0.56, green: 0.84, blue: 0.92), Color(red: 0.66, green: 0.88, blue: 0.95)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(height: 32)
                    Color(red: 0.78, green: 0.92, blue: 0.96)
                        .frame(height: 40)
                }
                .frame(width: 560, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                DynamicIslandView(
                    coordinator: coord,
                    onTapExpand: { _ in },
                    onHoverChanged: { _ in },
                    onCycleDockMode: {},
                    onResetPosition: {},
                    onClose: {},
                    staticTime: time
                )
                .frame(width: size.width, height: size.height + 6, alignment: .top)

                WhalePerimeterOverlayView(coordinator: coord, staticTime: time)
                    .frame(width: overlayW, height: overlayH, alignment: .top)
            }
            .frame(width: 560, height: 72, alignment: .top)
        }
    }

    private static var whalePerimeterSwimShowcaseView: some View {
        let frames: [(String, IslandMood, Double)] = [
            ("1. 真实摆臂奔跑 · 迈腿摆臂拖出青蓝数据流（4 帧循环）", .working, 7.00),
            ("2. 女团热舞 · 举手挥舞叉腰眨眼（脚下脉冲霓虹舞台 + ♪♫）", .working, 10.60),
            ("3. 女团热舞 · 双手胸前比心律动下蹲（头顶亮起青蓝爱心）", .working, 10.88),
            ("4. 女团热舞 · 反手高指扭胯眨眼（左右手真正动起来）", .working, 11.15),
            ("5. 女团热舞 · 双臂张开星形欢呼跳（长发飞扬）", .working, 11.95),
            ("6. 丝滑回框 · 落回左框果冻回弹 + 青蓝水花涟漪", .working, 21.56)
        ]

        return VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("DeepSeek · 低像素鲸鱼少女绕岛巡游 & 蓝色小鲸鱼左框 Logo")
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Text("同套穿搭 4 帧摆臂跑步 + 4 帧女团热舞（挥手叉腰 / 双手比心 / 高指扭胯 / 张臂星形跳），告别僵硬纸片跳")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.68))
            }

            ForEach(Array(frames.enumerated()), id: \.offset) { _, item in
                whaleNotchSwimRow(label: item.0, mood: item.1, time: item.2)
            }
        }
        .padding(24)
        .background(
            LinearGradient(
                colors: [Color(red: 0.14, green: 0.17, blue: 0.28), Color(red: 0.09, green: 0.11, blue: 0.18)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .preferredColorScheme(.dark)
    }

    private static func whaleNotchSwimRow(label: String, mood: IslandMood, time: Double) -> some View {
        let coord = MonitorCoordinator()
        coord.theme = .deepseekWhale
        coord.hasNotchScreen = true
        coord.dockMode = .notch
        coord.notchPhysicalWidth = 176
        coord.notchHeight = 32
        coord.previewMoodOverride = mood
        coord.isDrawerOpen = false

        let size = IslandMetrics.compactIslandSize(for: coord)
        let overlayW = size.width + IslandPerimeterMetrics.sideMargin * 2
        let overlayH = size.height + IslandPerimeterMetrics.bottomMargin + 6

        return VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.78))

            ZStack(alignment: .top) {
                // Simulated bright desktop + top browser bar strip to verify contrast on light backgrounds too
                VStack(spacing: 0) {
                    LinearGradient(
                        colors: [Color(red: 0.56, green: 0.84, blue: 0.92), Color(red: 0.66, green: 0.88, blue: 0.95)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(height: 32)
                    Color(red: 0.78, green: 0.92, blue: 0.96)
                        .frame(height: 38)
                }
                .frame(width: 560, height: 70)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                DynamicIslandView(
                    coordinator: coord,
                    onTapExpand: { _ in },
                    onHoverChanged: { _ in },
                    onCycleDockMode: {},
                    onResetPosition: {},
                    onClose: {},
                    staticTime: time
                )
                .frame(width: size.width, height: size.height + 6, alignment: .top)

                WhalePerimeterOverlayView(coordinator: coord, staticTime: time)
                    .frame(width: overlayW, height: overlayH, alignment: .top)
            }
            .frame(width: 560, height: 70, alignment: .top)
        }
    }

    private static var motionFilmstripView: some View {
        let frames: [Double] = [0.05, 0.38, 0.72, 1.15, 1.85]
        return VStack(alignment: .leading, spacing: 14) {
            Text("左侧刘海宠物实时动效分解（巡逻转身 · 抬爪招手 · 冒泡欢呼）")
                .font(.system(size: 16, weight: .bold, design: .rounded))
                .foregroundStyle(.white)

            filmstripRow(title: "GPT · 进行中（黑白绘本少女敲电脑 + 银白光流）", theme: .pixelPet, mood: .working, times: frames)
            filmstripRow(title: "Gemini · 进行中（蓝紫星芒少女敲电脑 + 星光流）", theme: .mochiGhost, mood: .working, times: frames)
            filmstripRow(title: "Gemini · 待处理（举牌提醒 + 蓝紫珊瑚脉冲雷达环）", theme: .mochiGhost, mood: .attention, times: [0.08, 0.18, 0.50, 0.82, 1.10])
            filmstripRow(title: "Claude · 进行中（暖橘星芒少女敲电脑 + 暖金数据流）", theme: .appleAura, mood: .working, times: frames)
            filmstripRow(title: "DeepSeek · 进行中（低像素鲸鱼少女敲电脑 + 青蓝数据流）", theme: .deepseekWhale, mood: .working, times: frames)
        }
        .padding(22)
        .background(Color(red: 0.09, green: 0.11, blue: 0.16))
        .preferredColorScheme(.dark)
    }

    private static func filmstripRow(title: String, theme: IslandTheme, mood: IslandMood, times: [Double]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.75))
            HStack(spacing: 10) {
                ForEach(Array(times.enumerated()), id: \.offset) { idx, ts in
                    VStack(spacing: 3) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color(red: 0.08, green: 0.10, blue: 0.14))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.7)
                                )
                            CompanionRendererView(
                                theme: theme,
                                mood: mood,
                                size: 28,
                                stageWidth: 64,
                                isCompactStage: true,
                                staticTime: ts
                            )
                        }
                        .frame(width: 74, height: 38)
                        Text(String(format: "%.2fs", ts))
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.45))
                    }
                }
            }
        }
    }

    private static var skinsMatrixView: some View {
        let moods: [IslandMood] = [.idle, .working, .attention, .done]
        return VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("AI 灵动岛 · 5 款皮肤 × 4 种动态表情")
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Text("多多 · GPT · Gemini · Claude · DeepSeek")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.60))
            }

            // Column headers
            HStack(spacing: 14) {
                Text("皮肤")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.5))
                    .frame(width: 112, alignment: .leading)
                ForEach(moods, id: \.self) { mood in
                    HStack(spacing: 5) {
                        Circle().fill(mood.accentColor).frame(width: 7, height: 7)
                        Text(mood.displayName)
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.88))
                    }
                    .frame(width: 112)
                }
            }

            ForEach(IslandTheme.allCases) { theme in
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(theme.menuTitle)
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white)
                        Text(theme.displayName)
                            .font(.system(size: 10.5))
                            .foregroundStyle(theme.chipAccent)
                    }
                    .frame(width: 112, alignment: .leading)

                    ForEach(moods, id: \.self) { mood in
                        ZStack {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(Color.black)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .strokeBorder(
                                            mood == .idle ? Color.white.opacity(0.12) : mood.accentColor.opacity(0.35),
                                            lineWidth: 0.9
                                        )
                                )
                            CompanionRendererView(
                                theme: theme,
                                mood: mood,
                                size: 64,
                                staticTime: 1.15
                            )
                        }
                        .frame(width: 112, height: 86)
                    }
                }
            }
        }
        .padding(26)
        .background(Color(red: 0.08, green: 0.09, blue: 0.12))
        .preferredColorScheme(.dark)
    }

    private static var notchShowcaseView: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text("刘海融合态 & 顶置灵动岛预览")
                .font(.system(size: 18, weight: .bold, design: .rounded))
                .foregroundStyle(.white)

            notchBarDemoRow(label: "多多 · 空闲打盹（刘海双耳）", theme: .minimalCat, mood: .idle, mode: .notch)
            notchBarDemoRow(label: "GPT · 进行中（刘海双耳 + OpenAI 六瓣星结）", theme: .pixelPet, mood: .working, mode: .notch)
            notchBarDemoRow(label: "DeepSeek · 待处理+进行中+已完成（刘海双耳）", theme: .deepseekWhale, mood: .attention, mode: .notch)
            notchBarDemoRow(label: "Gemini · 已完成庆祝（顶置灵动岛）", theme: .mochiGhost, mood: .done, mode: .topIsland)
            notchBarDemoRow(label: "Claude 暖光少女 · 多状态并行（自由悬浮胶囊）", theme: .appleAura, mood: .attention, mode: .floating)
        }
        .padding(26)
        .background(
            LinearGradient(
                colors: [Color(red: 0.14, green: 0.17, blue: 0.28), Color(red: 0.09, green: 0.11, blue: 0.18)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .preferredColorScheme(.dark)
    }

    private static func notchBarDemoRow(label: String, theme: IslandTheme, mood: IslandMood, mode: DockMode) -> some View {
        let coord = MonitorCoordinator()
        coord.theme = theme
        coord.hasNotchScreen = true
        coord.dockMode = mode
        coord.notchPhysicalWidth = 176
        coord.notchHeight = 32
        coord.previewMoodOverride = mood
        coord.isDrawerOpen = false

        let size = IslandMetrics.compactIslandSize(for: coord)
        return VStack(alignment: .leading, spacing: 8) {
            Text(label)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.76))

            ZStack(alignment: .top) {
                // Simulated macOS menu bar wallpaper strip
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color(red: 0.24, green: 0.34, blue: 0.56), Color(red: 0.36, green: 0.26, blue: 0.52)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: 560, height: mode == .floating ? 56 : 44)

                DynamicIslandView(
                    coordinator: coord,
                    onTapExpand: { _ in },
                    onHoverChanged: { _ in },
                    onCycleDockMode: {},
                    onResetPosition: {},
                    onClose: {},
                    staticTime: mood == .working ? 7.40 : 1.85
                )
                .frame(width: size.width + 20, height: size.height + 16, alignment: .top)

                if mood == .working {
                    WhalePerimeterOverlayView(coordinator: coord, staticTime: 7.40)
                        .frame(
                            width: size.width + IslandPerimeterMetrics.sideMargin * 2,
                            height: size.height + IslandPerimeterMetrics.bottomMargin + 6,
                            alignment: .top
                        )
                }
            }
            .frame(width: 560, height: mode == .floating ? 66 : 64, alignment: .top)
        }
    }

    private static func expandedIslandPreview(theme: IslandTheme, mood: IslandMood, isNotch: Bool) -> some View {
        let coord = MonitorCoordinator()
        coord.theme = theme
        coord.hasNotchScreen = isNotch
        coord.dockMode = isNotch ? .notch : .topIsland
        coord.notchPhysicalWidth = 176
        coord.notchHeight = 32
        coord.previewMoodOverride = mood
        coord.isDrawerOpen = true

        let size = IslandMetrics.expandedIslandSize(for: coord)
        return ZStack(alignment: .top) {
            // Vibrant macOS desktop wallpaper backdrop to showcase real frosted glass translucency
            ZStack {
                LinearGradient(
                    colors: [
                        Color(red: 0.16, green: 0.28, blue: 0.58),
                        Color(red: 0.42, green: 0.22, blue: 0.56),
                        Color(red: 0.14, green: 0.36, blue: 0.52)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                Circle()
                    .fill(Color(red: 0.98, green: 0.48, blue: 0.62).opacity(0.55))
                    .frame(width: 260, height: 260)
                    .blur(radius: 46)
                    .offset(x: -120, y: -60)
                Circle()
                    .fill(Color(red: 0.28, green: 0.78, blue: 0.98).opacity(0.55))
                    .frame(width: 280, height: 280)
                    .blur(radius: 48)
                    .offset(x: 130, y: 80)
                Circle()
                    .fill(Color(red: 0.98, green: 0.76, blue: 0.36).opacity(0.40))
                    .frame(width: 200, height: 200)
                    .blur(radius: 42)
                    .offset(x: -40, y: 150)
            }

            DynamicIslandView(
                coordinator: coord,
                onTapExpand: { _ in },
                onHoverChanged: { _ in },
                onCycleDockMode: {},
                onResetPosition: {},
                onClose: {},
                staticTime: 1.85
            )
            .frame(width: size.width + 36, height: size.height + 32, alignment: .top)

            if mood == .working {
                WhalePerimeterOverlayView(coordinator: coord, staticTime: 7.40)
                    .frame(
                        width: size.width + 36 + IslandPerimeterMetrics.sideMargin * 2,
                        height: size.height + 32 + IslandPerimeterMetrics.bottomMargin,
                        alignment: .top
                    )
            }
        }
        .frame(width: size.width + 76, height: size.height + 64, alignment: .top)
        .preferredColorScheme(.dark)
    }

    private static func savePNG<V: View>(view: V, to url: URL) throws {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2.0
        guard let cgImage = renderer.cgImage else {
            throw NSError(domain: "SnapshotPreviewRenderer", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to render CGImage"])
        }
        let rep = NSBitmapImageRep(cgImage: cgImage)
        guard let data = rep.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "SnapshotPreviewRenderer", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
        }
        try data.write(to: url, options: .atomic)
    }
}
