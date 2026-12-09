import Combine

public enum DrawerFilter: String, CaseIterable, Identifiable, Sendable {
    case all, red, yellow, green

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .all: return "全部"
        case .red: return "待处理"
        case .green: return "已完成"
        case .yellow: return "进行中"
        }
    }
}

/// Both wings share one presentation so a preview cannot replace an explicitly opened panel.
@MainActor
public final class DetailInteraction: ObservableObject {
    public enum Target: Equatable, Sendable {
        case tasks(DrawerFilter), quota

        fileprivate func sharesPanel(with other: Self) -> Bool {
            switch (self, other) {
            case (.tasks, .tasks), (.quota, .quota): return true
            default: return false
            }
        }
    }

    public enum Presentation: Equatable, Sendable {
        case preview(Target), pinned(Target)

        public var target: Target {
            switch self {
            case let .preview(target), let .pinned(target): return target
            }
        }
    }

    @Published public private(set) var presentation: Presentation?
    private var hoveredControl: Target?
    private var isInNotchGap = false
    private var trigger: Target? {
        // Both wings extend slightly behind the camera. Their invisible padding is blank.
        isInNotchGap ? .tasks(.all) : hoveredControl
    }
    private var suppressedTrigger: Target?
    private var overPanel = false
    private var pending: Task<Void, Never>?
    private let openDelay: Duration
    private let closeDelay: Duration

    public init(openDelay: Duration = .milliseconds(180), closeDelay: Duration = .milliseconds(240)) {
        self.openDelay = openDelay
        self.closeDelay = closeDelay
    }

    public func hover(_ target: Target, inside: Bool) {
        let previous = trigger
        if inside {
            guard hoveredControl != target else { return }
            hoveredControl = target
        } else {
            guard hoveredControl == target else { return }
            hoveredControl = nil
        }
        updateTrigger(previous: previous)
    }

    public func hoverTaskHousing(_ filter: DrawerFilter?) {
        if let filter {
            hover(.tasks(filter), inside: true)
        } else if let target = hoveredControl, case .tasks = target {
            hover(target, inside: false)
        }
    }

    public func hoverNotchGap(inside: Bool) {
        guard isInNotchGap != inside else { return }
        let previous = trigger
        isInNotchGap = inside
        updateTrigger(previous: previous)
    }

    private func updateTrigger(previous: Target?) {
        // Nested tracking areas can enter or exit in either order.
        guard previous != trigger else { return }
        suppressedTrigger = nil
        updatePreview()
    }

    public func hoverPanel(for target: Target, inside: Bool) {
        guard presentation?.target.sharesPanel(with: target) == true, overPanel != inside else { return }
        overPanel = inside
        updatePreview()
    }

    public func click(_ target: Target) {
        if presentation == .pinned(target) { dismiss() }
        else { present(.pinned(target)) }
    }

    public func dismiss() {
        // A stationary pointer should not reopen a panel just closed by click or Escape.
        suppressedTrigger = trigger
        present(nil)
    }

    private func updatePreview() {
        pending?.cancel()
        pending = nil
        if case .pinned = presentation { return }
        if overPanel { return }
        let next = trigger.flatMap { $0 == suppressedTrigger ? nil : Presentation.preview($0) }
        guard next != presentation else { return }
        let delay = next == nil ? closeDelay : openDelay
        pending = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            self?.present(next)
        }
    }

    private func present(_ next: Presentation?) {
        pending?.cancel()
        pending = nil
        let samePanel = presentation.map { next?.target.sharesPanel(with: $0.target) == true } ?? false
        if !samePanel { overPanel = false }
        if presentation != next { presentation = next }
    }
}
