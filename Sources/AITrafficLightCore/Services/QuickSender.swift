import AppKit
import Foundation

public struct QuickSendAttachment: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let fileURL: URL
    public let createdAt: Date

    public init(id: UUID = UUID(), fileURL: URL, createdAt: Date = Date()) {
        self.id = id
        self.fileURL = fileURL
        self.createdAt = createdAt
    }

    public var fileName: String {
        fileURL.lastPathComponent
    }
}

public enum QuickSendAttachmentStore {
    public static let supportedImageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "webp", "gif", "heic", "bmp", "tiff", "tif"
    ]

    public static func defaultDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base
            .appendingPathComponent("AITrafficLight", isDirectory: true)
            .appendingPathComponent("screenshots", isDirectory: true)
    }

    public static func makeScreenshotURL(
        in directory: URL = defaultDirectory(),
        now: Date = Date()
    ) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        pruneOldScreenshots(in: directory, now: now)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = formatter.string(from: now)
        let shortId = UUID().uuidString.prefix(6).lowercased()
        return directory.appendingPathComponent("shot-\(stamp)-\(shortId).png", isDirectory: false)
    }

    public static func savePNGData(
        _ data: Data,
        in directory: URL = defaultDirectory(),
        now: Date = Date()
    ) throws -> QuickSendAttachment {
        let url = try makeScreenshotURL(in: directory, now: now)
        try data.write(to: url, options: .atomic)
        return QuickSendAttachment(fileURL: url, createdAt: now)
    }

    public static func saveImage(
        _ image: NSImage,
        in directory: URL = defaultDirectory(),
        now: Date = Date()
    ) throws -> QuickSendAttachment? {
        guard let pngData = pngData(from: image) else { return nil }
        return try savePNGData(pngData, in: directory, now: now)
    }

    public static func importImageFile(
        at sourceURL: URL,
        in directory: URL = defaultDirectory(),
        now: Date = Date()
    ) throws -> QuickSendAttachment? {
        guard isSupportedImageFile(sourceURL),
              FileManager.default.fileExists(atPath: sourceURL.path) else {
            return nil
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        pruneOldScreenshots(in: directory, now: now)

        let ext = sourceURL.pathExtension.lowercased()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = formatter.string(from: now)
        let shortId = UUID().uuidString.prefix(6).lowercased()
        let destURL = directory.appendingPathComponent("img-\(stamp)-\(shortId).\(ext)", isDirectory: false)
        try FileManager.default.copyItem(at: sourceURL, to: destURL)
        return QuickSendAttachment(fileURL: destURL, createdAt: now)
    }

    /// Reads screenshot/image attachments from a macOS pasteboard without hijacking normal text pastes.
    public static func extractImagesFromPasteboard(
        _ pasteboard: NSPasteboard = .general,
        in directory: URL = defaultDirectory(),
        now: Date = Date()
    ) -> [QuickSendAttachment] {
        // 1. Check copied image file URLs first (Finder puts both fileURL and filename string on pasteboard).
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] {
            let imageURLs = urls.filter { isSupportedImageFile($0) }
            if !imageURLs.isEmpty {
                var imported: [QuickSendAttachment] = []
                for url in imageURLs {
                    if let att = try? importImageFile(at: url, in: directory, now: now) {
                        imported.append(att)
                    }
                }
                if !imported.isEmpty {
                    return imported
                }
            }
        }

        // 2. Check raw PNG / TIFF image data (system screenshot ⌘⌃⇧4, Snipaste, WeChat, browser Copy Image).
        let types = pasteboard.types ?? []
        let hasImageType = types.contains(.png) || types.contains(.tiff)
        guard hasImageType else { return [] }

        if let pngData = pasteboard.data(forType: .png), !pngData.isEmpty,
           let att = try? savePNGData(pngData, in: directory, now: now) {
            return [att]
        }

        if let tiffData = pasteboard.data(forType: .tiff),
           let rep = NSBitmapImageRep(data: tiffData),
           let pngData = rep.representation(using: .png, properties: [:]),
           let att = try? savePNGData(pngData, in: directory, now: now) {
            return [att]
        }

        return []
    }

    public static func isSupportedImageFile(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        return supportedImageExtensions.contains(url.pathExtension.lowercased())
    }

    public static func pngData(from image: NSImage) -> Data? {
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else {
            return nil
        }
        return rep.representation(using: .png, properties: [:])
    }

    public static func pruneOldScreenshots(
        in directory: URL,
        now: Date = Date(),
        maxAge: TimeInterval = 7 * 24 * 3600
    ) {
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }
        for url in items {
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey])
            if let mtime = values?.contentModificationDate, now.timeIntervalSince(mtime) > maxAge {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }
}

public enum QuickSendOutcome: Equatable, Sendable {
    case emptyPrompt
    case openedDeepLink(URL, copiedAttachments: Int)
    case copiedAndActivated(AIApp, copiedAttachments: Int)
}

public enum QuickSender {
    /// Builds the final prompt text, embedding local screenshot paths for local-agent apps
    /// while keeping Claude chat prompts clean (relying on clipboard image paste).
    public static func composePromptText(
        prompt: String,
        attachments: [QuickSendAttachment] = [],
        for app: AIApp
    ) -> String? {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !attachments.isEmpty else { return nil }

        guard !attachments.isEmpty else { return trimmed }

        switch app {
        case .antigravity, .codex:
            let pathLines = attachments.map { $0.fileURL.path }.joined(separator: "\n")
            if trimmed.isEmpty {
                return "请查看以下截图：\n\(pathLines)"
            }
            return "\(trimmed)\n\n[附图]\n\(pathLines)"

        case .claude, .workBuddy:
            return trimmed.isEmpty ? "请查看截图" : trimmed
        }
    }

    /// Builds the official prompt deep-link URL for starting a new conversation with pre-filled text.
    public static func composeURL(
        for app: AIApp,
        prompt: String,
        attachments: [QuickSendAttachment] = [],
        workspacePath: String? = nil
    ) -> URL? {
        guard let finalPrompt = composePromptText(prompt: prompt, attachments: attachments, for: app) else {
            return nil
        }

        let encodedPrompt = urlQueryValue(finalPrompt)
        let trimmedPath = workspacePath?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let encodedPath = trimmedPath.isEmpty ? nil : urlQueryValue(trimmedPath)

        switch app {
        case .antigravity:
            if let encodedPath {
                return URL(string: "antigravity://open?path=\(encodedPath)&prompt=\(encodedPrompt)")
            }
            return URL(string: "antigravity://open?prompt=\(encodedPrompt)")

        case .codex:
            if let encodedPath {
                return URL(string: "codex://threads/new?path=\(encodedPath)&prompt=\(encodedPrompt)")
            }
            return URL(string: "codex://threads/new?prompt=\(encodedPrompt)")

        case .claude:
            return URL(string: "claude://new?prompt=\(encodedPrompt)")

        case .workBuddy:
            return nil
        }
    }

    public static func sendHint(for app: AIApp, hasAttachments: Bool = false) -> String {
        if hasAttachments {
            switch app {
            case .antigravity:
                return "发送时附截图路径并复制到剪贴板（支持直接 ⌘V 贴图）"
            case .codex:
                return "发送时附截图路径并复制到剪贴板（支持直接 ⌘V 贴图）"
            case .claude:
                return "截图将复制到剪贴板，打开 Claude 后按 ⌘V 粘贴"
            case .workBuddy:
                return "截图将复制到剪贴板，打开 WorkBuddy 后按 ⌘V 粘贴"
            }
        }
        switch app {
        case .antigravity:
            return "Enter 预填到 Antigravity · ⌘V 可直接粘贴截图"
        case .codex:
            return "Enter 预填到 Codex · ⌘V 可直接粘贴截图"
        case .claude:
            return "Enter 预填到 Claude · ⌘V 可直接粘贴截图"
        case .workBuddy:
            return "Enter 复制内容并打开 WorkBuddy · ⌘V 粘贴发送"
        }
    }

    /// Dispatches the prompt (and optional screenshots) to the target desktop app.
    /// When screenshots are attached, copies them to the system pasteboard so the user can also press ⌘V
    /// directly inside the target composer if they want a native image chip.
    @MainActor
    @discardableResult
    public static func send(
        prompt: String,
        attachments: [QuickSendAttachment] = [],
        to app: AIApp,
        workspacePath: String? = nil
    ) -> QuickSendOutcome {
        guard let finalPrompt = composePromptText(prompt: prompt, attachments: attachments, for: app) else {
            return .emptyPrompt
        }

        let validAttachments = attachments.filter { FileManager.default.fileExists(atPath: $0.fileURL.path) }
        if !validAttachments.isEmpty {
            writeAttachmentsToPasteboard(validAttachments)
        }

        if let url = composeURL(for: app, prompt: prompt, attachments: validAttachments, workspacePath: workspacePath),
           NSWorkspace.shared.open(url) {
            activateTargetApp(app)
            return .openedDeepLink(url, copiedAttachments: validAttachments.count)
        }

        let pasteboard = NSPasteboard.general
        if validAttachments.isEmpty {
            pasteboard.clearContents()
            pasteboard.setString(finalPrompt, forType: .string)
        }
        activateTargetApp(app)
        return .copiedAndActivated(app, copiedAttachments: validAttachments.count)
    }

    @MainActor
    public static func writeAttachmentsToPasteboard(
        _ attachments: [QuickSendAttachment],
        pasteboard: NSPasteboard = .general
    ) {
        let urls = attachments.map(\.fileURL)
        guard !urls.isEmpty else { return }

        pasteboard.clearContents()
        if urls.count == 1, let firstURL = urls.first {
            let item = NSPasteboardItem()
            item.setString(firstURL.absoluteString, forType: .fileURL)
            if let data = try? Data(contentsOf: firstURL) {
                if firstURL.pathExtension.lowercased() == "png" {
                    item.setData(data, forType: .png)
                } else if let img = NSImage(data: data),
                          let png = QuickSendAttachmentStore.pngData(from: img) {
                    item.setData(png, forType: .png)
                }
                if let img = NSImage(data: data), let tiff = img.tiffRepresentation {
                    item.setData(tiff, forType: .tiff)
                }
            }
            pasteboard.writeObjects([item])
        } else {
            pasteboard.writeObjects(urls as [NSURL])
        }
    }

    @MainActor
    private static func activateTargetApp(_ app: AIApp) {
        switch app {
        case .antigravity:
            let running = AntigravityAccessibilityJumper.runningAntigravityApp()
            activateApp(
                runningApp: running,
                bundlePaths: ["/Applications/Antigravity.app", "/Applications/Antigravity IDE.app"]
            )

        case .codex:
            let running = NSWorkspace.shared.runningApplications.first {
                $0.bundleIdentifier == "com.openai.codex" || $0.bundleIdentifier == "com.openai.chat"
            }
            activateApp(
                runningApp: running,
                bundlePaths: ["/Applications/ChatGPT.app", "/Applications/Codex.app"]
            )

        case .claude:
            let running = NSWorkspace.shared.runningApplications.first {
                $0.bundleIdentifier == "com.anthropic.claudefordesktop"
            }
            activateApp(
                runningApp: running,
                bundlePaths: ["/Applications/Claude.app"]
            )

        case .workBuddy:
            let bundleID = "com.tencent.workbuddy.mac"
            let running = NSWorkspace.shared.runningApplications.first {
                $0.bundleIdentifier == bundleID
            }
            let path = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)?.path ?? "/Applications/WorkBuddy.app"
            activateApp(
                runningApp: running,
                bundlePaths: [path]
            )
        }
    }

    @MainActor
    private static func activateApp(runningApp: NSRunningApplication?, bundlePaths: [String]) {
        if let runningApp, runningApp.activate() {
            return
        }
        for path in bundlePaths where FileManager.default.fileExists(atPath: path) {
            let appURL = URL(fileURLWithPath: path)
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.openApplication(at: appURL, configuration: config) { _, _ in }
            return
        }
    }

    private static func urlQueryValue(_ value: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+#")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}
