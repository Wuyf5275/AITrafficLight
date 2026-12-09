import AITrafficLightCore
import SwiftUI

struct QuotaCapsuleView: View {
    @ObservedObject var coordinator: MonitorCoordinator
    @ObservedObject private var interaction: DetailInteraction
    private let inFloatingCapsule: Bool

    init(coordinator: MonitorCoordinator, inFloatingCapsule: Bool = false) {
        self.coordinator = coordinator
        self.interaction = coordinator.detailInteraction
        self.inFloatingCapsule = inFloatingCapsule
    }

    private var isActiveHost: Bool { inFloatingCapsule != coordinator.isNotchActive }

    var body: some View {
        let codex = QuotaWindow.menuBarWindow(in: coordinator.codexQuota, for: .codex)
        let antigravity = QuotaWindow.menuBarWindow(in: coordinator.antigravityQuota, for: .antigravity)
        let isNotch = coordinator.isNotchActive
        let isLeft = coordinator.notchSide == .right
        let summary = [
            summaryLine(.codex, window: codex, state: coordinator.codexQuotaState),
            summaryLine(.antigravity, window: antigravity, state: coordinator.antigravityQuotaState)
        ].joined(separator: "\n")

        Button {
            if isActiveHost { interaction.click(.quota) }
        } label: {
            GeometryReader { geometry in
                // Only the available space can change the arrangement when quotas refresh.
                let stacked = geometry.size.width < 84 * coordinator.instrumentScale
                gaugePair(codex, antigravity, stacked: stacked)
                    .background {
                        if isNotch && isActiveHost { NotchControlRow().accessibilityHidden(true) }
                    }
                    .frame(width: geometry.size.width, height: geometry.size.height)
            }
            .notchInstrumentHousing(scale: coordinator.instrumentScale)
            .padding(isLeft ? .trailing : .leading, isNotch ? 14 : 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                if isNotch {
                    UnevenRoundedRectangle(
                        bottomLeadingRadius: isLeft ? 11 : 0,
                        bottomTrailingRadius: isLeft ? 0 : 11,
                        style: .continuous
                    )
                    .fill(.black)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityLabel("剩余额度")
        .accessibilityValue(summary)
        .instrumentSizeMenu($coordinator.displaySize)
        .background {
            if isActiveHost {
                QuotaDetailsPanel(presentation: interaction.presentation, interaction: interaction) { width, maxHeight in
                    QuotaDetailsView(codex: coordinator.codexQuotaState, antigravity: coordinator.antigravityQuotaState,
                                     canRefresh: coordinator.canRefreshQuota, refresh: coordinator.retryQuota,
                                     width: width, maxHeight: maxHeight)
                }
            }
        }
    }

    private func gaugePair(_ codex: QuotaWindow?, _ antigravity: QuotaWindow?,
                           stacked: Bool) -> some View {
        HStack(spacing: 3 * coordinator.instrumentScale) {
            gauge(codex, provider: .codex, stacked: stacked)
            gauge(antigravity, provider: .antigravity, stacked: stacked)
        }
        .padding(.horizontal, coordinator.instrumentScale)
    }

    private func gauge(_ window: QuotaWindow?, provider: AIApp,
                       stacked: Bool) -> some View {
        let scale = coordinator.instrumentScale
        let diameter: CGFloat = (stacked ? 16 : 20) * scale
        let strokeWidth: CGFloat = (stacked ? 1.25 : 1.5) * scale
        let layout = stacked ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 2 * scale))
        return layout {
            badge(window, provider: provider, diameter: diameter, strokeWidth: strokeWidth)
            percentageLabel(window, numberSize: (stacked ? 9.5 : 12) * scale,
                            unitSize: (stacked ? 8 : 9.5) * scale)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
                .frame(minWidth: 0, maxWidth: .infinity, alignment: stacked ? .center : .leading)
        }
        .frame(minWidth: 0, maxWidth: .infinity)
    }

    private func badge(_ window: QuotaWindow?, provider: AIApp,
                       diameter: CGFloat, strokeWidth: CGFloat) -> some View {
        let logoSize = diameter * (provider == .codex ? 0.68 : 0.74)
        return ZStack {
            Circle()
                .fill(LinearGradient(colors: [Color(white: 0.24), Color(white: 0.10)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            Circle()
                .strokeBorder(Color(white: 0.30),
                              style: StrokeStyle(lineWidth: strokeWidth, dash: window == nil ? [2, 2] : []))
            if let remaining = window?.remainingPercent, remaining > 0 {
                Circle()
                    .inset(by: strokeWidth / 2)
                    .trim(from: 0, to: CGFloat(remaining / 100))
                    .stroke(Color(white: 0.94), style: StrokeStyle(lineWidth: strokeWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            ServiceLogo(app: provider)
                .frame(width: logoSize, height: logoSize)
                .accessibilityHidden(true)
        }
        .frame(width: diameter, height: diameter)
    }

    private func percentageLabel(_ window: QuotaWindow?, numberSize: CGFloat, unitSize: CGFloat) -> Text {
        let label = window?.remainingLabel ?? "—"
        let hasPercent = label.hasSuffix("%")
        let number = Text(verbatim: hasPercent ? String(label.dropLast()) : label)
            .font(.system(size: numberSize, weight: .bold, design: .rounded).monospacedDigit())
            .foregroundColor(.white)
        guard hasPercent else { return number }
        let unit = Text(verbatim: "%")
            .font(.system(size: unitSize, weight: .semibold, design: .rounded))
            .foregroundColor(Color(white: 0.88))
        return Text("\(number)\(unit)")
    }

    private func summaryLine(_ app: AIApp, window: QuotaWindow?, state: QuotaDisplayState) -> String {
        [app.displayName, window.map { "\($0.label) · 剩余 \($0.remainingLabel)" }, state.detailStatusText(for: app),
         app == .antigravity && state.status == .stale ? state.updateLabel(for: app, now: Date()) : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }
}
