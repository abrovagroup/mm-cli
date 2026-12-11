import UIKit

/// Pozadí celé aplikace jako v Mailu: měkká barevná světla tónu relace, dole lehce ztmavená,
/// přes ně jemné zrno. Při přepnutí relace se prolne do jejího tónu, při tahu průběžně.
@MainActor
final class AtmosphereView: UIView {
    private let current = UIImageView()
    private let incoming = UIImageView()
    private let shade = CAGradientLayer()
    private let grain = CALayer()
    private(set) var tone: Tone = .ruby
    private(set) var isDark = true
    private var previewTone: Tone?
    private var paintedSize: CGSize = .zero

    private static var cache: [String: UIImage] = [:]

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        for view in [current, incoming] {
            view.contentMode = .scaleToFill
            view.layer.magnificationFilter = .trilinear
            addSubview(view)
        }
        incoming.alpha = 0
        layer.addSublayer(shade)
        if let image = UIImage(named: "grain") {
            grain.backgroundColor = UIColor(patternImage: image).cgColor
            grain.opacity = 0.045
            layer.addSublayer(grain)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) se nepoužívá") }

    override func layoutSubviews() {
        super.layoutSubviews()
        current.frame = bounds
        incoming.frame = bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shade.frame = bounds
        grain.frame = bounds
        CATransaction.commit()
        // Nová velikost (otočení): přemalovat jen při skutečné změně poměru stran.
        let size = paintSize
        if size != paintedSize {
            paintedSize = size
            current.image = AtmosphereView.image(tone: tone, dark: isDark, size: size)
            if let previewTone { incoming.image = AtmosphereView.image(tone: previewTone, dark: isDark, size: size) }
        }
    }

    private var paintSize: CGSize {
        CGSize(width: max(96, (bounds.width / 5).rounded()), height: max(96, (bounds.height / 5).rounded()))
    }

    /// Tón a vzhled. S animací se prolne jako v Mailu (1,1 s).
    func set(tone: Tone, dark: Bool, animated: Bool) {
        let changed = tone != self.tone || dark != isDark
        self.tone = tone
        isDark = dark
        shade.colors = [UIColor.clear.cgColor, UIColor.clear.cgColor,
                        (dark ? UIColor(white: 0, alpha: 0.34) : UIColor(white: 1, alpha: 0.18)).cgColor]
        shade.locations = [0, 0.55, 1]
        backgroundColor = UIColor(hex: tone.atmosphere(dark: dark).base)
        guard changed || current.image == nil, bounds.width > 0 else { return }
        let image = AtmosphereView.image(tone: tone, dark: dark, size: paintSize)
        paintedSize = paintSize
        if previewTone != nil {
            // Dokončení tahu: obraz už je v `incoming`, jen ho dotáhnout.
            previewTone = nil
            incoming.image = image
            let finish = {
                self.incoming.alpha = 1
            }
            UIView.animate(withDuration: animated && !Motion.reduced ? 0.45 : 0, delay: 0, options: [.curveEaseOut, .beginFromCurrentState],
                           animations: finish) { _ in
                self.current.image = image
                self.incoming.alpha = 0
            }
            return
        }
        guard animated, current.image != nil else {
            current.image = image
            return
        }
        incoming.image = image
        incoming.alpha = 0
        UIView.animate(withDuration: Motion.reduced ? 0.2 : 1.1, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
            self.incoming.alpha = 1
        } completion: { _ in
            self.current.image = image
            self.incoming.alpha = 0
        }
    }

    /// Průběžné prolnutí během tahu na jinou relaci (0: současná, 1: nová).
    func preview(_ tone: Tone?, progress: CGFloat) {
        guard let tone, tone != self.tone else {
            if previewTone != nil { incoming.alpha = 0 }
            previewTone = nil
            return
        }
        if tone != previewTone {
            previewTone = tone
            incoming.layer.removeAllAnimations()
            incoming.image = AtmosphereView.image(tone: tone, dark: isDark, size: paintSize)
        }
        incoming.alpha = min(max(progress, 0), 1)
    }

    /// Tah skončil bez přepnutí.
    func cancelPreview() {
        guard previewTone != nil else { return }
        previewTone = nil
        UIView.animate(withDuration: 0.3, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
            self.incoming.alpha = 0
        }
    }

    /// Namaluje atmosféru v pětinovém rozlišení, roztažená je měkká a nic nestojí (stejně jako v Mailu).
    static func image(tone: Tone, dark: Bool, size: CGSize) -> UIImage {
        let key = "\(tone.id)-\(dark)-\(Int(size.width))x\(Int(size.height))"
        if let cached = cache[key] { return cached }
        let atmosphere = tone.atmosphere(dark: dark)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            UIColor(hex: atmosphere.base).setFill()
            cg.fill(CGRect(origin: .zero, size: size))
            cg.setBlendMode(dark ? .screen : .normal)
            let longest = max(size.width, size.height)
            let space = CGColorSpaceCreateDeviceRGB()
            for light in atmosphere.lights {
                let color = UIColor(hex: light.color)
                let stops: [(CGFloat, CGFloat)] = [(0, light.strength), (0.3, light.strength * 0.78),
                                                   (0.62, light.strength * 0.3), (1, 0)]
                let colors = stops.map { color.withAlphaComponent($0.1).cgColor } as CFArray
                guard let gradient = CGGradient(colorsSpace: space, colors: colors, locations: stops.map(\.0)) else { continue }
                let center = CGPoint(x: light.x * size.width, y: light.y * size.height)
                cg.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center,
                                      endRadius: light.radius * longest, options: [])
            }
        }
        if cache.count > 24 { cache.removeAll() }
        cache[key] = image
        return image
    }
}

/// Dlaždice relace jako projekt v Mailu: zaoblený čtverec s barevným světlem, uvnitř písmeno
/// nebo značka (Claude, Codex, iTerm2). Tečka v rohu ukazuje stav.
@MainActor
final class SessionTileView: UIView {
    private let gradient = CAGradientLayer()
    private let label = UILabel()
    private let symbol = UIImageView()
    private let badge = UIView()
    private var pulsing = false
    private var badgePulse = false

    init(size: CGFloat = 32) {
        super.init(frame: CGRect(x: 0, y: 0, width: size, height: size))
        translatesAutoresizingMaskIntoConstraints = false
        isUserInteractionEnabled = false
        gradient.type = .radial
        gradient.startPoint = CGPoint(x: 0.22, y: 0.08)
        gradient.endPoint = CGPoint(x: 1.42, y: 1.28)
        gradient.locations = [0, 0.48, 1]
        gradient.cornerCurve = .continuous
        layer.addSublayer(gradient)
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.3
        layer.shadowRadius = 6
        layer.shadowOffset = CGSize(width: 0, height: 4)

        label.translatesAutoresizingMaskIntoConstraints = false
        label.textColor = .white
        label.textAlignment = .center
        label.font = UIFont.systemFont(ofSize: size * 0.46, weight: .semibold)
        label.layer.shadowColor = UIColor.black.cgColor
        label.layer.shadowOpacity = 0.25
        label.layer.shadowRadius = 1
        label.layer.shadowOffset = CGSize(width: 0, height: 1)
        addSubview(label)

        symbol.translatesAutoresizingMaskIntoConstraints = false
        symbol.tintColor = .white
        symbol.contentMode = .center
        symbol.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: size * 0.42, weight: .bold)
        addSubview(symbol)

        badge.translatesAutoresizingMaskIntoConstraints = false
        badge.layer.cornerRadius = 5
        badge.layer.borderWidth = 2
        badge.isHidden = true
        addSubview(badge)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: size),
            heightAnchor.constraint(equalToConstant: size),
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            symbol.centerXAnchor.constraint(equalTo: centerXAnchor),
            symbol.centerYAnchor.constraint(equalTo: centerYAnchor),
            badge.widthAnchor.constraint(equalToConstant: 10),
            badge.heightAnchor.constraint(equalToConstant: 10),
            badge.centerXAnchor.constraint(equalTo: trailingAnchor, constant: -2),
            badge.centerYAnchor.constraint(equalTo: topAnchor, constant: 2),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) se nepoužívá") }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = bounds
        gradient.cornerRadius = bounds.width * 0.3
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: bounds.width * 0.3).cgPath
        CATransaction.commit()
    }

    func configure(_ item: SessionItem, ring: UIColor) {
        let (a, b, c) = item.tone.tile
        gradient.colors = [UIColor(hex: a).cgColor, UIColor(hex: b).cgColor, UIColor(hex: c).cgColor]
        if let name = item.symbol {
            symbol.image = UIImage(systemName: name)
            symbol.isHidden = false
            label.isHidden = true
        } else {
            label.text = item.monogram
            label.isHidden = false
            symbol.isHidden = true
        }
        let (color, pulse) = SessionTileView.badge(for: item)
        badge.isHidden = color == nil
        badge.backgroundColor = color
        badge.layer.borderColor = ring.cgColor
        setPulsing(pulse && !Motion.reduced)
    }

    /// Barva tečky v rohu a jestli pulzuje.
    static func badge(for item: SessionItem) -> (UIColor?, Bool) {
        switch item.indicator {
        case .offline: return (Theme.offline, false)
        case .connecting: return (Theme.pending, true)
        case .claudeWaiting: return (Theme.attention, false)
        case .claudeWorking, .running: return (Theme.online, true)
        case .idle, .claudeIdle: return (item.attention ? Theme.attention : nil, false)
        }
    }

    private func setPulsing(_ on: Bool) {
        guard on != badgePulse else { return }
        badgePulse = on
        badge.layer.removeAnimation(forKey: "pulse")
        guard on else { return }
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = 1
        animation.toValue = 0.25
        animation.duration = 0.85
        animation.autoreverses = true
        animation.repeatCount = .infinity
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        badge.layer.add(animation, forKey: "pulse")
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // Animace se po návratu do okna ztratí.
        if window != nil, badgePulse {
            badgePulse = false
            setPulsing(true)
        }
    }
}

/// Popis relace pro dlaždici, spodní lištu a přehled relací.
struct SessionItem: Equatable {
    var id: String
    var title: String
    var subtitle: String
    var tone: Tone
    var indicator: TabIndicator
    var attention: Bool
    var closable: Bool
    /// SF Symbol místo písmene (Claude, Codex, iTerm2).
    var symbol: String?

    var monogram: String {
        let letter = title.first { $0.isLetter || $0.isNumber } ?? "~"
        return String(letter).uppercased()
    }
}
