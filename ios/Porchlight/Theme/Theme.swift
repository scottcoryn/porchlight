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
    static let duskBlue = PorchlightColor.duskBlue
    static let midnightPorch = PorchlightColor.midnightPorch

    /// Filled amber buttons use midnight ink so `#FFB84D` CTAs stay high-contrast.
    static let onAccent = PorchlightColor.onAccent

    static let titleFont = Font.system(.largeTitle, design: .rounded).weight(.semibold)
    static let headlineFont = Font.system(.title2, design: .rounded).weight(.semibold)
    static let clockFont = Font.system(size: 44, weight: .semibold, design: .rounded)
    static let bodyFont = Font.system(.body, design: .default)
    static let labelFont = Font.system(.subheadline, design: .default)
    static let captionFont = Font.system(.caption, design: .default)
    static let buttonFont = Font.system(.headline, design: .default).weight(.semibold)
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

typealias TwilightBackground = TwilightCanvas

struct TwilightCanvas: View {
    var ambientTint: Color = Color(hex: 0xFFB84D)

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [PorchlightColor.duskBlue, PorchlightColor.midnightPorch],
                startPoint: .top,
                endPoint: .bottom
            )
            RadialGradient(
                colors: [ambientTint.opacity(0.18), Color.clear],
                center: UnitPoint(x: 0.5, y: 0.28),
                startRadius: 16,
                endRadius: 260
            )
            LinearGradient(
                colors: [Color.clear, Color.black.opacity(0.34)],
                startPoint: .center,
                endPoint: .bottom
            )
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

struct PorchCard<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.bgSurface)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(
                        scheme == .dark ? Color.white.opacity(0.12) : Color(hex: 0x162033).opacity(0.06),
                        lineWidth: 1
                    )
            )
            .shadow(
                color: scheme == .dark ? .clear : Color(hex: 0x162033).opacity(0.06),
                radius: 12,
                x: 0,
                y: 4
            )
    }
}

struct TwilightGlassCardModifier: ViewModifier {
    var radius: CGFloat = 20
    var padding: CGFloat = 18

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(.ultraThinMaterial)
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(Color(hex: 0x17223B).opacity(0.55))
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color.white.opacity(0.08), Color.clear],
                                startPoint: .top,
                                endPoint: .center
                            )
                        )
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.24),
                                Color.white.opacity(0.08),
                                Color.white.opacity(0.03)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
            )
            .shadow(color: Color.black.opacity(0.35), radius: 18, x: 0, y: 10)
    }
}

extension View {
    func twilightGlassCard(radius: CGFloat = 20, padding: CGFloat = 18) -> some View {
        modifier(TwilightGlassCardModifier(radius: radius, padding: padding))
    }

    func twilightGlassField() -> some View {
        modifier(TwilightGlassFieldModifier())
    }
}

struct TwilightGlassFieldModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
            )
    }
}

struct GlassSection<Content: View>: View {
    var title: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title, !title.isEmpty {
                Text(title)
                    .font(.system(.headline, design: .rounded, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
            }
            content
        }
        .twilightGlassCard()
    }
}

struct SavedToast: View {
    var body: some View {
        Text("Saved")
            .font(.caption.weight(.semibold))
            .foregroundStyle(Theme.onAccent)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Theme.accentAmber, in: Capsule())
            .shadow(color: Theme.accentAmber.opacity(0.35), radius: 8, y: 2)
    }
}

struct PorchButtonStyle: ButtonStyle {
    var filled: Bool = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.buttonFont)
            .fontWeight(.semibold)
            .foregroundStyle(filled ? Theme.onAccent : Theme.accentAmber)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(filled ? Theme.accentAmber : Theme.bgSurface)
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(filled ? Color.clear : Theme.accentAmber.opacity(0.7), lineWidth: 1.5)
            )
            .opacity(configuration.isPressed ? 0.82 : 1)
    }
}

struct StatusPill: View {
    var text: String
    var color: Color
    var compact: Bool = false

    var body: some View {
        HStack(spacing: compact ? 5 : 6) {
            Circle()
                .fill(color)
                .frame(width: compact ? 5 : 6, height: compact ? 5 : 6)
            Text(text)
                .font(.system(compact ? .caption2 : .footnote, weight: .semibold))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
        .foregroundStyle(color)
        .padding(.horizontal, compact ? 9 : 10)
        .padding(.vertical, compact ? 5 : 6)
        .background(color.opacity(0.16), in: Capsule())
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
    }
}

enum PorchlightRingState: Equatable {
    case waiting
    case safe
    case alert

    var color: Color {
        switch self {
        case .waiting: return Color(hex: 0xFFB84D)
        case .safe: return Color(hex: 0x4CD4A0)
        case .alert: return Color(hex: 0xFF6B74)
        }
    }
}

struct PorchlightCountdownRing: View {
    var progress: Double
    var state: PorchlightRingState
    var eyebrow: String
    var value: String
    var unit: String
    var caption: String
    var subject: String = ""
    var size: CGFloat = 192
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var clampedProgress: Double {
        min(max(progress, 0.04), 0.94)
    }

    private var lineWidth: CGFloat { max(10, size * 0.055) }

    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(Color.white.opacity(0.08), lineWidth: lineWidth)
                .frame(width: size, height: size)
            Circle()
                .inset(by: lineWidth / 2)
                .trim(from: 0, to: clampedProgress)
                .stroke(
                    state.color.opacity(0.55),
                    style: StrokeStyle(lineWidth: lineWidth + 7, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .blur(radius: 8)
                .frame(width: size, height: size)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.6), value: clampedProgress)
            Circle()
                .inset(by: lineWidth / 2)
                .trim(from: 0, to: clampedProgress)
                .stroke(
                    state.color,
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .shadow(color: state.color.opacity(0.55), radius: 10)
                .frame(width: size, height: size)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.6), value: clampedProgress)
            tipDot
            VStack(spacing: 0) {
                if !subject.isEmpty {
                    Text(subject)
                        .font(.system(size: 10, weight: .semibold))
                        .tracking(1.4)
                        .foregroundStyle(Color(hex: 0xF4F1EA))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .padding(.bottom, 1)
                }
                Text(eyebrow)
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(1.1)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(value)
                    .font(.system(size: size * 0.175, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                    .monospacedDigit()
                    .tracking(-0.5)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.top, 1)
                if !unit.isEmpty {
                    Text(unit)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }
                Text(caption)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .padding(.top, 2)
            }
            .padding(.horizontal, lineWidth + 16)
            .padding(.vertical, lineWidth + 10)
        }
        .frame(width: size, height: size)
        .background(
            RadialGradient(
                colors: [state.color.opacity(0.18), Color.clear],
                center: .center,
                startRadius: 12,
                endRadius: (size + 84) / 2
            )
            .frame(width: size + 84, height: size + 84)
            .allowsHitTesting(false)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(subject.isEmpty ? eyebrow : "\(subject). \(eyebrow)")
        .accessibilityValue("\(value) \(unit). \(caption)")
    }

    private var tipDot: some View {
        let radius = (size - lineWidth) / 2
        let angle = -Double.pi / 2 + (2 * Double.pi * clampedProgress)
        return ZStack {
            Circle()
                .fill(state.color)
                .frame(width: 12, height: 12)
                .shadow(color: state.color.opacity(0.95), radius: 8)
            Circle()
                .fill(Color.white)
                .frame(width: 6, height: 6)
        }
        .offset(
            x: CGFloat(cos(angle)) * radius,
            y: CGFloat(sin(angle)) * radius
        )
    }
}

struct TwilightTabBar: View {
    @Binding var selection: Int

    private let items: [(tag: Int, title: String, icon: String)] = [
        (0, "Tonight", "moon.fill"),
        (1, "Mornings", "sun.max.fill"),
        (2, "Curfews", "clock.fill"),
        (3, "Settings", "gearshape.fill")
    ]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items, id: \.tag) { item in
                Button {
                    selection = item.tag
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: item.icon)
                            .font(.system(size: 16, weight: .semibold))
                        Text(item.title)
                            .font(.system(.caption2, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(selection == item.tag ? Color(hex: 0xFFB84D) : Theme.textSecondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background {
                        if selection == item.tag {
                            Capsule()
                                .fill(Color(hex: 0xFFB84D).opacity(0.12))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 4)
                        }
                    }
                    .shadow(color: selection == item.tag ? Color(hex: 0xFFB84D).opacity(0.55) : .clear, radius: 8)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .background {
            ZStack {
                Capsule()
                    .fill(Color(hex: 0x0E1525).opacity(0.55))
                Capsule()
                    .fill(.ultraThinMaterial)
            }
        }
        .overlay(
            Capsule()
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.22), Color.white.opacity(0.05)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1
                )
        )
        .shadow(color: Color.black.opacity(0.45), radius: 20, x: 0, y: 10)
        .padding(.horizontal, 22)
        .padding(.bottom, 10)
    }
}

struct StatusEmblem: View {
    var name: String
    var label: String
    var size: CGFloat = 72

    var body: some View {
        Color.clear
            .frame(width: size, height: size)
            .overlay {
                Image(name)
                    .resizable()
                    .scaledToFit()
            }
            .accessibilityLabel(label)
    }
}

struct TeenAvatar: View {
    var name: String
    var tint: Color = Color(hex: 0xFFB84D)

    var body: some View {
        Text(String(name.prefix(1)).uppercased())
            .font(.system(.subheadline, design: .rounded, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: 36, height: 36)
            .background(tint.opacity(0.16), in: Circle())
            .overlay(Circle().strokeBorder(tint.opacity(0.35), lineWidth: 1))
    }
}

struct WelcomeHero: View {
    var height: CGFloat = 300

    var body: some View {
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .overlay {
                Image("PorchlightHero")
                    .resizable()
                    .scaledToFill()
            }
            .clipped()
            .overlay(alignment: .bottom) {
                LinearGradient(
                    colors: [PorchlightColor.midnightPorch.opacity(0), PorchlightColor.midnightPorch],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 96)
            }
            .accessibilityHidden(true)
    }
}
