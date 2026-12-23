import SwiftUI
import UIKit

/// Locked visual tokens for Porchlight (Personal iOS project).
/// Matches Designer Bot's final Light + Dark palette.
public enum PorchlightColor {
    /// Primary brand glow & CTA fill. Pair with `onAccent` midnight ink, never white text.
    public static let accentAmber = Color.dynamic(light: 0xD98218, dark: 0xFFB84D)

    /// Deep midnight ink for labels on filled amber buttons.
    public static let onAccent = Color.dynamic(light: 0x162033, dark: 0x0E1525)

    /// Root screen canvas (Morning Linen in Light, Midnight Porch in Dark).
    public static let bgCanvas = Color.dynamic(light: 0xF9F7F3, dark: 0x0E1525)

    /// Elevated card and sheet surface.
    public static let bgSurface = Color.dynamic(light: 0xFFFFFF, dark: 0x17223B)

    /// Primary headlines, curfew times, and body copy.
    public static let textPrimary = Color.dynamic(light: 0x162033, dark: 0xF4F1EA)

    /// Subtitles, metadata, and secondary labels.
    public static let textSecondary = Color.dynamic(light: 0x5A657A, dark: 0xA8B3C7)

    /// On-time arrival, home safe, and on-track status.
    public static let statusSafe = Color.dynamic(light: 0x2A8567, dark: 0x4CD4A0)

    /// Pre-curfew nudge, heading-home grace buffer, and low-battery/offline warning.
    public static let statusGrace = Color.dynamic(light: 0xE0A526, dark: 0xF5C451)

    /// Missed curfew and wake-up call escalation only.
    public static let statusAlert = Color.dynamic(light: 0xD64550, dark: 0xFF6B74)

    /// Twilight Glass dusk wash at the top of Parent Mode (`#1E2E52`).
    public static let duskBlue = Color(hex: 0x1E2E52)

    /// Midnight Porch at the bottom of the Twilight Glass canvas (`#0E1525`).
    public static let midnightPorch = Color(hex: 0x0E1525)
}

public extension Color {
    static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light)
        })
    }

    init(hex: UInt32, opacity: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: opacity
        )
    }
}

private extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1.0) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255.0,
            green: CGFloat((hex >> 8) & 0xFF) / 255.0,
            blue: CGFloat(hex & 0xFF) / 255.0,
            alpha: alpha
        )
    }
}
