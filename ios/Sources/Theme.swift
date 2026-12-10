import SwiftTerm
import UIKit

/// Barevný motiv: terminál i ovládání kolem něj.
struct TerminalTheme: Equatable {
    let id: String
    let name: String
    let isDark: Bool
    let background: UIColor
    let foreground: UIColor
    let caret: UIColor
    let selection: UIColor
    /// Barva aplikace: vybraná karta, zapnutý Ctrl, odeslat.
    let accent: UIColor
    /// 16 barev ANSI: černá, červená, zelená, žlutá, modrá, purpurová, azurová, bílá, pak jasné.
    let ansiHex: [UInt32]

    var ansi: [SwiftTerm.Color] { ansiHex.map(Theme.terminalColor) }
    var secondaryText: UIColor { foreground.withAlphaComponent(0.64) }
    var tertiaryText: UIColor { foreground.withAlphaComponent(0.40) }
    var fill: UIColor { foreground.withAlphaComponent(isDark ? 0.09 : 0.07) }
    var strongFill: UIColor { foreground.withAlphaComponent(isDark ? 0.16 : 0.12) }
    var onAccent: UIColor { isDark ? UIColor(hex: 0x17140D) : .white }
    var userInterfaceStyle: UIUserInterfaceStyle { isDark ? .dark : .light }
    var keyboardAppearance: UIKeyboardAppearance { isDark ? .dark : .light }
    var statusBarStyle: UIStatusBarStyle { isDark ? .lightContent : .darkContent }

    static func == (lhs: TerminalTheme, rhs: TerminalTheme) -> Bool { lhs.id == rhs.id }
}

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        let red = CGFloat((hex >> 16) & 0xFF) / 255
        let green = CGFloat((hex >> 8) & 0xFF) / 255
        let blue = CGFloat(hex & 0xFF) / 255
        self.init(red: red, green: green, blue: blue, alpha: alpha)
    }
}

enum Theme {
    static let graphite = TerminalTheme(
        id: "grafit", name: "Grafit", isDark: true,
        background: UIColor(hex: 0x111215), foreground: UIColor(hex: 0xDDE0E5),
        caret: UIColor(hex: 0xE7C371), selection: UIColor(hex: 0x3F5272),
        accent: UIColor(hex: 0xE7C371),
        ansiHex: [
            0x1C1E23, 0xE06C6C, 0x8FC98B, 0xE5C07B, 0x6FA8F5, 0xC792EA, 0x5FC7C7, 0xC8CCD4,
            0x5C6370, 0xFF8A8A, 0xA8E2A3, 0xF2D58A, 0x93BFFF, 0xDAABF5, 0x82DFDF, 0xF5F6F8,
        ])

    static let midnight = TerminalTheme(
        id: "pulnoc", name: "Půlnoc", isDark: true,
        background: UIColor(hex: 0x0D1324), foreground: UIColor(hex: 0xD5DCEB),
        caret: UIColor(hex: 0x7FD6C2), selection: UIColor(hex: 0x2A3A5E),
        accent: UIColor(hex: 0x8AB4FF),
        ansiHex: [
            0x1A2238, 0xF07178, 0xA6DA95, 0xF5C97F, 0x82AAFF, 0xC3A6FF, 0x7FD6C2, 0xC8D3F5,
            0x4B5675, 0xFF8F96, 0xBDEBB0, 0xFFDA9E, 0xA3C2FF, 0xD6C2FF, 0xA0E6D6, 0xEEF2FF,
        ])

    static let paper = TerminalTheme(
        id: "papir", name: "Papír", isDark: false,
        background: UIColor(hex: 0xF7F5F0), foreground: UIColor(hex: 0x26272B),
        caret: UIColor(hex: 0xC2410C), selection: UIColor(hex: 0xCFE0F7),
        accent: UIColor(hex: 0xB45309),
        ansiHex: [
            0x26272B, 0xC2312E, 0x2E7D32, 0x9A6700, 0x1F5FBF, 0x8E3BB0, 0x0E7A86, 0x6B6E75,
            0x5C6068, 0xD7443F, 0x3B9142, 0xB07D0B, 0x2F74D9, 0xA350C7, 0x16919F, 0x1A1B1E,
        ])

    static let all: [TerminalTheme] = [graphite, midnight, paper]

    static var current: TerminalTheme {
        all.first { $0.id == Preferences.shared.themeID } ?? graphite
    }

    static let online = UIColor(hex: 0x5FC98A)
    static let pending = UIColor(hex: 0xE7B95E)
    static let offline = UIColor(hex: 0xE55E5E)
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
            view.layer.borderColor = UIColor.white.withAlphaComponent(0.10).cgColor
        }
        return view
    }
}

/// Hmatová odezva podle nastavení.
@MainActor
enum Haptics {
    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let soft = UIImpactFeedbackGenerator(style: .soft)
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

    static func spring(_ duration: TimeInterval = 0.42, damping: CGFloat = 0.86,
                       _ animations: @escaping () -> Void, completion: ((Bool) -> Void)? = nil) {
        if reduced {
            UIView.animate(withDuration: 0.18, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction],
                           animations: animations, completion: completion)
        } else {
            UIView.animate(withDuration: duration, delay: 0, usingSpringWithDamping: damping, initialSpringVelocity: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction],
                           animations: animations, completion: completion)
        }
    }
}
