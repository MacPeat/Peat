import SwiftUI

/// The ruby ribbon uses a light edge for small marks and a deeper red behind
/// white text. Keep the two roles separate on dark surfaces.
enum PeatTheme {
    static let accent = Color(.accent)
    static let action = Color(.rubyFill)
    static let onAction = Color.white
    static let deepRuby = Color(red: 0.53, green: 0.00, blue: 0.09)
    static let ground = Color(red: 0.078, green: 0.047, blue: 0.059)
    static let card = Color(red: 1.0, green: 0.87, blue: 0.85).opacity(0.065)
    static let cardStroke = Color(red: 1.0, green: 0.84, blue: 0.82).opacity(0.12)

    static let success = Color(red: 0.45, green: 0.78, blue: 0.60)
    static let warning = Color(red: 1.0, green: 0.73, blue: 0.36)
    static let error = Color(red: 1.0, green: 0.59, blue: 0.68)

    static func eyebrow(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .semibold))
            .kerning(1.4)
            .foregroundStyle(.secondary)
    }
}

struct PeatBackdrop: View {
    var body: some View {
        ZStack {
            PeatTheme.ground
            RadialGradient(colors: [PeatTheme.action.opacity(0.14), .clear],
                           center: .topLeading, startRadius: 0, endRadius: 720)
            RadialGradient(colors: [PeatTheme.deepRuby.opacity(0.12), .clear],
                           center: .bottomTrailing, startRadius: 0, endRadius: 900)
        }
        .ignoresSafeArea()
    }
}
