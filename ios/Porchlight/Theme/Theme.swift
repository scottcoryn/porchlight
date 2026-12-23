import SwiftUI

/// Semantic color tokens for Porchlight.
/// Designer Bot can replace the hex values in `Palette` without touching views.
enum Theme {
    enum Palette {
        // Night canvas
        static let night = Color(hex: 0x12141C)
        static let nightElevated = Color(hex: 0x1B1E2A)
        static let nightCard = Color(hex: 0x242838)
        static let hairline = Color(hex: 0x3A4054)

        // Warm porch light
        static let porch = Color(hex: 0xE8B86D)
        static let porchSoft = Color(hex: 0xF3D7A1)
        static let ember = Color(hex: 0xD9844A)

        // Status
        static let home = Color(hex: 0x7DCEA0)
        static let away = Color(hex: 0x8AA4D6)
        static let warning = Color(hex: 0xE0A15A)
        static let alert = Color(hex: 0xE07A6A)
        static let quiet = Color(hex: 0x9BB0C9)

        // Type
        static let textPrimary = Color(hex: 0xF4F0E8)
        static let textSecondary = Color(hex: 0xB7B3C7)
        static let textMuted = Color(hex: 0x8A8798)
        static let onPorch = Color(hex: 0x1A140C)
    }

    static let background = Palette.night
    static let surface = Palette.nightElevated
    static let card = Palette.nightCard
    static let accent = Palette.porch
    static let accentSoft = Palette.porchSoft
    static let success = Palette.home
    static let info = Palette.away
    static let warning = Palette.warning
    static let danger = Palette.alert
    static let primaryText = Palette.textPrimary
    static let secondaryText = Palette.textSecondary
    static let mutedText = Palette.textMuted
    static let stroke = Palette.hairline

    static let titleFont = Font.system(.largeTitle, design: .serif).weight(.semibold)
    static let headlineFont = Font.system(.title2, design: .serif).weight(.semibold)
    static let bodyFont = Font.system(.body, design: .rounded)
    static let captionFont = Font.system(.caption, design: .rounded)
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: alpha
        )
    }
}

struct PorchBackground: View {
    var body: some View {
        Theme.background.ignoresSafeArea()
    }
}

struct PorchCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(Theme.stroke, lineWidth: 1)
            )
    }
}

struct PorchButtonStyle: ButtonStyle {
    var filled: Bool = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.headline, design: .rounded))
            .foregroundStyle(filled ? Theme.Palette.onPorch : Theme.accent)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(filled ? Theme.accent : Theme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .opacity(configuration.isPressed ? 0.82 : 1)
    }
}
