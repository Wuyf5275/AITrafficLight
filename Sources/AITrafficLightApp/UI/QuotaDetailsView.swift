import AITrafficLightCore
import SwiftUI

struct QuotaDetailsView: View {
    let codex: QuotaDisplayState
    let antigravity: QuotaDisplayState
    let canRefresh: Bool
    let refresh: () -> Void
    let width: CGFloat
    let maxHeight: CGFloat

    private var actionTitle: String {
        if !canRefresh { return "刷新中…" }
        let needsRetry = [codex, antigravity].contains { state in
            switch state.status {
            case .failed, .unavailable, .stale, .local: return true
            case .pending, .live: return false
            }
        }
        return needsRetry ? "立即重试" : "立即刷新"
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("剩余额度")
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                Button(action: refresh) {
                    Label(actionTitle, systemImage: "arrow.clockwise")
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(.white.opacity(0.09), in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(!canRefresh)
            }
            .padding(.horizontal, 14)
            .frame(height: 42)
            Divider().overlay(.white.opacity(0.14))

            // Only the presented detail hosts a clock. Refreshing the text never queries a provider.
            TimelineView(.everyMinute) { clock in
                let content = VStack(spacing: 8) {
                    service(.codex, state: codex, now: clock.date)
                    service(.antigravity, state: antigravity, now: clock.date)
                }
                .padding(10)
                let bodyLimit = max(1, maxHeight - 43)
                ViewThatFits(in: .vertical) {
                    content.fixedSize(horizontal: false, vertical: true)
                    ScrollView { content }.frame(maxHeight: bodyLimit)
                }
            }
        }
        .frame(width: width)
        .foregroundStyle(.white)
        .detailPanelSurface()
    }

    private func service(_ app: AIApp, state: QuotaDisplayState, now: Date) -> some View {
        let windows = state.windows
        let menuWindow = QuotaWindow.menuBarWindow(in: windows, for: app)
        let menuIndex = menuWindow.flatMap { windows.firstIndex(of: $0) }
        var rowOrder = Array(windows.indices)
        if app == .antigravity, let menuIndex, menuIndex != 0 {
            rowOrder.remove(at: menuIndex)
            rowOrder.insert(menuIndex, at: 0)
        }
        // A different quota window can still need the user's attention.
        let iconTint = QuotaWindow.leastRemaining(in: windows)?.level.warningTint ?? app.displayTint
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                ServiceLogoBadge(app: app, tint: iconTint)
                Text(verbatim: app.displayName)
                    .font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 4)
                if let update = state.updateLabel(for: app, now: now) {
                    Text(verbatim: update)
                        .font(.system(size: 10.5).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.65))
                }
            }
            .padding(.vertical, 8)
            if let status = state.detailStatusText(for: app) {
                Text(status)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.76))
                    .padding(.bottom, 8)
            }
            ForEach(rowOrder, id: \.self) { index in
                Divider().overlay(.white.opacity(0.08))
                QuotaDetailRow(window: windows[index], representsTopBar: index == menuIndex, now: now)
            }
        }
        .padding(.horizontal, 11)
        .background(.white.opacity(0.075), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(.white.opacity(0.09), lineWidth: 0.6)
                .allowsHitTesting(false)
        }
    }
}

private struct QuotaDetailRow: View {
    let window: QuotaWindow
    let representsTopBar: Bool
    let now: Date

    var body: some View {
        let countdown = QuotaResetCountdown.label(resetsAt: window.resetsAt, now: now)
        let reset = window.resetsAt.map { QuotaDetailDate.absolute($0, now: now) }
        let level = window.level
        let notice = level.notice(remaining: window.remainingPercent)
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(verbatim: window.label)
                    .font(.system(size: 12.5, weight: .medium))
                    .lineLimit(2)
                if representsTopBar {
                    Text("顶栏")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.8))
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 3))
                        .help("顶栏显示此项的剩余额度")
                }
                Spacer(minLength: 4)
                HStack(spacing: 7) {
                    if let notice {
                        Label(notice.title, systemImage: notice.symbol)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(level.meterTint)
                    }
                    GeometryReader { geometry in
                        let fraction = level == .unknown ? 0 : window.remainingPercent / 100
                        ZStack(alignment: .leading) {
                            Capsule().fill(level.warningTint?.opacity(0.23) ?? .white.opacity(0.14))
                            if fraction > 0 {
                                Capsule().fill(level.meterTint)
                                    .frame(width: max(1, geometry.size.width * fraction))
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(width: 41, height: 4)
                    Text(verbatim: window.remainingLabel)
                        .font(.system(size: 14, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(level.meterTint)
                        .frame(minWidth: 40, alignment: .trailing)
                }
                .fixedSize()
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Label(countdown, systemImage: "clock")
                    .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white.opacity(reset == nil ? 0.62 : 0.85))
                Spacer(minLength: 2)
                if let reset {
                    Text(verbatim: reset)
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.65))
                }
            }
        }
        .padding(.vertical, 7)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: [window.label, "剩余 \(window.remainingLabel)", notice?.title,
                                            countdown, reset.map { "重置时间 \($0)" },
                                            representsTopBar ? "显示在顶栏" : nil]
            .compactMap { $0 }.joined(separator: "，")))
    }
}

private extension QuotaLevel {
    var warningTint: Color? {
        switch self {
        case .low: return Color(red: 1.0, green: 0.77, blue: 0.33)
        case .critical: return Color(red: 1.0, green: 0.49, blue: 0.45)
        case .normal, .unknown: return nil
        }
    }

    var meterTint: Color {
        warningTint ?? (self == .unknown ? Color(white: 0.66) : Color(red: 0.53, green: 0.85, blue: 0.65))
    }

    func notice(remaining: Double) -> (title: String, symbol: String)? {
        switch self {
        case .low: return ("偏低", "exclamationmark.triangle.fill")
        case .critical: return (remaining == 0 ? "已用尽" : "即将用尽", "exclamationmark.circle.fill")
        case .normal, .unknown: return nil
        }
    }
}

private enum QuotaDetailDate {
    static let time = Date.FormatStyle(locale: Locale(identifier: "zh_CN"),
                                       calendar: Calendar(identifier: .gregorian), timeZone: .autoupdatingCurrent)
        .hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)

    static func absolute(_ date: Date, now: Date) -> String {
        let style = time.month().day()
        return date.formatted(Calendar.autoupdatingCurrent.isDate(date, equalTo: now, toGranularity: .year)
                              ? style : style.year())
    }

    static func updated(_ date: Date, now: Date) -> String {
        Calendar.autoupdatingCurrent.isDate(date, inSameDayAs: now) ? date.formatted(time) : absolute(date, now: now)
    }
}

extension QuotaDisplayState {
    func updateLabel(for app: AIApp, now: Date) -> String? {
        guard let observedAt else { return nil }
        let date = QuotaDetailDate.updated(observedAt, now: now)
        return app == .antigravity ? "上次成功更新 \(date)" : "更新于 \(date)"
    }

    func detailStatusText(for app: AIApp) -> String? {
        switch status {
        case .pending: return "正在读取额度…"
        case .live: return windows.isEmpty ? "当前账户暂无额度窗口" : nil
        case .local: return "使用本机最近一次会话的额度记录"
        case .stale: return app == .antigravity ? "暂用上次读数，后台将自动重试" : "刷新失败，显示上次读数"
        case .failed: return app == .antigravity ? "暂时无法读取额度，后台将自动重试" : "暂时无法读取额度"
        case .unavailable: return "服务不可用，请检查登录状态和客户端版本"
        }
    }
}
