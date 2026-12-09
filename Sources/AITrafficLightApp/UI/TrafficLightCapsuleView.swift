import AITrafficLightCore
import SwiftUI

struct TrafficLightCapsuleView: View {
    private static let floatingSpacing: CGFloat = 4
    @ObservedObject var coordinator: MonitorCoordinator
    let onTapLight: (DrawerFilter) -> Void

    @State private var hoveredFilter: DrawerFilter?
    @State private var redPulse = false
    @State private var yellowBreathe = false
    @State private var greenPulse = false

    static func floatingWidth(for size: InstrumentSize) -> CGFloat {
        ((126 + floatingSpacing) * size.scale).rounded() + size.preferredWidth
    }

    var body: some View {
        let isNotch = coordinator.isNotchActive
        Group {
            if isNotch {
                notchBody
            } else {
                HStack(spacing: Self.floatingSpacing * coordinator.instrumentScale) {
                    floatingBody
                    QuotaCapsuleView(coordinator: coordinator, inFloatingCapsule: true)
                        .frame(width: coordinator.displaySize.preferredWidth)
                }
            }
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 0.72).repeatForever(autoreverses: true)) {
                redPulse = true
            }
            withAnimation(.easeInOut(duration: 1.35).repeatForever(autoreverses: true)) {
                yellowBreathe = true
            }
            withAnimation(.easeInOut(duration: 0.82).repeatForever(autoreverses: true)) {
                greenPulse = true
            }
        }
    }

    private func hoverHousing(_ filter: DrawerFilter?) {
        hoveredFilter = filter
        coordinator.detailInteraction.hoverTaskHousing(filter)
    }

    private var notchBody: some View {
        let isLeft = coordinator.notchSide == .left
        return lightsRow(compact: true)
            .background { NotchControlRow().accessibilityHidden(true) }
            .padding(.horizontal, coordinator.compactNotchLights ? 2 : 4)
            .notchInstrumentHousing(scale: coordinator.instrumentScale)
            .padding(isLeft ? .trailing : .leading, 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black)
            .clipShape(
                UnevenRoundedRectangle(
                    topLeadingRadius: 0,
                    bottomLeadingRadius: isLeft ? 11 : 0,
                    bottomTrailingRadius: isLeft ? 0 : 11,
                    topTrailingRadius: 0,
                    style: .continuous
                )
            )
            .environment(\.layoutDirection, .leftToRight)
            .modifier(TaskHousingHover(onChange: hoverHousing))
            .instrumentSizeMenu($coordinator.displaySize)
    }

    private var floatingBody: some View {
        HStack(spacing: 8 * coordinator.instrumentScale) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 9 * coordinator.instrumentScale, weight: .semibold))
                .foregroundStyle(.white.opacity(0.32))
                .padding(.leading, 2)
                .onTapGesture {
                    onTapLight(.all)
                }

            lightsRow(compact: false)
        }
        .padding(.horizontal, 10 * coordinator.instrumentScale)
        .padding(.vertical, 7 * coordinator.instrumentScale)
        .frame(height: (36 * coordinator.instrumentScale).rounded())
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .background(
            ZStack {
                VisualEffectView(material: .hudWindow, blendingMode: .behindWindow, emphasized: true)
                Color(red: 0.08, green: 0.09, blue: 0.11).opacity(0.82)
            }
        )
        .preferredColorScheme(.dark)
        .clipShape(Capsule())
        .overlay(
            Capsule()
                .strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
        )
        .modifier(TaskHousingHover(onChange: hoverHousing))
        .instrumentSizeMenu($coordinator.displaySize)
    }

    @ViewBuilder
    private func lightsRow(compact: Bool) -> some View {
        let narrow = compact && coordinator.compactNotchLights
        HStack(spacing: compact ? 0 : 8 * coordinator.instrumentScale) {
            LightPillButton(
                color: Color(red: 1.0, green: 0.27, blue: 0.23),
                numberColor: .white,
                count: coordinator.redCount,
                isActive: coordinator.redCount > 0,
                isAnimating: redPulse && coordinator.redCount > 0,
                isSelected: coordinator.isDrawerOpen && coordinator.selectedFilter == .red,
                compact: compact,
                narrow: narrow,
                sizeScale: coordinator.instrumentScale,
                helpText: "待处理（待审批 / 待选择 / 待输入）",
                isHovered: hoveredFilter == .red
            ) {
                onTapLight(.red)
            }
            .anchorPreference(key: LampBounds.self, value: .bounds) { [.red: $0] }
            if compact { Spacer(minLength: 0) }

            LightPillButton(
                color: Color(red: 1.0, green: 0.84, blue: 0.04),
                numberColor: Color.black.opacity(0.88),
                count: coordinator.yellowCount,
                isActive: coordinator.yellowCount > 0,
                isAnimating: yellowBreathe && coordinator.yellowCount > 0,
                isSelected: coordinator.isDrawerOpen && coordinator.selectedFilter == .yellow,
                compact: compact,
                narrow: narrow,
                sizeScale: coordinator.instrumentScale,
                helpText: "进行中",
                isHovered: hoveredFilter == .yellow
            ) {
                onTapLight(.yellow)
            }
            .anchorPreference(key: LampBounds.self, value: .bounds) { [.yellow: $0] }
            if compact { Spacer(minLength: 0) }

            LightPillButton(
                color: Color(red: 0.19, green: 0.82, blue: 0.35),
                numberColor: Color.black.opacity(0.88),
                count: coordinator.greenCount,
                isActive: coordinator.greenCount > 0,
                isAnimating: greenPulse && coordinator.greenCount > 0,
                isSelected: coordinator.isDrawerOpen && coordinator.selectedFilter == .green,
                compact: compact,
                narrow: narrow,
                sizeScale: coordinator.instrumentScale,
                helpText: "已完成 · 未读",
                isHovered: hoveredFilter == .green
            ) {
                onTapLight(.green)
            }
            .anchorPreference(key: LampBounds.self, value: .bounds) { [.green: $0] }
        }
        .padding(.horizontal, compact && !narrow ? 2 : 0)
    }
}

private struct LightPillButton: View {
    let color: Color
    let numberColor: Color
    let count: Int
    let isActive: Bool
    let isAnimating: Bool
    let isSelected: Bool
    let compact: Bool
    let narrow: Bool
    let sizeScale: CGFloat
    let helpText: String
    let isHovered: Bool
    let action: () -> Void

    var body: some View {
        let buttonSize: CGFloat = (narrow ? 18 : (compact ? 22 : 21)) * sizeScale
        let dotSize = buttonSize - 2 * sizeScale
        let glowSize: CGFloat = (narrow ? 20 : 24) * sizeScale
        let countFontSize: CGFloat = (compact ? (narrow ? 11 : 12) : 11.5) * sizeScale

        Button(action: action) {
            ZStack {
                if isActive {
                    Circle()
                        .fill(color.opacity(isAnimating ? 0.55 : 0.20))
                        .frame(width: glowSize, height: glowSize)
                        .blur(radius: isAnimating ? 3.2 : 1.5)
                }

                Circle()
                    .fill(isActive ? color : color.opacity(0.24))
                    .frame(width: dotSize, height: dotSize)
                    .overlay(
                        Circle()
                            .strokeBorder(
                                isSelected
                                    ? Color.white.opacity(0.85)
                                    : Color.white.opacity(isActive ? 0.45 : 0.14),
                                lineWidth: isSelected ? 1.5 : 0.8
                            )
                    )
                    .overlay {
                        if count > 0 {
                            Text(count > 99 ? "99+" : "\(count)")
                                .font(.system(size: countFontSize, weight: compact ? .bold : .heavy, design: .rounded))
                                .monospacedDigit()
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                                .foregroundStyle(numberColor)
                                .padding(.horizontal, 1.5)
                        }
                    }
                    .scaleEffect(isAnimating ? 1.07 : 1.0)
            }
            .frame(width: buttonSize, height: buttonSize)
            .background(
                Circle()
                    .fill(
                        isSelected
                            ? Color.white.opacity(0.18)
                            : (isHovered ? Color.white.opacity(0.10) : Color.clear)
                    )
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(helpText)
        .accessibilityValue(Text("\(count)"))
    }
}
