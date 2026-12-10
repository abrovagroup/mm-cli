// Vykreslí ikonu aplikace (1024 × 1024) a barvu úvodní obrazovky do Resources/Assets.xcassets.
//   swift ios/scripts/make-icon.swift
import AppKit

let root = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().deletingLastPathComponent()
let assets = root.appendingPathComponent("Resources/Assets.xcassets")
let size = 1024

// Bez průhlednosti (SpringBoard ji u ikon nechce): RGB bez alfa kanálu.
guard let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { fatalError("kontext") }
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)

// Pozadí v barvě terminálu.
NSColor(srgbRed: 0.067, green: 0.071, blue: 0.082, alpha: 1).setFill()
NSRect(x: 0, y: 0, width: size, height: size).fill()

// „MM“ v bezpatkovém písmu a za ním blok kurzoru v barvě kurzoru aplikace.
let font = NSFont.systemFont(ofSize: 360, weight: .heavy)
let text = NSAttributedString(string: "MM", attributes: [
    .font: font,
    .foregroundColor: NSColor(srgbRed: 0.93, green: 0.94, blue: 0.95, alpha: 1),
    .kern: -14,
])
let textSize = text.size()
let cursorWidth: CGFloat = 92
let gap: CGFloat = 34
let totalWidth = textSize.width + gap + cursorWidth
let originX = (CGFloat(size) - totalWidth) / 2
let baseline = (CGFloat(size) - font.capHeight) / 2
text.draw(at: NSPoint(x: originX, y: baseline + font.descender))

NSColor(srgbRed: 0.906, green: 0.765, blue: 0.443, alpha: 1).setFill()
NSRect(x: originX + textSize.width + gap, y: baseline, width: cursorWidth, height: font.capHeight).fill()
NSGraphicsContext.restoreGraphicsState()

let iconDir = assets.appendingPathComponent("AppIcon.appiconset")
try! FileManager.default.createDirectory(at: iconDir, withIntermediateDirectories: true)
let png = NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
try! png.write(to: iconDir.appendingPathComponent("icon-1024.png"))
try! """
{
  "images" : [
    { "filename" : "icon-1024.png", "idiom" : "universal", "platform" : "ios", "size" : "1024x1024" }
  ],
  "info" : { "author" : "xcode", "version" : 1 }
}
""".write(to: iconDir.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)

let colorDir = assets.appendingPathComponent("LaunchBackground.colorset")
try! FileManager.default.createDirectory(at: colorDir, withIntermediateDirectories: true)
try! """
{
  "colors" : [
    { "color" : { "color-space" : "srgb", "components" : { "alpha" : "1.000", "blue" : "0x15", "green" : "0x12", "red" : "0x11" } }, "idiom" : "universal" }
  ],
  "info" : { "author" : "xcode", "version" : 1 }
}
""".write(to: colorDir.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
try! """
{ "info" : { "author" : "xcode", "version" : 1 } }
""".write(to: assets.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
print("Ikona: \(iconDir.path)/icon-1024.png")
