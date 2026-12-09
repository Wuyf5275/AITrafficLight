import AITrafficLightCore
import AppKit
import SwiftUI

struct ServiceLogo: View {
    let app: AIApp
    var tint: Color = .white.opacity(0.98)

    // Single-ink cloud and terminal mark from ChatGPT's codex-app-ga-logo webview asset.
    private static let codex = load("CodexLogo")
    // Original full-color icon from https://antigravity.google/press/.
    private static let antigravity = load("AntigravityLogo")
    // Claude Desktop's TrayIconTemplate@3x with transparent margins trimmed.
    private static let claude = load("ClaudeLogo")

    private var image: NSImage? {
        switch app {
        case .codex: return Self.codex
        case .antigravity: return Self.antigravity
        case .claude: return Self.claude
        }
    }

    var body: some View {
        if let image {
            Image(nsImage: image)
                .renderingMode(.template)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .foregroundStyle(tint)
                .accessibilityHidden(true)
        }
    }

    private static func load(_ name: String) -> NSImage? {
        let url = Bundle.main.url(forResource: name, withExtension: "png")
            ?? Bundle.module.url(forResource: name, withExtension: "png")
        return url.flatMap { NSImage(contentsOf: $0) }
    }
}

struct ServiceLogoBadge: View {
    let app: AIApp
    let tint: Color

    var body: some View {
        let tile = RoundedRectangle(cornerRadius: 7, style: .continuous)
        ServiceLogo(app: app, tint: tint)
            .frame(width: 17, height: 17)
            .frame(width: 26, height: 26)
            .background(tint.opacity(0.12), in: tile)
            .overlay { tile.strokeBorder(tint.opacity(0.24), lineWidth: 0.6) }
            .accessibilityHidden(true)
    }
}
