import SwiftUI

/// App-facing theme aliases. Color values live in `PorchlightColor`.
enum Theme {
    static let accentAmber = PorchlightColor.accentAmber
    static let bgCanvas = PorchlightColor.bgCanvas
    static let bgSurface = PorchlightColor.bgSurface
    static let textPrimary = PorchlightColor.textPrimary
    static let textSecondary = PorchlightColor.textSecondary
    static let statusSafe = PorchlightColor.statusSafe
    static let statusGrace = PorchlightColor.statusGrace
    static let statusAlert = PorchlightColor.statusAlert

    /// Filled amber buttons use `textPrimary` so Light Mode stays readable on `#D98218`.
    static let onAccent = PorchlightColor.textPrimary

    static let titleFont = Font.system(.largeTitle, design: .rounded).weight(.semibold)
    static let headlineFont = Font.system(.title2, design: .rounded).weight(.semibold)
    static let clockFont = Font.system(size: 44, weight: .semibold, design: .rounded)
    static let bodyFont = Font.system(.body, design: .default)
    static let labelFont = Font.system(.subheadline, design: .default)
    static let captionFont = Font.system(.caption, design: .default)
    static let buttonFont = Font.system(.headline, design: .default)
}

struct PorchBackground: View {
    var nightstandGlow: Bool = false
    var morningGlow: Bool = false

    var body: some View {
        ZStack(alignment: .top) {
            Theme.bgCanvas.ignoresSafeArea()
            if nightstandGlow {
                RadialGradient(
                    colors: [Theme.accentAmber.opacity(0.28), Theme.bgCanvas.opacity(0)],
                    center: .top,
                    startRadius: 20,
                    endRadius: 280
                )
                .ignoresSafeArea()
                .allowsHitTesting(false)
            }
            if morningGlow {
                RadialGradient(
                    colors: [Theme.statusSafe.opacity(0.18), Theme.accentAmber.opacity(0.10), Theme.bgCanvas.opacity(0)],
                    center: .top,
                    startRadius: 16,
                    endRadius: 260
                )
                .ignoresSafeArea()
                .allowsHitTesting(false)
            }
        }
    }
}

struct PorchCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.bgSurface)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(Theme.textSecondary.opacity(0.18), lineWidth: 1)
            )
    }
}

struct PorchButtonStyle: ButtonStyle {
    var filled: Bool = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.buttonFont)
            .foregroundStyle(filled ? Theme.onAccent : Theme.accentAmber)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(filled ? Theme.accentAmber : Theme.bgSurface)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .opacity(configuration.isPressed ? 0.82 : 1)
    }
}

struct StatusPill: View {
    var text: String
    var color: Color

    var body: some View {
        Text(text)
            .font(Theme.labelFont.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(color.opacity(0.14))
            .clipShape(Capsule())
    }
}
