import AppKit
import ApplicationServices
import Foundation

public enum AntigravityAccessibilityJumper {
    private static let jumpQueue = DispatchQueue(label: "com.aitrafficlight.agy-jump", qos: .userInitiated)
    private static let generationLock = NSLock()
    private static var jumpGeneration: UInt64 = 0

    public static func isTrusted() -> Bool {
        AXIsProcessTrusted()
    }

    public static func matchesConversationURL(_ rawURL: String, conversationId: String) -> Bool {
        let trimmedTarget = conversationId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTarget.isEmpty else { return false }

        let pathComponents: [String]
        if let url = URL(string: rawURL) {
            pathComponents = url.pathComponents
        } else {
            let beforeQuery = rawURL.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? rawURL
            let beforeFragment = beforeQuery.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? beforeQuery
            pathComponents = beforeFragment.split(separator: "/").map(String.init)
        }

        let cleaned = pathComponents
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != "/" }

        guard cleaned.count >= 2 else { return false }
        for index in 0..<(cleaned.count - 1) {
            if cleaned[index].caseInsensitiveCompare("c") == .orderedSame,
               cleaned[index + 1].caseInsensitiveCompare(trimmedTarget) == .orderedSame {
                return true
            }
        }
        return false
    }

    public static func titleMatches(candidate: String, target: String) -> Bool {
        let normCandidate = normalizeTitle(candidate).lowercased()
        let normTarget = normalizeTitle(target).lowercased()
        guard !normCandidate.isEmpty, !normTarget.isEmpty else { return false }

        if normCandidate == normTarget {
            return true
        }
        if normCandidate.count >= 8 && normTarget.count >= 8 {
            return normTarget.hasPrefix(normCandidate) || normCandidate.hasPrefix(normTarget)
        }
        return false
    }

    /// Matches a row in Antigravity's "Search Conversations" dialog by exact conversation UUID.
    public static func matchesSearchResultById(
        rowText: String,
        childTexts: [String],
        conversationId: String
    ) -> Bool {
        let target = conversationId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard target.count >= 8 else { return false }
        if rowText.lowercased().contains(target) {
            return true
        }
        return childTexts.contains { $0.lowercased().contains(target) }
    }

    /// Matches a row in Antigravity's "Search Conversations" dialog by title slot only
    /// (first non-empty child text), avoiding false matches against chat body snippets.
    public static func matchesSearchResultByTitle(
        childTexts: [String],
        fallbackText: String,
        title: String
    ) -> Bool {
        let trimmedTarget = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTarget.isEmpty else { return false }

        if let firstChild = childTexts.first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            return titleMatches(candidate: firstChild, target: trimmedTarget)
        }
        let fallback = fallbackText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !fallback.isEmpty else { return false }
        return titleMatches(candidate: fallback, target: trimmedTarget)
    }

    /// Runs the Antigravity Accessibility jump off the main thread so floating UI never freezes.
    /// Newer jump requests automatically supersede older in-flight requests.
    @MainActor
    public static func focusConversationAsync(
        pid: pid_t?,
        alreadyActive: Bool,
        id: String,
        title: String
    ) {
        guard isTrusted() else { return }
        let generation = nextGeneration()
        let initialDelay: TimeInterval = alreadyActive ? 0.03 : 0.18

        DispatchQueue.main.asyncAfter(deadline: .now() + initialDelay) {
            guard isCurrentGeneration(generation) else { return }
            let resolvedPid = pid ?? runningAntigravityApp()?.processIdentifier
            guard let targetPid = resolvedPid else { return }

            jumpQueue.async {
                guard isCurrentGeneration(generation) else { return }
                let jumped = focusConversationSync(
                    pid: targetPid,
                    id: id,
                    title: title,
                    isCancelled: { !isCurrentGeneration(generation) }
                )
                if jumped || !isCurrentGeneration(generation) {
                    return
                }
                Thread.sleep(forTimeInterval: 0.35)
                guard isCurrentGeneration(generation) else { return }
                _ = focusConversationSync(
                    pid: targetPid,
                    id: id,
                    title: title,
                    isCancelled: { !isCurrentGeneration(generation) }
                )
            }
        }
    }

    @MainActor
    public static func focusConversation(id: String, title: String) -> Bool {
        guard isTrusted(), let app = runningAntigravityApp() else {
            return false
        }
        return focusConversationSync(
            pid: app.processIdentifier,
            id: id,
            title: title,
            isCancelled: { false }
        )
    }

    private static func focusConversationSync(
        pid: pid_t,
        id: String,
        title: String,
        isCancelled: () -> Bool
    ) -> Bool {
        guard isTrusted(), !isCancelled() else { return false }

        let windows = resolveCandidateWindows(for: pid)
        guard !windows.isEmpty else { return false }

        let visibleWindows = windows.filter { !isMinimized($0) }
        let minimizedWindows = windows.filter { isMinimized($0) }

        // Phase 1: Fast path — scan ONLY the Sidebar landmark of visible windows (~25ms).
        var fallbackMatch: (window: AXUIElement, link: AXUIElement)?
        let sidebarDeadline = Date().addingTimeInterval(0.6)
        for window in visibleWindows {
            if isCancelled() || Date() >= sidebarDeadline { break }
            guard let sidebar = findSidebarLandmark(in: window, deadline: sidebarDeadline) else {
                continue
            }
            let scanResult = scanSidebarForLink(
                in: sidebar,
                id: id,
                title: title,
                deadline: sidebarDeadline,
                isCancelled: isCancelled
            )
            if let exact = scanResult.exact {
                return activateLink(exact, in: window)
            }
            if fallbackMatch == nil, let fb = scanResult.fallback {
                fallbackMatch = (window, fb)
            }
        }

        guard !isCancelled() else { return false }

        // Phase 2: Universal fallback — use Antigravity's built-in "Search Conversations" dialog
        // with exact conversation UUID lookup. Works even when Projects are collapsed, paginated
        // behind "Show N More", renamed, or when the Sidebar is hidden.
        var targetWindow: AXUIElement? = visibleWindows.first
        if targetWindow == nil, let firstMinimized = minimizedWindows.first {
            _ = AXUIElementSetAttributeValue(firstMinimized, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            _ = AXUIElementPerformAction(firstMinimized, kAXRaiseAction as CFString)
            Thread.sleep(forTimeInterval: 0.15)
            targetWindow = firstMinimized
        }

        if let window = targetWindow {
            if focusViaSearchDialog(
                in: window,
                pid: pid,
                id: id,
                title: title,
                isCancelled: isCancelled
            ) {
                return true
            }
        }

        guard !isCancelled() else { return false }

        // Phase 3: Fallback to sidebar title match if search dialog was unavailable.
        if let fallback = fallbackMatch {
            return activateLink(fallback.link, in: fallback.window)
        }

        return false
    }

    private static func activateLink(_ link: AXUIElement, in window: AXUIElement) -> Bool {
        _ = AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        _ = AXUIElementPerformAction(link, "AXScrollToVisible" as CFString)
        return AXUIElementPerformAction(link, kAXPressAction as CFString) == .success
    }

    private static func findSidebarLandmark(in window: AXUIElement, deadline: Date) -> AXUIElement? {
        var found: AXUIElement?
        var visited = 0

        func walk(_ el: AXUIElement, depth: Int) {
            if found != nil || depth > 22 || visited > 1200 || Date() >= deadline { return }
            visited += 1

            let subrole = attrString(el, kAXSubroleAttribute)
            if subrole == "AXLandmarkNavigation" {
                let desc = attrString(el, kAXDescriptionAttribute).lowercased()
                if desc == "sidebar" || desc.contains("sidebar") || desc.contains("侧边栏") {
                    found = el
                    return
                }
                // Don't recurse deep into other landmarks (e.g. Conversation turns, Breadcrumb).
                return
            }

            for child in childrenOf(el) {
                if found != nil || Date() >= deadline { break }
                walk(child, depth: depth + 1)
            }
        }

        walk(window, depth: 0)
        return found
    }

    private static func scanSidebarForLink(
        in sidebar: AXUIElement,
        id: String,
        title: String,
        deadline: Date,
        isCancelled: () -> Bool
    ) -> (exact: AXUIElement?, fallback: AXUIElement?) {
        var exactMatch: AXUIElement?
        var fallbackMatch: AXUIElement?
        var visited = 0

        func walk(_ el: AXUIElement, depth: Int) {
            if exactMatch != nil || isCancelled() || depth > 24 || visited > 2500 || Date() >= deadline { return }
            visited += 1

            if attrString(el, kAXRoleAttribute) == "AXLink" {
                let urlStr = attrString(el, kAXURLAttribute)
                if !urlStr.isEmpty && matchesConversationURL(urlStr, conversationId: id) {
                    exactMatch = el
                    return
                }

                if fallbackMatch == nil && !title.isEmpty {
                    var candidateTitle = attrString(el, kAXDescriptionAttribute)
                    if candidateTitle.isEmpty {
                        candidateTitle = attrString(el, kAXTitleAttribute)
                    }
                    if candidateTitle.isEmpty {
                        candidateTitle = firstStaticTextValue(in: el)
                    }
                    if !candidateTitle.isEmpty && titleMatches(candidate: candidateTitle, target: title) {
                        fallbackMatch = el
                    }
                }
                return
            }

            for child in childrenOf(el) {
                if exactMatch != nil || isCancelled() || Date() >= deadline { break }
                walk(child, depth: depth + 1)
            }
        }

        walk(sidebar, depth: 0)
        return (exactMatch, fallbackMatch)
    }

    private static func focusViaSearchDialog(
        in window: AXUIElement,
        pid: pid_t,
        id: String,
        title: String,
        isCancelled: () -> Bool
    ) -> Bool {
        let trimmedId = id.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedId.isEmpty || !trimmedTitle.isEmpty else { return false }

        var openedDialogOurselves = false
        var dialogAndInput = findOpenSearchDialog(in: window)

        if dialogAndInput == nil {
            guard let searchButton = findSearchConversationsButton(in: window) else {
                return false
            }
            _ = AXUIElementPerformAction(window, kAXRaiseAction as CFString)
            guard AXUIElementPerformAction(searchButton, kAXPressAction as CFString) == .success else {
                return false
            }
            openedDialogOurselves = true

            let openDeadline = Date().addingTimeInterval(0.6)
            while Date() < openDeadline && !isCancelled() {
                Thread.sleep(forTimeInterval: 0.03)
                if let pair = findOpenSearchDialog(in: window) {
                    dialogAndInput = pair
                    break
                }
            }
        }

        guard let (dialog, searchInput) = dialogAndInput else {
            return false
        }

        func dismissIfOpened() {
            guard openedDialogOurselves else { return }
            sendEscapeKey(to: pid)
        }

        if isCancelled() {
            dismissIfOpened()
            return false
        }

        // Strategy A: Exact UUID query in Antigravity's Search Conversations dialog.
        if !trimmedId.isEmpty {
            _ = AXUIElementSetAttributeValue(searchInput, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            _ = AXUIElementSetAttributeValue(searchInput, kAXValueAttribute as CFString, trimmedId as CFTypeRef)

            let idDeadline = Date().addingTimeInterval(0.75)
            while Date() < idDeadline && !isCancelled() {
                Thread.sleep(forTimeInterval: 0.04)
                if let row = findMatchingSearchRow(in: dialog, conversationId: trimmedId, title: "", matchById: true) {
                    _ = AXUIElementPerformAction(window, kAXRaiseAction as CFString)
                    _ = AXUIElementPerformAction(row, "AXScrollToVisible" as CFString)
                    if AXUIElementPerformAction(row, kAXPressAction as CFString) == .success {
                        return true
                    }
                }
            }
        }

        if isCancelled() {
            dismissIfOpened()
            return false
        }

        // Strategy B: Fallback title query if UUID query yielded no rows.
        if !trimmedTitle.isEmpty {
            _ = AXUIElementSetAttributeValue(searchInput, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            _ = AXUIElementSetAttributeValue(searchInput, kAXValueAttribute as CFString, trimmedTitle as CFTypeRef)

            let titleDeadline = Date().addingTimeInterval(0.7)
            while Date() < titleDeadline && !isCancelled() {
                Thread.sleep(forTimeInterval: 0.04)
                if let row = findMatchingSearchRow(in: dialog, conversationId: trimmedId, title: trimmedTitle, matchById: false) {
                    _ = AXUIElementPerformAction(window, kAXRaiseAction as CFString)
                    _ = AXUIElementPerformAction(row, "AXScrollToVisible" as CFString)
                    if AXUIElementPerformAction(row, kAXPressAction as CFString) == .success {
                        return true
                    }
                }
            }
        }

        dismissIfOpened()
        return false
    }

    private static func findSearchConversationsButton(in window: AXUIElement) -> AXUIElement? {
        var found: AXUIElement?
        var visited = 0
        let deadline = Date().addingTimeInterval(0.35)

        func walk(_ el: AXUIElement, depth: Int) {
            if found != nil || depth > 20 || visited > 900 || Date() >= deadline { return }
            visited += 1

            let role = attrString(el, kAXRoleAttribute)
            if role == "AXButton" {
                let desc = attrString(el, kAXDescriptionAttribute).lowercased()
                let title = attrString(el, kAXTitleAttribute).lowercased()
                if desc == "search conversations"
                    || title == "search conversations"
                    || (desc.contains("search") && desc.contains("conversation"))
                    || (desc.contains("搜索") && desc.contains("对话")) {
                    found = el
                    return
                }
                return
            }

            // Skip deep web navigation/conversation panes; the toolbar button sits shallow in the window.
            if attrString(el, kAXSubroleAttribute) == "AXLandmarkNavigation" {
                return
            }

            for child in childrenOf(el) {
                if found != nil || Date() >= deadline { break }
                walk(child, depth: depth + 1)
            }
        }

        walk(window, depth: 0)
        return found
    }

    private static func findOpenSearchDialog(in window: AXUIElement) -> (dialog: AXUIElement, input: AXUIElement)? {
        var dialog: AXUIElement?
        var visited = 0
        let deadline = Date().addingTimeInterval(0.25)

        func walkDialog(_ el: AXUIElement, depth: Int) {
            if dialog != nil || depth > 18 || visited > 600 || Date() >= deadline { return }
            visited += 1

            if attrString(el, kAXSubroleAttribute) == "AXApplicationDialog" {
                dialog = el
                return
            }

            // Skip Sidebar landmark when hunting for top-level dialog overlay.
            if attrString(el, kAXSubroleAttribute) == "AXLandmarkNavigation" {
                return
            }

            for child in childrenOf(el) {
                if dialog != nil || Date() >= deadline { break }
                walkDialog(child, depth: depth + 1)
            }
        }

        walkDialog(window, depth: 0)
        guard let foundDialog = dialog else { return nil }

        var inputEl: AXUIElement?
        func walkInput(_ el: AXUIElement, depth: Int) {
            if inputEl != nil || depth > 10 { return }
            let role = attrString(el, kAXRoleAttribute)
            if role == "AXComboBox" || role == "AXTextField" || role == "AXSearchField" {
                let placeholder = attrString(el, kAXPlaceholderValueAttribute).lowercased()
                if placeholder.contains("search") || placeholder.contains("conversation") || placeholder.contains("搜索") {
                    inputEl = el
                    return
                }
            }
            for child in childrenOf(el) {
                if inputEl != nil { break }
                walkInput(child, depth: depth + 1)
            }
        }

        walkInput(foundDialog, depth: 0)
        guard let foundInput = inputEl else { return nil }
        return (foundDialog, foundInput)
    }

    private static func findMatchingSearchRow(
        in dialog: AXUIElement,
        conversationId: String,
        title: String,
        matchById: Bool
    ) -> AXUIElement? {
        var listEl: AXUIElement?
        func walkList(_ el: AXUIElement, depth: Int) {
            if listEl != nil || depth > 8 { return }
            if attrString(el, kAXRoleAttribute) == "AXList" {
                listEl = el
                return
            }
            for child in childrenOf(el) {
                if listEl != nil { break }
                walkList(child, depth: depth + 1)
            }
        }
        walkList(dialog, depth: 0)
        guard let list = listEl else { return nil }

        var matched: AXUIElement?
        var visited = 0

        func walkRows(_ el: AXUIElement, depth: Int) {
            if matched != nil || depth > 8 || visited > 300 { return }
            visited += 1

            let role = attrString(el, kAXRoleAttribute)
            let isCandidateRow = (role == "AXStaticText" || role == "AXLink" || role == "AXButton" || role == "AXRow" || role == "AXGroup")
            if isCandidateRow && actionNames(of: el).contains(kAXPressAction as String) {
                if matchById {
                    let urlStr = attrString(el, kAXURLAttribute)
                    if !urlStr.isEmpty && matchesConversationURL(urlStr, conversationId: conversationId) {
                        matched = el
                        return
                    }
                    let rowVal = [
                        attrString(el, kAXValueAttribute),
                        attrString(el, kAXDescriptionAttribute),
                        attrString(el, kAXTitleAttribute)
                    ].joined(separator: " ")
                    let childTexts = directChildTextValues(of: el)
                    if matchesSearchResultById(rowText: rowVal, childTexts: childTexts, conversationId: conversationId) {
                        matched = el
                        return
                    }
                } else {
                    let childTexts = directChildTextValues(of: el)
                    let fallbackText = attrString(el, kAXDescriptionAttribute).isEmpty
                        ? attrString(el, kAXTitleAttribute)
                        : attrString(el, kAXDescriptionAttribute)
                    if matchesSearchResultByTitle(childTexts: childTexts, fallbackText: fallbackText, title: title) {
                        matched = el
                        return
                    }
                }
            }

            for child in childrenOf(el) {
                if matched != nil { break }
                walkRows(child, depth: depth + 1)
            }
        }

        walkRows(list, depth: 0)
        return matched
    }

    private static func sendEscapeKey(to pid: pid_t) {
        let src = CGEventSource(stateID: .combinedSessionState)
        if let keyDown = CGEvent(keyboardEventSource: src, virtualKey: 53, keyDown: true),
           let keyUp = CGEvent(keyboardEventSource: src, virtualKey: 53, keyDown: false) {
            keyDown.postToPid(pid)
            keyUp.postToPid(pid)
        }
    }

    @MainActor
    public static func runningAntigravityApp() -> NSRunningApplication? {
        let apps = NSWorkspace.shared.runningApplications
        if let exact = apps.first(where: { $0.bundleIdentifier == "com.google.antigravity" }) {
            return exact
        }
        return apps.first(where: { $0.bundleIdentifier?.hasPrefix("com.google.antigravity") == true })
    }

    private static func nextGeneration() -> UInt64 {
        generationLock.lock()
        defer { generationLock.unlock() }
        jumpGeneration &+= 1
        return jumpGeneration
    }

    private static func isCurrentGeneration(_ generation: UInt64) -> Bool {
        generationLock.lock()
        defer { generationLock.unlock() }
        return jumpGeneration == generation
    }

    private static func resolveCandidateWindows(for pid: pid_t) -> [AXUIElement] {
        let axApp = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(axApp, 0.35)
        AXUIElementSetAttributeValue(axApp, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        AXUIElementSetAttributeValue(axApp, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)

        var candidates: [AXUIElement] = []
        func appendUnique(_ el: AXUIElement) {
            if !candidates.contains(where: { CFEqual($0, el) }) {
                candidates.append(el)
            }
        }

        for attr in [kAXMainWindowAttribute, kAXFocusedWindowAttribute] {
            var ref: CFTypeRef?
            if AXUIElementCopyAttributeValue(axApp, attr as CFString, &ref) == .success,
               let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() {
                appendUnique(ref as! AXUIElement)
            }
        }

        var windowsRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &windowsRef) == .success,
           let windows = windowsRef as? [AXUIElement] {
            let standard = windows.filter { attrString($0, kAXSubroleAttribute) == kAXStandardWindowSubrole as String }
            let others = windows.filter { attrString($0, kAXSubroleAttribute) != kAXStandardWindowSubrole as String }
            for w in standard + others {
                appendUnique(w)
            }
        }

        return candidates
    }

    private static func isMinimized(_ window: AXUIElement) -> Bool {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXMinimizedAttribute as CFString, &ref) == .success,
              let num = ref as? NSNumber else {
            return false
        }
        return num.boolValue
    }

    private static func directChildTextValues(of el: AXUIElement) -> [String] {
        childrenOf(el).compactMap { child -> String? in
            let val = attrString(child, kAXValueAttribute)
            if !val.isEmpty { return val }
            let title = attrString(child, kAXTitleAttribute)
            return title.isEmpty ? nil : title
        }
    }

    private static func actionNames(of el: AXUIElement) -> [String] {
        var ref: CFArray?
        guard AXUIElementCopyActionNames(el, &ref) == .success,
              let arr = ref as? [String] else {
            return []
        }
        return arr
    }

    private static func firstStaticTextValue(in el: AXUIElement) -> String {
        for child in childrenOf(el) {
            if attrString(child, kAXRoleAttribute) == kAXStaticTextRole as String {
                let value = attrString(child, kAXValueAttribute)
                if !value.isEmpty {
                    return value
                }
            }
        }
        return ""
    }

    private static func childrenOf(_ el: AXUIElement) -> [AXUIElement] {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &ref) == .success,
              let arr = ref as? [AXUIElement] else {
            return []
        }
        return arr
    }

    private static func attrString(_ el: AXUIElement, _ key: String) -> String {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, key as CFString, &ref) == .success, let ref else {
            return ""
        }
        if let str = ref as? String {
            return str.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let url = ref as? URL {
            return url.absoluteString.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return ""
    }

    private static func normalizeTitle(_ raw: String) -> String {
        raw.replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "…", with: "")
            .replacingOccurrences(of: "...", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
