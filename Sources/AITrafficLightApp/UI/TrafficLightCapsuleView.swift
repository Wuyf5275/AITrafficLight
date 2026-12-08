import AITrafficLightCore
import SwiftUI

struct TrafficLightCapsuleView: View {
    @ObservedObject var coordinator: MonitorCoordinator
    let onTapLight: (DrawerFilter) -> Void
    let onRedHover: (Bool) -> Void

    @State private var redPulse = false
    @State private var yellowBreathe = false
    @State private var greenPulse = false

    static func requiredWidth(
        isNotch: Bool,
        red: Int,
        yellow: Int,
        green: Int,
        notchOverlap: CGFloat = 14
    ) -> CGFloat {
        if isNotch {
            // 18pt leading + 6pt inner pad + 3*(17+2)pt buttons + 2*7pt spacing + 6pt inner pad + 8pt trailing + buffer
            return notchOverlap + 98
        } else {
            return 126
        }
    }

    var body: some View {
        let isNotch = coordinator.isNotchActive
        Group {
            if isNotch {
                notchBody
            } else {
                floatingBody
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

    private var notchBody: some View {
        lightsRow(compact: true)
            .padding(.horizontal, 6)
            .padding(.vertical, 2.5)
            .background(Color.white.opacity(0.075), in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.75)
            )
            .padding(.leading, 18)
            .padding(.trailing, 8)
            .frame(height: 32)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(Color.black)
            .clipShape(
                UnevenRoundedRectangle(
                    topLeadingRadius: 0,
                    bottomLeadingRadius: 0,
                    bottomTrailingRadius: 11,
                    topTrailingRadius: 0,
                    style: .continuous
                )
            )
    }

    private var floatingBody: some View {
        HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.white.opacity(0.32))
                .padding(.leading, 2)
                .onTapGesture {
                    onTapLight(.all)
                }

            lightsRow(compact: false)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(height: 36)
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
    }

    @ViewBuilder
    private func lightsRow(compact: Bool) -> some View {
        HStack(spacing: compact ? 7 : 8) {
            LightPillButton(
                color: Color(red: 1.0, green: 0.27, blue: 0.23),
                numberColor: .white,
                count: coordinator.redCount,
                isActive: coordinator.redCount > 0,
                isAnimating: redPulse && coordinator.redCount > 0,
                isSelected: coordinator.drawerPresentation == .redSummary ||
                    (coordinator.drawerPresentation == .taskList && coordinator.selectedFilter == .red),
                compact: compact,
                helpText: ""
            ) {
                onTapLight(.red)
            }
            .accessibilityLabel("待处理")
            .accessibilityValue("\(coordinator.redCount) 项")
            .onHover(perform: onRedHover)

            LightPillButton(
                color: Color(red: 1.0, green: 0.84, blue: 0.04),
                numberColor: Color.black.opacity(0.88),
                count: coordinator.yellowCount,
                isActive: coordinator.yellowCount > 0,
                isAnimating: yellowBreathe && coordinator.yellowCount > 0,
                isSelected: coordinator.drawerPresentation == .taskList && coordinator.selectedFilter == .yellow,
                compact: compact,
                helpText: "进行中"
            ) {
                onTapLight(.yellow)
            }

            LightPillButton(
                color: Color(red: 0.19, green: 0.82, blue: 0.35),
                numberColor: Color.black.opacity(0.88),
                count: coordinator.greenCount,
                isActive: coordinator.greenCount > 0,
                isAnimating: greenPulse && coordinator.greenCount > 0,
                isSelected: coordinator.drawerPresentation == .taskList && coordinator.selectedFilter == .green,
                compact: compact,
                helpText: "已完成 · 未读"
            ) {
                onTapLight(.green)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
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
    let helpText: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        let dotSize: CGFloat = compact ? 17 : 19
        let glowSize: CGFloat = compact ? 22 : 24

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
                                .font(.system(size: compact ? 10.5 : 11.5, weight: .heavy, design: .rounded))
                                .monospacedDigit()
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                                .foregroundStyle(numberColor)
                                .padding(.horizontal, 1.5)
                        }
                    }
                    .scaleEffect(isAnimating ? 1.07 : 1.0)
            }
            .frame(width: dotSize + 2, height: dotSize + 2)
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
        .help(helpText)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}
