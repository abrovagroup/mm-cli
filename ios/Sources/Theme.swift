import SwiftTerm
import UIKit

enum Theme {
    static let background = UIColor(red: 0.067, green: 0.071, blue: 0.082, alpha: 1)   // #111215
    static let foreground = UIColor(red: 0.851, green: 0.863, blue: 0.882, alpha: 1)   // #D9DCE1
    static let caret = UIColor(red: 0.906, green: 0.765, blue: 0.443, alpha: 1)        // #E7C371
    static let selection = UIColor(red: 0.247, green: 0.322, blue: 0.447, alpha: 1)    // #3F5272
    static let muted = UIColor(white: 1, alpha: 0.55)
    static let online = UIColor(red: 0.373, green: 0.788, blue: 0.541, alpha: 1)
    static let pending = UIColor(red: 0.906, green: 0.725, blue: 0.369, alpha: 1)
    static let offline = UIColor(red: 0.898, green: 0.369, blue: 0.369, alpha: 1)

    /// Písmo terminálu (jen pro plochu terminálu, popisky jsou v systémovém bezpatkovém písmu).
    static func terminalFont(size: CGFloat) -> UIFont {
        UIFont.monospacedSystemFont(ofSize: size, weight: .regular)
    }

    /// 16 barev ANSI: černá, červená, zelená, žlutá, modrá, purpurová, azurová, bílá, pak jasné.
    private static let ansiHex: [UInt32] = [
        0x1C1E23, 0xE06C6C, 0x8FC98B, 0xE5C07B, 0x6FA8F5, 0xC792EA, 0x5FC7C7, 0xC8CCD4,
        0x5C6370, 0xFF8A8A, 0xA8E2A3, 0xF2D58A, 0x93BFFF, 0xDAABF5, 0x82DFDF, 0xF5F6F8,
    ]

    static let ansi: [SwiftTerm.Color] = ansiHex.map(terminalColor)

    private static func terminalColor(_ hex: UInt32) -> SwiftTerm.Color {
        let red = UInt16((hex >> 16) & 0xFF)
        let green = UInt16((hex >> 8) & 0xFF)
        let blue = UInt16(hex & 0xFF)
        return SwiftTerm.Color(red8: red, green8: green, blue8: blue)
    }
}
