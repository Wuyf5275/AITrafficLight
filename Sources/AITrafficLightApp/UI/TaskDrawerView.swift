import AITrafficLightCore
import SwiftUI

struct TaskDrawerView: View {
    @ObservedObject var coordinator: MonitorCoordinator
    let onSummaryHover: (Bool) -> Void
    let onEndPreview: () -> Void
    let onToggleDockMode: () -> Void
    let onResetPosition: () -> Void
    let onClose: () -> Void

    var body: some View {
        Group {
            if coordinator.drawerPresentation == .redSummary {
                redSummary
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onHover(perform: onSummaryHover)
            } else {
                VStack(spacing: 0) {
                    headerBar
                    Divider().overlay(Color.white.opacity(0.14))
                    taskListArea
                    Divider().overlay(Color.white.opacity(0.14))
                    if coordinator.isPreviewing {
                        previewFooter
                    } else {
                        if let hookError = coordinator.claudeHookErrorMessage, !hookError.isEmpty {
                            hookErrorBanner(hookError)
                            Divider().overlay(Color.white.opacity(0.14))
                        }
                        footerBar
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            ZStack {
                VisualEffectView(material: .hudWindow, blendingMode: .behindWindow, emphasized: true)
                Color(red: 0.08, green: 0.09, blue: 0.11).opacity(0.84)
            }
        )
        .preferredColorScheme(.dark)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(0.20), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var redSummary: some View {
        if let task = coordinator.tasks.first(where: { $0.state == .red }) {
            Button {
                coordinator.jump(to: task)
                onClose()
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Circle().fill(Color.red).frame(width: 7, height: 7)
                        Text(coordinator.isPreviewing ? "示例预览" : "待处理 \(coordinator.redCount)")
                        Text(task.app.displayName)
                        if let project = task.projectName, !project.isEmpty {
                            Text("· \(project)").truncationMode(.middle)
                        }
                        Spacer(minLength: 0)
                        if !coordinator.isPreviewing {
                            Image(systemName: "arrow.up.forward")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    Text(task.title).font(.headline)
                    Text(task.subtitle).font(.callout)
                }
                .lineLimit(1)
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(coordinator.isPreviewing)
        } else {
            Text("当前没有待处理的任务")
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
        }
    }

    private var previewFooter: some View {
        HStack {
            Label("示例预览", systemImage: "eye")
            Spacer()
            Button("返回实时监控", action: onEndPreview)
        }
        .font(.caption)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private var headerBar: some View {
        HStack(spacing: 6) {
            ForEach(DrawerFilter.allCases) { filter in
                FilterPill(
                    title: filter.label,
                    count: countFor(filter),
                    dotColor: colorFor(filter),
                    isSelected: coordinator.selectedFilter == filter
                ) {
                    coordinator.selectedFilter = filter
                }
            }

            Spacer(minLength: 4)

            if coordinator.greenCount > 0 {
                Button {
                    coordinator.markAllGreenRead()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 11))
                        Text("全部已读")
                            .font(.system(size: 11.5, weight: .medium))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: true)
                    }
                    .foregroundStyle(Color(red: 0.34, green: 0.92, blue: 0.48))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.green.opacity(0.20), in: Capsule())
                    .overlay(
                        Capsule().strokeBorder(Color.green.opacity(0.45), lineWidth: 0.75)
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var taskListArea: some View {
        let items = coordinator.filteredTasks
        if items.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "checkmark.seal")
                    .font(.system(size: 24))
                    .foregroundStyle(.white.opacity(0.35))
                Text(emptyStateText)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.55))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(items) { task in
                        TaskRowView(
                            task: task,
                            canJump: !coordinator.isPreviewing,
                            justJumped: coordinator.jumpedTaskKey == task.uniqueKey,
                            onJump: {
                                coordinator.jump(to: task)
                                onClose()
                            },
                            onMarkRead: {
                                coordinator.markRead(task)
                            }
                        )
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var footerBar: some View {
        HStack(spacing: 6) {
            Button {
                coordinator.toggleClaudeHook()
            } label: {
                HStack(spacing: 4) {
                    Circle()
                        .fill(coordinator.isClaudeHookInstalled ? Color.green : Color.orange)
                        .frame(width: 6, height: 6)
                    Text(coordinator.isClaudeHookInstalled ? "Claude Hook 已启用" : "开启 Claude 实时Hook")
                        .font(.system(size: 10.5))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: true)
                        .foregroundStyle(.white.opacity(0.84))
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 3.5)
                .background(Color.white.opacity(0.10), in: Capsule())
            }
            .buttonStyle(.plain)
            .help("启用后 Claude Code 请求权限审批会实时亮红灯")

            Button {
                if !coordinator.isAccessibilityTrusted {
                    coordinator.requestAccessibilityPermission()
                }
            } label: {
                HStack(spacing: 4) {
                    Circle()
                        .fill(coordinator.isAccessibilityTrusted ? Color.green : Color.orange)
                        .frame(width: 6, height: 6)
                    Text(coordinator.isAccessibilityTrusted ? "云端已开启" : "开启云端检测")
                        .font(.system(size: 10.5))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: true)
                        .foregroundStyle(.white.opacity(0.84))
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 3.5)
                .background(Color.white.opacity(0.10), in: Capsule())
            }
            .buttonStyle(.plain)
            .help("授予系统辅助功能权限后，可检测 Codex 云端(☁️)对话状态，并支持 Gemini (Antigravity) 与云端对话精确跳转")

            Spacer(minLength: 4)

            if coordinator.hasNotchScreen {
                Button(action: onToggleDockMode) {
                    HStack(spacing: 3) {
                        Image(systemName: coordinator.isNotchActive ? "rectangle.topthird.inset.filled" : "macbook")
                            .font(.system(size: 10.5))
                        Text(coordinator.isNotchActive ? "刘海" : "悬浮")
                            .font(.system(size: 10.5))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: true)
                    }
                    .foregroundStyle(.white.opacity(0.84))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3.5)
                    .background(Color.white.opacity(0.10), in: Capsule())
                }
                .buttonStyle(.plain)
                .help(coordinator.isNotchActive ? "切换为自由拖动悬浮" : "固定到刘海屏右侧")
            }

            if !coordinator.isNotchActive {
                Button(action: onResetPosition) {
                    Image(systemName: "arrow.up.left.square")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.65))
                }
                .buttonStyle(.plain)
                .help("重置悬浮灯到左上角")
            }

            Button {
                coordinator.refreshNow()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.65))
            }
            .buttonStyle(.plain)
            .help("立即刷新")
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
    }

    private func countFor(_ filter: DrawerFilter) -> Int {
        switch filter {
        case .all: return coordinator.tasks.count
        case .red: return coordinator.redCount
        case .green: return coordinator.greenCount
        case .yellow: return coordinator.yellowCount
        }
    }

    private func colorFor(_ filter: DrawerFilter) -> Color? {
        switch filter {
        case .all: return nil
        case .red: return Color(red: 1.0, green: 0.27, blue: 0.23)
        case .green: return Color(red: 0.19, green: 0.82, blue: 0.35)
        case .yellow: return Color(red: 1.0, green: 0.84, blue: 0.04)
        }
    }

    private func hookErrorBanner(_ message: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11))
                .foregroundStyle(Color.orange)
            Text(message)
                .font(.system(size: 10.5))
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .background(Color.orange.opacity(0.16))
    }

    private var emptyStateText: String {
        switch coordinator.selectedFilter {
        case .all: return "当前没有进行中或未读的对话"
        case .red: return "没有等待审批、选择或输入的对话"
        case .green: return "没有已完成未读的对话"
        case .yellow: return "没有正在运行的对话"
        }
    }
}

private struct FilterPill: View {
    let title: String
    let count: Int
    let dotColor: Color?
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let dotColor {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 6, height: 6)
                }
                Text(count > 0 ? "\(title) \(count)" : title)
                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: true)
                    .foregroundStyle(.white.opacity(isSelected ? 0.98 : 0.78))
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5.5)
            .background(
                Capsule()
                    .fill(isSelected ? Color.white.opacity(0.22) : Color.white.opacity(0.08))
            )
            .fixedSize(horizontal: true, vertical: true)
        }
        .buttonStyle(.plain)
    }
}

private struct TaskRowView: View {
    let task: TaskItem
    let canJump: Bool
    let justJumped: Bool
    let onJump: () -> Void
    let onMarkRead: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onJump) {
                HStack(spacing: 9) {
                    Circle()
                        .fill(stateColor)
                        .frame(width: 9, height: 9)
                        .shadow(color: stateColor.opacity(0.6), radius: 3)

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(task.app.shortTag)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(appTint)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(appTint.opacity(0.22), in: RoundedRectangle(cornerRadius: 4, style: .continuous))

                            Text(task.title)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(.white.opacity(0.96))
                                .lineLimit(1)
                        }

                        HStack(spacing: 6) {
                            Text(justJumped ? "已打开对应应用" : task.subtitle)
                                .font(.system(size: 11))
                                .foregroundStyle(justJumped ? Color(red: 0.34, green: 0.92, blue: 0.48) : .white.opacity(0.72))
                                .lineLimit(1)

                            if let project = task.projectName, !project.isEmpty {
                                Text("· \(project)")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.white.opacity(0.56))
                                    .lineLimit(1)
                            }

                            Spacer(minLength: 2)

                            Text(relativeTimeString(from: task.updatedAt))
                                .font(.system(size: 10.5, design: .rounded))
                                .foregroundStyle(.white.opacity(0.62))
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canJump)

            if task.state == .green {
                Button(action: onMarkRead) {
                    Text("已读")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.92))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.green.opacity(0.28), in: Capsule())
                        .overlay(
                            Capsule().strokeBorder(Color.green.opacity(0.55), lineWidth: 0.75)
                        )
                }
                .buttonStyle(.plain)
                .help("标记为已读（仅点击此按钮才会消除绿灯）")
            } else if task.state == .red {
                Button(action: onMarkRead) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(.white.opacity(0.55))
                }
                .buttonStyle(.plain)
                .help("暂时忽略这条待审批提醒")
            } else {
                Image(systemName: "arrow.up.forward.app")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.4))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isHovered ? Color.white.opacity(0.14) : Color.white.opacity(0.075))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color.white.opacity(0.09), lineWidth: 0.6)
        )
        .onHover { hovering in
            isHovered = hovering
        }
    }

    private var stateColor: Color {
        switch task.state {
        case .red: return Color(red: 1.0, green: 0.27, blue: 0.23)
        case .green: return Color(red: 0.19, green: 0.82, blue: 0.35)
        case .yellow: return Color(red: 1.0, green: 0.84, blue: 0.04)
        }
    }

    private var appTint: Color {
        switch task.app {
        case .antigravity: return Color(red: 0.48, green: 0.68, blue: 1.0)
        case .codex: return Color(red: 0.30, green: 0.90, blue: 0.84)
        case .claude: return Color(red: 1.0, green: 0.68, blue: 0.42)
        case .workBuddy: return Color(red: 0.45, green: 0.73, blue: 1.0)
        }
    }

    private func relativeTimeString(from date: Date) -> String {
        let seconds = max(0, Int(Date().timeIntervalSince(date)))
        if seconds < 45 { return "刚刚" }
        if seconds < 3600 { return "\(seconds / 60)分钟前" }
        if seconds < 86_400 { return "\(seconds / 3600)小时前" }
        return "\(seconds / 86_400)天前"
    }
}
