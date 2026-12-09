import SwiftUI

enum InstrumentSize: String, CaseIterable {
    case compact, standard, large

    static let defaultsKey = "AITrafficLight.DisplaySize"

    var title: String {
        switch self {
        case .compact: return "紧凑"
        case .standard: return "标准"
        case .large: return "大号"
        }
    }

    var scale: CGFloat {
        switch self {
        case .compact: return 0.86
        case .standard: return 1
        case .large: return 1.14
        }
    }

    var preferredWidth: CGFloat {
        switch self {
        case .compact: return 89
        case .standard: return 106
        case .large: return 123
        }
    }

}

extension View {
    /// Both notch wings use the same graphite finish, height and edge clearance.
    func notchInstrumentHousing(scale: CGFloat) -> some View {
        self.frame(maxWidth: .infinity, maxHeight: (28 * scale).rounded())
            .background {
                Capsule().fill(LinearGradient(colors: [Color(white: 0.135), Color(white: 0.065)],
                                               startPoint: .top, endPoint: .bottom))
            }
            .overlay {
                Capsule().strokeBorder(LinearGradient(colors: [.white.opacity(0.28), .white.opacity(0.14)],
                                                        startPoint: .top, endPoint: .bottom), lineWidth: 0.75)
            }
            .padding(.horizontal, 1)
    }

    @MainActor
    func instrumentSizeMenu(_ selection: Binding<InstrumentSize>) -> some View {
        contextMenu {
            Picker("显示尺寸", selection: selection) {
                ForEach(InstrumentSize.allCases, id: \.self) { size in
                    Text(size.title).tag(size)
                }
            }
            .pickerStyle(.inline)
        }
    }
}
