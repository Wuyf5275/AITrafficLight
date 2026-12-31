import AITrafficLightCore
import AppKit
import QuartzCore
import SwiftUI

struct TrafficLightCapsuleView: View {
    @ObservedObject var coordinator: MonitorCoordinator
    let onTapLight: (DrawerFilter) -> Void
    let onTapQuickSend: () -> Void

    static func requiredWidth(
        isNotch: Bool,
        red: Int,
        yellow: Int,
        green: Int,
        notchOverlap: CGFloat = 14
    ) -> CGFloat {
        if isNotch {
            // 18pt leading + 6pt inner pad + 3*(17+2)pt lights + 2*7pt spacing + divider + compose(19pt) + 6pt pad + 8pt trailing + buffer
            return notchOverlap + 130
        } else {
            return 160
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
    }

    private var notchBody: some View {
        let isLeft = (coordinator.notchSide == .left)
        return lightsRow(compact: true)
            .padding(.horizontal, 6)
            .padding(.vertical, 2.5)
            .background(Color.white.opacity(0.075), in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.75)
            )
            .padding(.leading, isLeft ? 8 : 18)
            .padding(.trailing, isLeft ? 18 : 8)
            .frame(height: 32)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isLeft ? .trailing : .leading)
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
                shouldPulse: coordinator.redCount > 0,
                pulseDuration: 0.9,
                isSelected: coordinator.isDrawerOpen && coordinator.drawerMode == .tasks && coordinator.selectedFilter == .red,
                compact: compact,
                helpText: "待处理（待审批 / 待选择 / 待输入）"
            ) {
                onTapLight(.red)
            }

            LightPillButton(
                color: Color(red: 1.0, green: 0.84, blue: 0.04),
                numberColor: Color.black.opacity(0.88),
                count: coordinator.yellowCount,
                isActive: coordinator.yellowCount > 0,
                shouldPulse: coordinator.yellowCount > 0,
                pulseDuration: 1.6,
                isSelected: coordinator.isDrawerOpen && coordinator.drawerMode == .tasks && coordinator.selectedFilter == .yellow,
                compact: compact,
                helpText: "进行中"
            ) {
                onTapLight(.yellow)
            }

            // Green (completed/unread) uses a steady glow instead of a permanent 60fps loop
            // so unread items sitting in the notch do not keep WindowServer/GPU awake continuously.
            LightPillButton(
                color: Color(red: 0.19, green: 0.82, blue: 0.35),
                numberColor: Color.black.opacity(0.88),
                count: coordinator.greenCount,
                isActive: coordinator.greenCount > 0,
                shouldPulse: false,
                pulseDuration: 0,
                isSelected: coordinator.isDrawerOpen && coordinator.drawerMode == .tasks && coordinator.selectedFilter == .green,
                compact: compact,
                helpText: "已完成 · 未读"
            ) {
                onTapLight(.green)
            }

            Rectangle()
                .fill(Color.white.opacity(0.20))
                .frame(width: 0.8, height: compact ? 11 : 13)
                .padding(.horizontal, compact ? -1 : 0)

            QuickSendCapsuleButton(
                isSelected: coordinator.isComposerOpen,
                compact: compact,
                action: onTapQuickSend
            )
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

private struct QuickSendCapsuleButton: View {
    let isSelected: Bool
    let compact: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        let size: CGFloat = compact ? 17 : 19

        Button(action: action) {
            ZStack {
                Circle()
                    .fill(
                        isSelected
                            ? Color(red: 0.48, green: 0.68, blue: 1.0).opacity(0.32)
                            : (isHovered ? Color.white.opacity(0.20) : Color.white.opacity(0.11))
                    )
                    .frame(width: size, height: size)
                    .overlay(
                        Circle()
                            .strokeBorder(
                                isSelected
                                    ? Color(red: 0.48, green: 0.68, blue: 1.0).opacity(0.90)
                                    : Color.white.opacity(isHovered ? 0.45 : 0.20),
                                lineWidth: isSelected ? 1.4 : 0.8
                            )
                    )

                Image(systemName: "square.and.pencil")
                    .font(.system(size: compact ? 9.2 : 10.2, weight: .semibold))
                    .foregroundStyle(.white.opacity(isSelected || isHovered ? 0.98 : 0.82))
            }
            .frame(width: size + 2, height: size + 2)
        }
        .buttonStyle(.plain)
        .help("快捷发送新对话")
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

/// GPU-only pulsing halo backed by `CABasicAnimation` on a `CALayer`.
/// Unlike SwiftUI `withAnimation(.repeatForever)` (which ticks `NSHostingView.layout()` on the CPU at
/// 60–120Hz), `CABasicAnimation` runs entirely inside WindowServer with 0% main-thread CPU overhead.
private struct ActivePulseGlow: NSViewRepresentable {
    let color: Color
    let size: CGFloat
    let duration: Double

    func makeNSView(context: Context) -> PulseGlowNSView {
        PulseGlowNSView(nsColor: NSColor(color), size: size, duration: duration)
    }

    func updateNSView(_ nsView: PulseGlowNSView, context: Context) {
        nsView.configure(nsColor: NSColor(color), size: size, duration: duration)
    }
}

private final class PulseGlowNSView: NSView {
    private let glowLayer = CALayer()
    private var currentDuration: Double = 0

    init(nsColor: NSColor, size: CGFloat, duration: Double) {
        super.init(frame: NSRect(x: 0, y: 0, width: size, height: size))
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.addSublayer(glowLayer)
        configure(nsColor: nsColor, size: size, duration: duration)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(nsColor: NSColor, size: CGFloat, duration: Double) {
        let cgColor = nsColor.cgColor
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glowLayer.frame = CGRect(x: 0, y: 0, width: size, height: size)
        glowLayer.cornerRadius = size / 2
        glowLayer.backgroundColor = cgColor
        glowLayer.shadowColor = cgColor
        glowLayer.shadowOpacity = 0.85
        glowLayer.shadowRadius = 2.4
        glowLayer.shadowOffset = .zero
        glowLayer.opacity = 0.16
        CATransaction.commit()

        if currentDuration != duration || glowLayer.animation(forKey: "pulse") == nil {
            currentDuration = duration
            glowLayer.removeAnimation(forKey: "pulse")
            let anim = CABasicAnimation(keyPath: "opacity")
            anim.fromValue = 0.16
            anim.toValue = 0.56
            anim.duration = duration
            anim.autoreverses = true
            anim.repeatCount = .infinity
            anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            anim.isRemovedOnCompletion = false
            glowLayer.add(anim, forKey: "pulse")
        }
    }
}

private struct LightPillButton: View {
    let color: Color
    let numberColor: Color
    let count: Int
    let isActive: Bool
    let shouldPulse: Bool
    let pulseDuration: Double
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
                    if shouldPulse && pulseDuration > 0 {
                        ActivePulseGlow(color: color, size: glowSize, duration: pulseDuration)
                            .frame(width: glowSize, height: glowSize)
                            .allowsHitTesting(false)
                    } else {
                        Circle()
                            .fill(color.opacity(0.32))
                            .frame(width: glowSize, height: glowSize)
                            .blur(radius: 2.0)
                    }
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
