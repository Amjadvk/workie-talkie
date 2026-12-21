import SwiftUI

/// Colour palettes for the panel. Views read every colour from here, so the whole
/// interface re-skins from one place — nothing is hard-coded in a view.
enum Theme: String, CaseIterable, Identifiable {
    case system      = "system"      // follows the Mac's appearance
    case graphite    = "graphite"    // near-black + brand lime
    case midnight    = "midnight"    // deep indigo + ice blue
    case amberRadio  = "amber"       // retro radio black + amber
    case snow        = "snow"        // clean light neutral + lime
    case fieldBeige  = "beige"       // warm beige + lime

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .system:     return "System"
        case .graphite:   return "Graphite"
        case .midnight:   return "Midnight"
        case .amberRadio: return "Amber"
        case .snow:       return "Snow"
        case .fieldBeige: return "Field"
        }
    }

    var blurb: String {
        switch self {
        case .system:     return "Follows your Mac's appearance and accent colour."
        case .graphite:   return "Near-black with the brand lime. The house look."
        case .midnight:   return "Deep indigo with an ice-blue accent — easy at night."
        case .amberRadio: return "Retro two-way radio: black chassis, amber display."
        case .snow:       return "Bright and clean, with lime for anything you can press."
        case .fieldBeige: return "Warm beige shell with lime green controls."
        }
    }

    /// Light palettes need highlights, shadows and accents handled differently.
    var isLight: Bool { self == .snow || self == .fieldBeige }

    /// True for every palette that paints its own colours rather than deferring to
    /// the system material.
    var isCustom: Bool { self != .system }

    // MARK: - Surfaces

    /// Panel background. Nil means "leave the popover's system material alone".
    var background: Color? {
        switch self {
        case .system:     return nil
        case .graphite:   return Color(red: 0.086, green: 0.094, blue: 0.102)
        case .midnight:   return Color(red: 0.063, green: 0.078, blue: 0.129)
        case .amberRadio: return Color(red: 0.078, green: 0.071, blue: 0.059)
        case .snow:       return Color(red: 0.972, green: 0.972, blue: 0.965)
        case .fieldBeige: return Color(red: 0.945, green: 0.917, blue: 0.847)
        }
    }

    /// Resolved background for places that cannot fall back to a material.
    var solidBackground: Color {
        background ?? Color(NSColor.windowBackgroundColor)
    }

    /// Quiet fill for cards and hovered rows — a small step off the background.
    var surface: Color {
        isLight ? Color.black.opacity(0.045) : Color.white.opacity(0.055)
    }

    /// One step brighter again, for the talk area at the foot of the panel.
    var elevated: Color {
        isLight ? Color.black.opacity(0.028) : Color.white.opacity(0.032)
    }

    var separator: Color {
        isLight ? Color.black.opacity(0.10) : Color.white.opacity(0.09)
    }

    /// Hairline that catches the light along the top of a raised surface.
    var hairline: Color {
        isLight ? Color.white.opacity(0.9) : Color.white.opacity(0.07)
    }

    // MARK: - Accent

    /// Accent used for fills — buttons, chips, selected rows.
    var accent: Color {
        switch self {
        case .system:     return .accentColor
        case .graphite:   return Color(red: 0.722, green: 0.902, blue: 0.180)
        case .midnight:   return Color(red: 0.376, green: 0.706, blue: 0.996)
        case .amberRadio: return Color(red: 0.980, green: 0.710, blue: 0.150)
        case .snow:       return Color(red: 0.545, green: 0.745, blue: 0.075)
        case .fieldBeige: return Color(red: 0.600, green: 0.800, blue: 0.100)
        }
    }

    /// Accent used for TEXT and small glyphs. A lime that looks right as a button
    /// fill is far too pale to read as type, so light palettes deepen it here.
    var accentText: Color {
        switch self {
        case .snow:       return Color(red: 0.290, green: 0.440, blue: 0.030)
        case .fieldBeige: return Color(red: 0.270, green: 0.410, blue: 0.020)
        default:          return accent
        }
    }

    /// Readable colour for type sitting on top of an accent fill.
    var onAccent: Color {
        switch self {
        case .system:   return .white
        case .midnight: return Color(red: 0.04, green: 0.08, blue: 0.16)
        default:        return Color(white: 0.09)
        }
    }

    // MARK: - Type

    var primaryText: Color {
        switch self {
        case .system:     return .primary
        case .snow:       return Color(red: 0.10, green: 0.10, blue: 0.10)
        case .fieldBeige: return Color(red: 0.11, green: 0.11, blue: 0.09)
        default:          return Color(white: 0.95)
        }
    }

    var secondaryText: Color {
        switch self {
        case .system:     return .secondary
        case .snow:       return Color(red: 0.40, green: 0.40, blue: 0.39)
        case .fieldBeige: return Color(red: 0.36, green: 0.35, blue: 0.30)
        default:          return Color(white: 0.60)
        }
    }

    /// For the quietest labels — section headings, hints under a control.
    var tertiaryText: Color {
        isLight ? secondaryText.opacity(0.75) : Color(white: 0.44)
    }

    // MARK: - Selection

    var selectionFill: Color { accent.opacity(isLight ? 0.20 : 0.16) }
    var selectionStroke: Color { accent.opacity(isLight ? 0.55 : 0.45) }

    // MARK: - Presence

    func presence(_ state: PeerPresence) -> Color {
        switch (state, isLight) {
        case (.available, false): return Color(red: 0.30, green: 0.85, blue: 0.39)
        case (.available, true):  return Color(red: 0.16, green: 0.62, blue: 0.24)
        case (.busy, false):      return Color(red: 0.99, green: 0.75, blue: 0.20)
        case (.busy, true):       return Color(red: 0.80, green: 0.55, blue: 0.02)
        case (.offline, false):   return Color(white: 0.40)
        case (.offline, true):    return Color(white: 0.62)
        }
    }

    /// Ring drawn around a presence dot so it separates from whatever is behind it.
    var dotRing: Color { solidBackground }

    /// Tinted disc behind a teammate's initial. The hue comes from their name so the
    /// same person always looks the same, while saturation and lightness come from
    /// the palette so the list stays of a piece.
    func avatarFill(for name: String, offline: Bool) -> Color {
        var hash: UInt64 = 5381
        for byte in name.lowercased().utf8 { hash = (hash &* 33) &+ UInt64(byte) }
        let hue = Double(hash % 360) / 360.0
        if offline {
            return Color(hue: hue, saturation: isLight ? 0.05 : 0.12,
                         brightness: isLight ? 0.88 : 0.26)
        }
        return Color(hue: hue, saturation: isLight ? 0.42 : 0.52,
                     brightness: isLight ? 0.84 : 0.58)
    }

    func avatarText(for name: String, offline: Bool) -> Color {
        if offline { return secondaryText }
        return isLight ? Color(white: 0.15) : Color(white: 0.98)
    }

    // MARK: - Talk key

    /// Red while transmitting — every palette agrees on that, the way a radio does.
    var liveRed: Color { Color(red: 0.89, green: 0.24, blue: 0.19) }

    func talkButtonFill(isTalking: Bool) -> LinearGradient {
        if isTalking {
            return LinearGradient(colors: [Color(red: 0.93, green: 0.30, blue: 0.24),
                                           Color(red: 0.66, green: 0.11, blue: 0.09)],
                                  startPoint: .top, endPoint: .bottom)
        }
        switch self {
        case .system:
            return LinearGradient(colors: [Color.accentColor.opacity(0.98), Color.accentColor],
                                  startPoint: .top, endPoint: .bottom)
        case .graphite:
            return LinearGradient(colors: [Color(red: 0.80, green: 0.95, blue: 0.26),
                                           Color(red: 0.58, green: 0.78, blue: 0.09)],
                                  startPoint: .top, endPoint: .bottom)
        case .midnight:
            return LinearGradient(colors: [Color(red: 0.47, green: 0.78, blue: 1.00),
                                           Color(red: 0.20, green: 0.53, blue: 0.90)],
                                  startPoint: .top, endPoint: .bottom)
        case .amberRadio:
            return LinearGradient(colors: [Color(red: 0.99, green: 0.78, blue: 0.26),
                                           Color(red: 0.85, green: 0.55, blue: 0.06)],
                                  startPoint: .top, endPoint: .bottom)
        case .snow:
            return LinearGradient(colors: [Color(red: 0.71, green: 0.88, blue: 0.20),
                                           Color(red: 0.47, green: 0.67, blue: 0.05)],
                                  startPoint: .top, endPoint: .bottom)
        case .fieldBeige:
            return LinearGradient(colors: [Color(red: 0.78, green: 0.93, blue: 0.24),
                                           Color(red: 0.51, green: 0.72, blue: 0.06)],
                                  startPoint: .top, endPoint: .bottom)
        }
    }

    func talkButtonLabel(isTalking: Bool) -> Color {
        isTalking ? .white : onAccent
    }

    /// Colour of the glow cast by the talk key.
    func talkGlow(isTalking: Bool) -> Color {
        (isTalking ? liveRed : accent).opacity(isLight ? 0.30 : 0.38)
    }
}
