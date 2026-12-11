import SwiftTerm
import UIKit

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        let red = CGFloat((hex >> 16) & 0xFF) / 255
        let green = CGFloat((hex >> 8) & 0xFF) / 255
        let blue = CGFloat(hex & 0xFF) / 255
        self.init(red: red, green: green, blue: blue, alpha: alpha)
    }
}

/// Tón relace, stejný jako projekty v aplikaci Mail: barva písma a tlačítek, dlaždice
/// a „atmosféra“, tedy měkká světla na pozadí za skleněnými panely.
struct Tone: Equatable {
    /// Světlo atmosféry: pozice v podílu okna, poloměr v podílu delší strany, barva, síla.
    struct Light {
        let x: CGFloat, y: CGFloat, radius: CGFloat, color: UInt32, strength: CGFloat
        init(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ color: UInt32, _ strength: CGFloat) {
            self.x = x; self.y = y; self.radius = radius; self.color = color; self.strength = strength
        }
    }

    struct Atmosphere {
        let base: UInt32
        let lights: [Light]
    }

    let id: String
    let name: String
    let accentDark: UInt32
    let accentLight: UInt32
    let fillDark: UInt32
    let fillLight: UInt32
    /// Dlaždice: světlo vlevo nahoře, střed, okraj.
    let tile: (UInt32, UInt32, UInt32)
    let dark: Atmosphere
    let light: Atmosphere

    static func == (lhs: Tone, rhs: Tone) -> Bool { lhs.id == rhs.id }

    func accent(dark isDark: Bool) -> UIColor { UIColor(hex: isDark ? accentDark : accentLight) }
    /// Plná barva tlačítka (Napsat, odeslat), čitelná s bílým písmem v obou režimech.
    func fill(dark isDark: Bool) -> UIColor { UIColor(hex: isDark ? fillDark : fillLight) }
    func atmosphere(dark isDark: Bool) -> Atmosphere { isDark ? dark : light }
}

extension Tone {
    static let ruby = Tone(
        id: "ruby", name: "Rubín", accentDark: 0xFF5C67, accentLight: 0xB10F1A, fillDark: 0xC8202C, fillLight: 0xB10F1A,
        tile: (0xFF7A59, 0xB10F1A, 0x3B0716),
        dark: Atmosphere(base: 0x120406, lights: [
            Light(0.18, 0.1, 0.62, 0xB10F1A, 0.95), Light(0.04, 0.5, 0.36, 0xFF7A45, 0.55), Light(0.62, -0.08, 0.5, 0x6E0B2B, 0.85),
            Light(0.92, 0.62, 0.58, 0x3A0A28, 0.9), Light(0.48, 0.98, 0.5, 0xE0402C, 0.42), Light(0.78, 0.22, 0.24, 0xFF9A6B, 0.28),
        ]),
        light: Atmosphere(base: 0xFBEEEA, lights: [
            Light(0.16, 0.08, 0.6, 0xF6A39A, 0.85), Light(0.04, 0.55, 0.38, 0xFFD2B0, 0.8), Light(0.66, -0.1, 0.52, 0xF3B8C6, 0.7),
            Light(0.94, 0.66, 0.56, 0xE9C3D8, 0.75), Light(0.48, 1.0, 0.5, 0xFFB29B, 0.6),
        ]))

    static let emerald = Tone(
        id: "emerald", name: "Smaragd", accentDark: 0x4FD8A0, accentLight: 0x0A7A52, fillDark: 0x12865D, fillLight: 0x0A7A52,
        tile: (0xB6F07A, 0x17A673, 0x063A33),
        dark: Atmosphere(base: 0x03100D, lights: [
            Light(0.2, 0.06, 0.6, 0x0F7A58, 0.95), Light(0.02, 0.6, 0.38, 0x0B4F5C, 0.85), Light(0.7, -0.06, 0.48, 0x1F9E74, 0.7),
            Light(0.94, 0.6, 0.56, 0x06303A, 0.95), Light(0.5, 1.0, 0.5, 0x2BB27C, 0.42), Light(0.82, 0.2, 0.22, 0xC7F27F, 0.22),
        ]),
        light: Atmosphere(base: 0xECF6EF, lights: [
            Light(0.18, 0.06, 0.6, 0xA8E3C7, 0.9), Light(0.02, 0.6, 0.38, 0xB9E1E6, 0.8), Light(0.7, -0.06, 0.48, 0xD6F3B4, 0.75),
            Light(0.94, 0.62, 0.56, 0xBFE0D6, 0.8), Light(0.5, 1.0, 0.5, 0x9FDCBC, 0.6),
        ]))

    static let amber = Tone(
        id: "amber", name: "Jantar", accentDark: 0xFFB547, accentLight: 0xA85200, fillDark: 0xB86100, fillLight: 0xA85200,
        tile: (0xFFD36B, 0xF08A1C, 0x5A2306),
        dark: Atmosphere(base: 0x120A02, lights: [
            Light(0.2, 0.08, 0.6, 0xC96A08, 0.9), Light(0.04, 0.56, 0.36, 0x7A2E06, 0.85), Light(0.68, -0.08, 0.5, 0xF0A12A, 0.55),
            Light(0.94, 0.64, 0.56, 0x3D1A06, 0.95), Light(0.5, 1.0, 0.5, 0xE0761A, 0.4), Light(0.84, 0.24, 0.22, 0xFFD36B, 0.22),
        ]),
        light: Atmosphere(base: 0xFBF3E6, lights: [
            Light(0.18, 0.08, 0.6, 0xFFD59A, 0.9), Light(0.04, 0.58, 0.38, 0xF7C3A0, 0.8), Light(0.7, -0.08, 0.5, 0xFFE7A8, 0.8),
            Light(0.94, 0.64, 0.56, 0xF2D2B8, 0.8), Light(0.5, 1.0, 0.5, 0xFFC27A, 0.6),
        ]))

    static let slate = Tone(
        id: "slate", name: "Břidlice", accentDark: 0x9AB8FF, accentLight: 0x2F55C9, fillDark: 0x3F63D6, fillLight: 0x2F55C9,
        tile: (0xE6ECF7, 0x6B82B3, 0x121A2E),
        dark: Atmosphere(base: 0x06080E, lights: [
            Light(0.2, 0.08, 0.6, 0x2C3D63, 0.95), Light(0.04, 0.58, 0.36, 0x1A2440, 0.9), Light(0.68, -0.08, 0.5, 0x51648F, 0.7),
            Light(0.94, 0.62, 0.56, 0x121827, 0.95), Light(0.5, 1.0, 0.5, 0x3B4D78, 0.5), Light(0.82, 0.22, 0.24, 0xC9D6EE, 0.2),
        ]),
        light: Atmosphere(base: 0xEEF1F7, lights: [
            Light(0.18, 0.08, 0.6, 0xC4D0EA, 0.9), Light(0.04, 0.58, 0.38, 0xD9DFEC, 0.8), Light(0.7, -0.08, 0.5, 0xB9C8E8, 0.75),
            Light(0.94, 0.62, 0.56, 0xD3D9E6, 0.8), Light(0.5, 1.0, 0.5, 0xC7D3EE, 0.6),
        ]))

    static let violet = Tone(
        id: "violet", name: "Fialka", accentDark: 0xC4A1FF, accentLight: 0x6B2FC9, fillDark: 0x7A45D6, fillLight: 0x6B2FC9,
        tile: (0xD7B8FF, 0x7A3FD6, 0x1F0D3D),
        dark: Atmosphere(base: 0x0A0612, lights: [
            Light(0.2, 0.08, 0.6, 0x5A2BB0, 0.95), Light(0.04, 0.56, 0.36, 0xA1348F, 0.5), Light(0.66, -0.08, 0.5, 0x3A1D7A, 0.9),
            Light(0.94, 0.62, 0.58, 0x1C0F45, 0.95), Light(0.5, 1.0, 0.5, 0x7B3FD6, 0.42), Light(0.8, 0.22, 0.24, 0xD9B8FF, 0.24),
        ]),
        light: Atmosphere(base: 0xF3EEFB, lights: [
            Light(0.18, 0.08, 0.6, 0xCDB6F5, 0.9), Light(0.04, 0.58, 0.38, 0xF0C2E3, 0.75), Light(0.7, -0.08, 0.5, 0xC3C0F7, 0.75),
            Light(0.94, 0.64, 0.56, 0xDCCDF2, 0.8), Light(0.5, 1.0, 0.5, 0xC9AEF7, 0.6),
        ]))

    static let ocean = Tone(
        id: "ocean", name: "Oceán", accentDark: 0x5FD0F0, accentLight: 0x0B6B8F, fillDark: 0x1583A8, fillLight: 0x0B6B8F,
        tile: (0x9BE7FF, 0x1487B0, 0x062A3D),
        dark: Atmosphere(base: 0x03090F, lights: [
            Light(0.2, 0.08, 0.6, 0x0B6B8F, 0.95), Light(0.04, 0.58, 0.36, 0x0A3F73, 0.85), Light(0.68, -0.08, 0.5, 0x1593B8, 0.6),
            Light(0.94, 0.62, 0.56, 0x062238, 0.95), Light(0.5, 1.0, 0.5, 0x1B86A6, 0.42), Light(0.82, 0.22, 0.22, 0x9BE7FF, 0.22),
        ]),
        light: Atmosphere(base: 0xEAF5F9, lights: [
            Light(0.18, 0.08, 0.6, 0xA5DCEE, 0.9), Light(0.04, 0.58, 0.38, 0xB8CDF0, 0.8), Light(0.7, -0.08, 0.5, 0xB9ECEE, 0.75),
            Light(0.94, 0.62, 0.56, 0xC2DBE8, 0.8), Light(0.5, 1.0, 0.5, 0x9FD7EA, 0.6),
        ]))

    static let rose = Tone(
        id: "rose", name: "Růže", accentDark: 0xFF86B3, accentLight: 0xB8245F, fillDark: 0xC93A72, fillLight: 0xB8245F,
        tile: (0xFFB3CF, 0xD2377A, 0x3D0A22),
        dark: Atmosphere(base: 0x12040A, lights: [
            Light(0.18, 0.1, 0.62, 0xB8245F, 0.92), Light(0.04, 0.52, 0.36, 0xFF7A8A, 0.45), Light(0.64, -0.08, 0.5, 0x6E0F4A, 0.85),
            Light(0.92, 0.62, 0.58, 0x3A0A34, 0.9), Light(0.48, 0.98, 0.5, 0xE0407E, 0.4), Light(0.78, 0.22, 0.24, 0xFFB3CF, 0.26),
        ]),
        light: Atmosphere(base: 0xFBEEF3, lights: [
            Light(0.16, 0.08, 0.6, 0xF6A7C4, 0.85), Light(0.04, 0.55, 0.38, 0xFFD0C4, 0.8), Light(0.66, -0.1, 0.52, 0xECB8E0, 0.7),
            Light(0.94, 0.66, 0.56, 0xE6C6E6, 0.75), Light(0.48, 1.0, 0.5, 0xFFB0C8, 0.6),
        ]))

    static let graphite = Tone(
        id: "graphite", name: "Grafit", accentDark: 0xE5E5EA, accentLight: 0x3A3A40, fillDark: 0x55555C, fillLight: 0x3A3A40,
        tile: (0xD9D9DE, 0x6E6E76, 0x161618),
        dark: Atmosphere(base: 0x08080A, lights: [
            Light(0.2, 0.08, 0.6, 0x3A3A42, 0.95), Light(0.04, 0.58, 0.36, 0x2A2622, 0.9), Light(0.68, -0.08, 0.5, 0x55555E, 0.6),
            Light(0.94, 0.62, 0.56, 0x16161A, 0.95), Light(0.5, 1.0, 0.5, 0x44444C, 0.45), Light(0.82, 0.22, 0.24, 0xD9D9DE, 0.16),
        ]),
        light: Atmosphere(base: 0xF1F1F3, lights: [
            Light(0.18, 0.08, 0.6, 0xD2D2D8, 0.9), Light(0.04, 0.58, 0.38, 0xE2DCD6, 0.8), Light(0.7, -0.08, 0.5, 0xC9C9D2, 0.75),
            Light(0.94, 0.62, 0.56, 0xDADADE, 0.8), Light(0.5, 1.0, 0.5, 0xCFCFD6, 0.6),
        ]))

    /// Pořadí, ve kterém dostávají barvu nové relace.
    static let all: [Tone] = [ruby, ocean, emerald, amber, violet, rose, slate, graphite]

    static func with(id: String?) -> Tone {
        all.first { $0.id == id } ?? ruby
    }
}

/// Barvy pro jeden tón a světlý nebo tmavý vzhled: terminál, sklo kolem něj a ovládání.
struct TerminalTheme: Equatable {
    let tone: Tone
    let isDark: Bool

    var id: String { "\(isDark ? "dark" : "light")-\(tone.id)" }
    var name: String { tone.name }

    /// Podklad terminálu (neprůhledný): plocha pod sklem, inverzní text, text pod kurzorem.
    var background: UIColor { isDark ? UIColor(hex: 0x141016) : UIColor(hex: 0xFBF9F8) }
    /// Barva skla pod terminálem, přes ni prosvítá atmosféra.
    var paneTint: UIColor { isDark ? UIColor(hex: 0x100C10, alpha: 0.7) : UIColor(white: 1, alpha: 0.8) }
    var foreground: UIColor { isDark ? UIColor(white: 1, alpha: 0.94) : UIColor(hex: 0x1C1C1E) }
    var accent: UIColor { tone.accent(dark: isDark) }
    var accentFill: UIColor { tone.fill(dark: isDark) }
    var caret: UIColor { accent }
    var selection: UIColor { accent.withAlphaComponent(isDark ? 0.34 : 0.24) }
    var ansiHex: [UInt32] { isDark ? Theme.darkANSI : Theme.lightANSI }
    var ansi: [SwiftTerm.Color] { ansiHex.map(Theme.terminalColor) }

    var secondaryText: UIColor { isDark ? UIColor(white: 1, alpha: 0.7) : UIColor(hex: 0x1C1C1E, alpha: 0.68) }
    var tertiaryText: UIColor { isDark ? UIColor(white: 1, alpha: 0.46) : UIColor(hex: 0x1C1C1E, alpha: 0.46) }
    var fill: UIColor { isDark ? UIColor(white: 1, alpha: 0.07) : UIColor(white: 0, alpha: 0.05) }
    var strongFill: UIColor { isDark ? UIColor(white: 1, alpha: 0.13) : UIColor(white: 0, alpha: 0.09) }
    var hairline: UIColor { isDark ? UIColor(white: 1, alpha: 0.09) : UIColor(white: 0, alpha: 0.08) }
    /// Horní okraj skla (odlesk), jako --rim-hi v Mailu.
    var rimHighlight: UIColor { isDark ? UIColor(white: 1, alpha: 0.32) : UIColor(white: 1, alpha: 1) }
    var rimLow: UIColor { isDark ? UIColor(white: 1, alpha: 0.1) : UIColor(white: 1, alpha: 0.5) }
    var onAccent: UIColor { .white }
    var userInterfaceStyle: UIUserInterfaceStyle { isDark ? .dark : .light }
    var keyboardAppearance: UIKeyboardAppearance { isDark ? .dark : .light }
    var statusBarStyle: UIStatusBarStyle { isDark ? .lightContent : .darkContent }

    static func == (lhs: TerminalTheme, rhs: TerminalTheme) -> Bool { lhs.id == rhs.id }
}

enum Theme {
    /// Tón vybrané relace (nastavuje hlavní obrazovka při přepnutí).
    @MainActor static var activeTone: Tone = .ruby
    /// Vzhled systému, když je v nastavení „Podle systému“.
    @MainActor static var systemIsDark = true

    @MainActor static var isDark: Bool {
        switch Preferences.shared.appearance {
        case "light": return false
        case "system": return systemIsDark
        default: return true
        }
    }

    @MainActor static var current: TerminalTheme { TerminalTheme(tone: activeTone, isDark: isDark) }

    @MainActor static func palette(for tone: Tone) -> TerminalTheme { TerminalTheme(tone: tone, isDark: isDark) }

    static let darkANSI: [UInt32] = [
        0x2A2328, 0xFF6B6B, 0x8FD68B, 0xF2C46D, 0x7AB0FF, 0xD29BF5, 0x5FD0D0, 0xD8D4D6,
        0x6E6670, 0xFF8F8F, 0xA8E8A3, 0xFFD88A, 0x9CC4FF, 0xE2B6FA, 0x86E3E3, 0xF8F6F7,
    ]
    static let lightANSI: [UInt32] = [
        0x26272B, 0xC2312E, 0x2E7D32, 0x9A6700, 0x1F5FBF, 0x8E3BB0, 0x0E7A86, 0x6B6E75,
        0x5C6068, 0xD7443F, 0x3B9142, 0xB07D0B, 0x2F74D9, 0xA350C7, 0x16919F, 0x1A1B1E,
    ]

    static let online = UIColor(hex: 0x4FD18B)
    static let pending = UIColor(hex: 0xF2B84B)
    static let offline = UIColor(hex: 0xFF5C5C)
    static let attention = UIColor(hex: 0xFF8A3D)

    /// Písmo terminálu (jen plocha terminálu; ovládání a popisky jsou v systémovém bezpatkovém písmu).
    static func terminalFont(size: CGFloat) -> UIFont {
        UIFont.monospacedSystemFont(ofSize: size, weight: .regular)
    }

    static func terminalColor(_ hex: UInt32) -> SwiftTerm.Color {
        let red = UInt16((hex >> 16) & 0xFF)
        let green = UInt16((hex >> 8) & 0xFF)
        let blue = UInt16(hex & 0xFF)
        return SwiftTerm.Color(red8: red, green8: green, blue8: blue)
    }

    /// Velký titulek ve stylu Mailu: tučný, lehce stažený.
    static func titleFont(size: CGFloat) -> UIFont {
        UIFont.systemFont(ofSize: size, weight: .bold)
    }
}

/// Sklo (iOS 26 a novější), jinak rozmazaný materiál.
@MainActor
enum Glass {
    static func effect(interactive: Bool = false, tint: UIColor? = nil) -> UIVisualEffect {
        if #available(iOS 26.0, *) {
            let glass = UIGlassEffect()
            glass.isInteractive = interactive
            glass.tintColor = tint
            return glass
        }
        return UIBlurEffect(style: .systemThinMaterial)
    }

    static func panel(cornerRadius: CGFloat, interactive: Bool = false, tint: UIColor? = nil) -> UIVisualEffectView {
        let view = UIVisualEffectView(effect: effect(interactive: interactive, tint: tint))
        view.translatesAutoresizingMaskIntoConstraints = false
        view.layer.cornerRadius = cornerRadius
        view.layer.cornerCurve = .continuous
        view.clipsToBounds = true
        if #unavailable(iOS 26.0) {
            view.layer.borderWidth = 0.5
            view.layer.borderColor = UIColor.white.withAlphaComponent(0.12).cgColor
        }
        return view
    }
}

/// Hmatová odezva podle nastavení.
@MainActor
enum Haptics {
    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let soft = UIImpactFeedbackGenerator(style: .soft)
    private static let rigid = UIImpactFeedbackGenerator(style: .rigid)
    private static let selection = UISelectionFeedbackGenerator()
    private static let notice = UINotificationFeedbackGenerator()

    static func key() {
        guard Preferences.shared.haptics else { return }
        light.impactOccurred(intensity: 0.55)
    }

    static func tap() {
        guard Preferences.shared.haptics else { return }
        soft.impactOccurred()
    }

    /// Gesto překročilo hranici, po které se po puštění provede.
    static func threshold() {
        guard Preferences.shared.haptics else { return }
        rigid.impactOccurred(intensity: 0.7)
    }

    static func select() {
        guard Preferences.shared.haptics else { return }
        selection.selectionChanged()
    }

    static func success() {
        guard Preferences.shared.haptics else { return }
        notice.notificationOccurred(.success)
    }

    static func warning() {
        guard Preferences.shared.haptics else { return }
        notice.notificationOccurred(.warning)
    }
}

/// Animace s ohledem na Omezit pohyb.
@MainActor
enum Motion {
    static var reduced: Bool { UIAccessibility.isReduceMotionEnabled }

    static func spring(_ duration: TimeInterval = 0.42, damping: CGFloat = 0.86, velocity: CGFloat = 0,
                       _ animations: @escaping () -> Void, completion: ((Bool) -> Void)? = nil) {
        if reduced {
            UIView.animate(withDuration: 0.18, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction],
                           animations: animations, completion: completion)
        } else {
            UIView.animate(withDuration: duration, delay: 0, usingSpringWithDamping: damping, initialSpringVelocity: velocity,
                           options: [.beginFromCurrentState, .allowUserInteraction],
                           animations: animations, completion: completion)
        }
    }
}
