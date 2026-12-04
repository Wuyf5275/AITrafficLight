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

        // 3. Expanded Dynamic Island — Minimalist Cat (Attention + Working + Done)
        try savePNG(
            view: expandedIslandPreview(theme: .minimalCat, mood: .attention, isNotch: true),
            to: outputDir.appendingPathComponent("03_expanded_cat.png")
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
    }

    private static var motionFilmstripView: some View {
        let frames: [Double] = [0.05, 0.38, 0.72, 1.15, 1.85]
        return VStack(alignment: .leading, spacing: 14) {
            Text("左侧刘海宠物实时动效分解（巡逻转身 · 抬爪招手 · 冒泡欢呼）")
                .font(.system(size: 16, weight: .bold, design: .rounded))
                .foregroundStyle(.white)

            filmstripRow(title: "Claude · 进行中（百褶裙穿搭 + 暖金星芒数据流巡逻）", theme: .appleAura, mood: .working, times: frames)
            filmstripRow(title: "Claude · 待处理（黑丝穿搭 + 红橘双色赛博雷达双连跳）", theme: .appleAura, mood: .attention, times: [0.08, 0.18, 0.50, 0.82, 1.10])
            filmstripRow(title: "Claude · 已完成（白丝穿搭 + 暖橘旋转极光环礼花）", theme: .appleAura, mood: .done, times: frames)
            filmstripRow(title: "大肥鱼 · 进行中（百褶裙穿搭 + 赛博青蓝数据流巡逻）", theme: .deepseekWhale, mood: .working, times: frames)
            filmstripRow(title: "布偶猫 · 进行中（左右软弹小跑转身 + 小粉爪印拖尾）", theme: .minimalCat, mood: .working, times: frames)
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
                Text("海双布偶猫 · 复古像素柴犬 · 元气爱心小鸡 · Claude 暖光少女 · DeepSeek 大肥鱼")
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

            notchBarDemoRow(label: "海双布偶猫 · 空闲打盹（刘海双耳）", theme: .minimalCat, mood: .idle, mode: .notch)
            notchBarDemoRow(label: "复古像素柴犬 · 进行中（刘海双耳）", theme: .pixelPet, mood: .working, mode: .notch)
            notchBarDemoRow(label: "DeepSeek 大肥鱼 · 待处理+进行中+已完成（刘海双耳）", theme: .deepseekWhale, mood: .attention, mode: .notch)
            notchBarDemoRow(label: "元气爱心小鸡 · 已完成庆祝（顶置灵动岛）", theme: .mochiGhost, mood: .done, mode: .topIsland)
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
        coord.notchHeight = 34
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
                    staticTime: 1.15
                )
                .frame(width: size.width + 20, height: size.height + 16, alignment: .top)
            }
            .frame(width: 560, height: mode == .floating ? 56 : 44, alignment: .top)
        }
    }

    private static func expandedIslandPreview(theme: IslandTheme, mood: IslandMood, isNotch: Bool) -> some View {
        let coord = MonitorCoordinator()
        coord.theme = theme
        coord.hasNotchScreen = isNotch
        coord.dockMode = isNotch ? .notch : .topIsland
        coord.notchPhysicalWidth = 176
        coord.notchHeight = 34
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
                staticTime: 1.15
            )
            .frame(width: size.width + 36, height: size.height + 32, alignment: .top)
        }
        .frame(width: size.width + 64, height: size.height + 44, alignment: .top)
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
