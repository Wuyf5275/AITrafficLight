import AITrafficLightCore
import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct QuickSendView: View {
    @ObservedObject var coordinator: MonitorCoordinator
    let onSwitchToTasks: () -> Void
    let onCaptureScreenshot: () -> Void
    let onSend: () -> Void
    let onClose: () -> Void

    @State private var isDropTargeted = false

    private var hasText: Bool {
        !coordinator.quickSendDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var hasAttachments: Bool {
        !coordinator.quickSendAttachments.isEmpty
    }

    private var canSend: Bool {
        hasText || hasAttachments
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider().overlay(Color.white.opacity(0.14))
            inputArea
            if hasAttachments {
                attachmentsStrip
            }
            Divider().overlay(Color.white.opacity(0.14))
            footerBar
        }
        .frame(width: 424)
        .frame(maxHeight: .infinity)
        .background(
            ZStack {
                VisualEffectView(material: .hudWindow, blendingMode: .behindWindow, emphasized: true)
                Color(red: 0.08, green: 0.09, blue: 0.11).opacity(0.86)
            }
        )
        .preferredColorScheme(.dark)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    isDropTargeted ? tintFor(coordinator.quickSendTarget).opacity(0.85) : Color.white.opacity(0.20),
                    lineWidth: isDropTargeted ? 1.6 : 1
                )
        )
        .onDrop(of: [.fileURL, .png, .tiff, .image], isTargeted: $isDropTargeted) { providers in
            handleDroppedProviders(providers)
        }
    }

    private var headerBar: some View {
        HStack(spacing: 6) {
            ForEach(Array(AIApp.allCases.enumerated()), id: \.element) { index, app in
                TargetAppPill(
                    app: app,
                    shortcutHint: "⌘\(index + 1)",
                    isSelected: coordinator.quickSendTarget == app,
                    tint: tintFor(app)
                ) {
                    coordinator.setQuickSendTarget(app)
                }
            }

            Spacer(minLength: 4)

            Button(action: onSwitchToTasks) {
                HStack(spacing: 4) {
                    Image(systemName: "list.bullet")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text(coordinator.tasks.isEmpty ? "任务" : "任务 \(coordinator.tasks.count)")
                        .font(.system(size: 11, weight: .medium))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: true)
                }
                .foregroundStyle(.white.opacity(0.82))
                .padding(.horizontal, 8)
                .padding(.vertical, 4.5)
                .background(Color.white.opacity(0.10), in: Capsule())
            }
            .buttonStyle(.plain)
            .help("切换到任务列表")

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.62))
                    .frame(width: 22, height: 22)
                    .background(Color.white.opacity(0.08), in: Circle())
            }
            .buttonStyle(.plain)
            .help("关闭（Esc）")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private var inputArea: some View {
        ZStack(alignment: .topLeading) {
            if coordinator.quickSendDraft.isEmpty {
                Text(isDropTargeted
                     ? "松开即可附加图片…"
                     : "输入任务，或 ⌘V 粘贴 / 拖入截图给 \(coordinator.quickSendTarget.displayName)…")
                    .font(.system(size: 13))
                    .foregroundStyle(isDropTargeted ? tintFor(coordinator.quickSendTarget) : .white.opacity(0.38))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .allowsHitTesting(false)
            }

            QuickSendTextView(
                text: $coordinator.quickSendDraft,
                focusNonce: coordinator.quickSendFocusNonce,
                onSubmit: onSend,
                onCancel: onClose,
                onCaptureScreenshot: onCaptureScreenshot,
                onPasteImages: { attachments in
                    coordinator.addQuickSendAttachments(attachments)
                },
                onSelectTargetIndex: { index in
                    let apps = AIApp.allCases
                    guard apps.indices.contains(index) else { return }
                    coordinator.setQuickSendTarget(apps[index])
                }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
        }
        .frame(height: 84)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isDropTargeted ? tintFor(coordinator.quickSendTarget).opacity(0.10) : Color.white.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    tintFor(coordinator.quickSendTarget).opacity(isDropTargeted ? 0.85 : 0.42),
                    lineWidth: isDropTargeted ? 1.3 : 0.9
                )
        )
        .padding(.horizontal, 11)
        .padding(.top, 9)
        .padding(.bottom, hasAttachments ? 6 : 9)
    }

    private var attachmentsStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(coordinator.quickSendAttachments) { attachment in
                    AttachmentThumbnailView(attachment: attachment) {
                        coordinator.removeQuickSendAttachment(attachment)
                    } onPreview: {
                        NSWorkspace.shared.open(attachment.fileURL)
                    }
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 4)
        }
        .frame(height: 62)
        .padding(.bottom, 5)
    }

    private var footerBar: some View {
        HStack(spacing: 7) {
            Button(action: onCaptureScreenshot) {
                HStack(spacing: 4) {
                    Image(systemName: "camera.viewfinder")
                        .font(.system(size: 11.5, weight: .semibold))
                    Text("截图")
                        .font(.system(size: 11, weight: .medium))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: true)
                }
                .foregroundStyle(.white.opacity(0.88))
                .padding(.horizontal, 8)
                .padding(.vertical, 4.5)
                .background(Color.white.opacity(0.11), in: Capsule())
                .overlay(
                    Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.75)
                )
            }
            .buttonStyle(.plain)
            .help("框选截屏并附到当前输入（⌘⇧S）")

            if let feedback = coordinator.quickSendFeedback, !feedback.isEmpty {
                Text(feedback)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.orange)
                    .lineLimit(1)
            } else {
                Text(QuickSender.sendHint(for: coordinator.quickSendTarget, hasAttachments: hasAttachments))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.56))
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if canSend {
                Button {
                    coordinator.clearQuickSendComposer()
                } label: {
                    Text("清空")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.65))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.plain)
            }

            Button(action: onSend) {
                HStack(spacing: 4) {
                    Image(systemName: "paperplane.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text(hasAttachments ? "发送(\(coordinator.quickSendAttachments.count)图)" : "发送")
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: true)
                }
                .foregroundStyle(canSend ? Color.black.opacity(0.90) : Color.white.opacity(0.45))
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .background(
                    Capsule()
                        .fill(canSend ? tintFor(coordinator.quickSendTarget) : Color.white.opacity(0.10))
                )
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
            .help("发送（Enter / ⌘Enter）")
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
    }

    private func handleDroppedProviders(_ providers: [NSItemProvider]) -> Bool {
        var accepted = false
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                accepted = true
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    let url: URL?
                    if let data = item as? Data {
                        url = URL(dataRepresentation: data, relativeTo: nil)
                    } else if let direct = item as? URL {
                        url = direct
                    } else {
                        url = nil
                    }
                    guard let fileURL = url,
                          let att = try? QuickSendAttachmentStore.importImageFile(at: fileURL) else {
                        return
                    }
                    Task { @MainActor in
                        coordinator.addQuickSendAttachments([att])
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.png.identifier) {
                accepted = true
                provider.loadDataRepresentation(forTypeIdentifier: UTType.png.identifier) { data, _ in
                    guard let data, !data.isEmpty,
                          let att = try? QuickSendAttachmentStore.savePNGData(data) else {
                        return
                    }
                    Task { @MainActor in
                        coordinator.addQuickSendAttachments([att])
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                accepted = true
                provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                    guard let data, let image = NSImage(data: data),
                          let att = try? QuickSendAttachmentStore.saveImage(image) else {
                        return
                    }
                    Task { @MainActor in
                        coordinator.addQuickSendAttachments([att])
                    }
                }
            }
        }
        return accepted
    }

    private func tintFor(_ app: AIApp) -> Color {
        switch app {
        case .antigravity: return Color(red: 0.48, green: 0.68, blue: 1.0)
        case .codex: return Color(red: 0.30, green: 0.90, blue: 0.84)
        case .claude: return Color(red: 1.0, green: 0.68, blue: 0.42)
        case .workBuddy: return Color(red: 0.45, green: 0.73, blue: 1.0)
        }
    }
}

private struct AttachmentThumbnailView: View {
    let attachment: QuickSendAttachment
    let onRemove: () -> Void
    let onPreview: () -> Void

    @State private var isHovered = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Button(action: onPreview) {
                Group {
                    if let nsImage = NSImage(contentsOf: attachment.fileURL) {
                        Image(nsImage: nsImage)
                            .resizable()
                            .scaledToFill()
                    } else {
                        Image(systemName: "photo")
                            .font(.system(size: 16))
                            .foregroundStyle(.white.opacity(0.6))
                    }
                }
                .frame(width: 72, height: 52)
                .background(Color.white.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.white.opacity(isHovered ? 0.48 : 0.20), lineWidth: 0.9)
                )
            }
            .buttonStyle(.plain)
            .help("点击预览：\(attachment.fileName)")

            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(.white, Color.black.opacity(0.75))
            }
            .buttonStyle(.plain)
            .offset(x: 4, y: -4)
            .help("移除截图")
        }
        .padding(.top, 4)
        .padding(.trailing, 4)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

private struct TargetAppPill: View {
    let app: AIApp
    let shortcutHint: String
    let isSelected: Bool
    let tint: Color
    let action: () -> Void

    private var compactLabel: String {
        switch app {
        case .antigravity: return "Antigravity"
        case .codex: return "Codex"
        case .claude: return "Claude"
        case .workBuddy: return "WorkBuddy"
        }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Circle()
                    .fill(tint)
                    .frame(width: 6, height: 6)
                Text(compactLabel)
                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: true)
                    .foregroundStyle(.white.opacity(isSelected ? 0.98 : 0.72))
            }
            .padding(.horizontal, 8.5)
            .padding(.vertical, 5)
            .background(
                Capsule()
                    .fill(isSelected ? tint.opacity(0.24) : Color.white.opacity(0.08))
            )
            .overlay(
                Capsule()
                    .strokeBorder(isSelected ? tint.opacity(0.65) : Color.clear, lineWidth: 0.8)
            )
            .fixedSize(horizontal: true, vertical: true)
        }
        .buttonStyle(.plain)
        .help("发送到 \(app.displayName)（\(shortcutHint)）")
    }
}

private struct QuickSendTextView: NSViewRepresentable {
    @Binding var text: String
    let focusNonce: Int
    let onSubmit: () -> Void
    let onCancel: () -> Void
    let onCaptureScreenshot: () -> Void
    let onPasteImages: ([QuickSendAttachment]) -> Void
    let onSelectTargetIndex: (Int) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder

        let textView = ComposerNSTextView()
        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isEditable = true
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.backgroundColor = .clear
        textView.font = NSFont.systemFont(ofSize: 13)
        textView.textColor = NSColor.white.withAlphaComponent(0.96)
        textView.insertionPointColor = NSColor.white
        textView.textContainerInset = NSSize(width: 3, height: 4)
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        textView.string = text
        textView.onSubmit = { context.coordinator.parent.onSubmit() }
        textView.onCancel = { context.coordinator.parent.onCancel() }
        textView.onCaptureScreenshot = { context.coordinator.parent.onCaptureScreenshot() }
        textView.onPasteImages = { atts in context.coordinator.parent.onPasteImages(atts) }
        textView.onSelectTargetIndex = { idx in context.coordinator.parent.onSelectTargetIndex(idx) }

        scrollView.documentView = textView
        context.coordinator.textView = textView
        context.coordinator.lastFocusNonce = focusNonce
        context.coordinator.focus(textView)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? ComposerNSTextView else { return }

        if !textView.hasMarkedText(), textView.string != text {
            textView.string = text
            let end = (text as NSString).length
            textView.setSelectedRange(NSRange(location: end, length: 0))
        }

        if context.coordinator.lastFocusNonce != focusNonce {
            context.coordinator.lastFocusNonce = focusNonce
            context.coordinator.focus(textView)
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: QuickSendTextView
        weak var textView: ComposerNSTextView?
        var lastFocusNonce: Int = -1

        init(_ parent: QuickSendTextView) {
            self.parent = parent
        }

        func focus(_ textView: NSTextView) {
            DispatchQueue.main.async {
                if let window = textView.window {
                    window.makeFirstResponder(textView)
                    let end = (textView.string as NSString).length
                    textView.setSelectedRange(NSRange(location: end, length: 0))
                } else {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                        guard let window = textView.window else { return }
                        window.makeFirstResponder(textView)
                        let end = (textView.string as NSString).length
                        textView.setSelectedRange(NSRange(location: end, length: 0))
                    }
                }
            }
        }

        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? NSTextView else { return }
            if parent.text != tv.string {
                parent.text = tv.string
            }
        }
    }
}

private final class ComposerNSTextView: NSTextView {
    var onSubmit: (() -> Void)?
    var onCancel: (() -> Void)?
    var onCaptureScreenshot: (() -> Void)?
    var onPasteImages: (([QuickSendAttachment]) -> Void)?
    var onSelectTargetIndex: ((Int) -> Void)?

    override func keyDown(with event: NSEvent) {
        // Never intercept keys while IME composition (e.g. Chinese Pinyin) is active.
        if hasMarkedText() {
            super.keyDown(with: event)
            return
        }

        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let isReturn = (event.keyCode == 36 || event.keyCode == 76)
        if isReturn {
            if mods.contains(.shift) {
                super.insertNewline(nil)
            } else {
                onSubmit?()
            }
            return
        }

        if event.keyCode == 53 { // Escape
            onCancel?()
            return
        }

        super.keyDown(with: event)
    }

    override func paste(_ sender: Any?) {
        let images = QuickSendAttachmentStore.extractImagesFromPasteboard(.general)
        if !images.isEmpty {
            onPasteImages?(images)
            return
        }
        super.pasteAsPlainText(sender)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self else {
            return super.performKeyEquivalent(with: event)
        }

        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard mods.contains(.command) else {
            return super.performKeyEquivalent(with: event)
        }

        let isReturn = (event.keyCode == 36 || event.keyCode == 76)
        if isReturn && !hasMarkedText() {
            onSubmit?()
            return true
        }

        if let chars = event.charactersIgnoringModifiers?.lowercased() {
            switch chars {
            case "1":
                onSelectTargetIndex?(0)
                return true
            case "2":
                onSelectTargetIndex?(1)
                return true
            case "3":
                onSelectTargetIndex?(2)
                return true
            case "s" where mods.contains(.shift):
                onCaptureScreenshot?()
                return true
            case "a":
                selectAll(nil)
                return true
            case "c":
                copy(nil)
                return true
            case "v":
                paste(nil)
                return true
            case "x":
                cut(nil)
                return true
            case "z":
                if mods.contains(.shift) {
                    undoManager?.redo()
                } else {
                    undoManager?.undo()
                }
                return true
            default:
                break
            }
        }

        return super.performKeyEquivalent(with: event)
    }
}
