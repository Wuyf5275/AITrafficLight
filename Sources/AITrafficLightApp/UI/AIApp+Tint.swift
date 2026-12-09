import AITrafficLightCore
import SwiftUI

extension AIApp {
    var displayTint: Color {
        switch self {
        case .codex: return Color(red: 0.30, green: 0.90, blue: 0.84)
        case .antigravity: return Color(red: 0.48, green: 0.68, blue: 1.0)
        case .claude: return Color(red: 1.0, green: 0.68, blue: 0.42)
        }
    }
}
