import UIKit

@MainActor
protocol SessionBarDelegate: AnyObject {
    func sessionBarShowKeyboard()
    func sessionBarSetReading(_ reading: Bool)
    func sessionBarCompose()
    func sessionBarActionsMenu() -> [UIMenuElement]
    func sessionBarOpenOverview()
    func sessionBarSessionMenu() -> UIMenu?
    /// Vodorovný tah po liště: přepínání relací (řídí hlavní obrazovka).
    func sessionBarSwitchPan(_ gesture: UIPanGestureRecognizer)
    /// VoiceOver: další (+1) nebo předchozí (−1) relace.
    func sessionBarStep(_ delta: Int)
}

/// Spodní lišta, když je klávesnice schovaná (nahrazuje karty nahoře, kde je rozbitý displej):
/// vlevo klávesnice nebo přepínač Čtení / Terminál, uprostřed vybraná relace (tah do strany
/// přepíná relace, tah nahoru nebo klepnutí otevře přehled), vpravo akce a Napsat.
final class SessionBar: UIView, UIContextMenuInteractionDelegate, UIGestureRecognizerDelegate {
    weak var delegate: SessionBarDelegate?

    private let keyboardButton = GlassCircleButton(symbol: "keyboard", label: "Klávesnice")
    private let modeSwitch = ModeSwitch()
    private let pill = Glass.panel(cornerRadius: 29, interactive: true)
    private let pillContent = UIView()
    private let tile = SessionTileView(size: 34)
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let textStack = UIStackView()
    private let dots = PageDots()
    private let composeButton = UIButton(type: .system)
    private let stack = UIStackView()
    private var item: SessionItem?
    private var verticalPan = false

    /// Obsah bubliny relace, posouvá se s prstem při přepínání.
    var pillContentView: UIView { pillContent }

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        build()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) se nepoužívá") }

    private func build() {
        keyboardButton.onTap = { [weak self] in self?.delegate?.sessionBarShowKeyboard() }
        modeSwitch.onChange = { [weak self] reading in self?.delegate?.sessionBarSetReading(reading) }
        modeSwitch.onReselectTerminal = { [weak self] in self?.delegate?.sessionBarShowKeyboard() }

        composeButton.translatesAutoresizingMaskIntoConstraints = false
        composeButton.setImage(UIImage(systemName: "square.and.pencil",
                                       withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold)), for: .normal)
        composeButton.accessibilityLabel = "Napsat zprávu"
        composeButton.accessibilityHint = "Podržením akce a Claude"
        composeButton.layer.cornerRadius = 26
        composeButton.layer.cornerCurve = .continuous
        composeButton.layer.shadowOpacity = 0.35
        composeButton.layer.shadowRadius = 12
        composeButton.layer.shadowOffset = CGSize(width: 0, height: 6)
        composeButton.addAction(UIAction { [weak self] _ in
            Haptics.tap()
            self?.delegate?.sessionBarCompose()
        }, for: .touchUpInside)
        composeButton.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] completion in
            MainActor.assumeIsolated { completion(self?.delegate?.sessionBarActionsMenu() ?? []) }
        }])
        composeButton.showsMenuAsPrimaryAction = false

        // Bublina relace.
        pillContent.translatesAutoresizingMaskIntoConstraints = false
        pill.contentView.addSubview(pillContent)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = UIFont.systemFont(ofSize: 15, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.font = UIFont.systemFont(ofSize: 12, weight: .regular)
        subtitleLabel.lineBreakMode = .byTruncatingHead
        dots.translatesAutoresizingMaskIntoConstraints = false
        textStack.translatesAutoresizingMaskIntoConstraints = false
        textStack.axis = .vertical
        textStack.spacing = 1
        textStack.addArrangedSubview(titleLabel)
        textStack.addArrangedSubview(subtitleLabel)
        for view in [tile, textStack, dots] as [UIView] { pillContent.addSubview(view) }
        pill.isAccessibilityElement = true
        pill.accessibilityTraits = .button
        pill.accessibilityHint = "Přehled relací. Tahem do strany další relace, podržením nabídka relace."
        pill.accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: "Další relace") { [weak self] _ in
                self?.delegate?.sessionBarStep(1)
                return true
            },
            UIAccessibilityCustomAction(name: "Předchozí relace") { [weak self] _ in
                self?.delegate?.sessionBarStep(-1)
                return true
            },
        ]

        let tap = UITapGestureRecognizer(target: self, action: #selector(pillTapped))
        pill.addGestureRecognizer(tap)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(pillPanned(_:)))
        pan.delegate = self
        pill.addGestureRecognizer(pan)
        pill.addInteraction(UIContextMenuInteraction(delegate: self))

        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 8
        for view in [keyboardButton, modeSwitch, pill, composeButton] as [UIView] { stack.addArrangedSubview(view) }
        addSubview(stack)
        modeSwitch.isHidden = true

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            heightAnchor.constraint(equalToConstant: 58),
            pill.heightAnchor.constraint(equalToConstant: 58),
            composeButton.widthAnchor.constraint(equalToConstant: 52),
            composeButton.heightAnchor.constraint(equalToConstant: 52),

            pillContent.topAnchor.constraint(equalTo: pill.contentView.topAnchor),
            pillContent.bottomAnchor.constraint(equalTo: pill.contentView.bottomAnchor),
            pillContent.leadingAnchor.constraint(equalTo: pill.contentView.leadingAnchor),
            pillContent.trailingAnchor.constraint(equalTo: pill.contentView.trailingAnchor),
            tile.leadingAnchor.constraint(equalTo: pillContent.leadingAnchor, constant: 12),
            tile.centerYAnchor.constraint(equalTo: pillContent.centerYAnchor),
            textStack.leadingAnchor.constraint(equalTo: tile.trailingAnchor, constant: 10),
            textStack.trailingAnchor.constraint(lessThanOrEqualTo: dots.leadingAnchor, constant: -8),
            textStack.centerYAnchor.constraint(equalTo: pillContent.centerYAnchor),
            dots.trailingAnchor.constraint(equalTo: pillContent.trailingAnchor, constant: -16),
            dots.centerYAnchor.constraint(equalTo: pillContent.centerYAnchor),
        ])
        applyTheme()
    }

    func applyTheme() {
        let theme = Theme.current
        keyboardButton.tint = theme.foreground
        modeSwitch.applyTheme(theme)
        titleLabel.textColor = theme.foreground
        subtitleLabel.textColor = theme.secondaryText
        composeButton.backgroundColor = theme.accentFill
        composeButton.tintColor = .white
        composeButton.layer.shadowColor = theme.accentFill.cgColor
        dots.applyTheme(theme)
        if let item { tile.configure(item, ring: theme.background) }
    }

    /// Obsah: vybraná relace, její pořadí a jestli má režim čtení.
    func configure(_ item: SessionItem, index: Int, count: Int, hasReadingMode: Bool, reading: Bool) {
        self.item = item
        tile.configure(item, ring: Theme.current.background)
        titleLabel.text = item.title
        subtitleLabel.text = item.subtitle
        subtitleLabel.isHidden = item.subtitle.isEmpty
        dots.set(count: count, index: index)
        pill.accessibilityLabel = "Relace \(item.title), \(index + 1) z \(count)"
        pill.accessibilityValue = item.subtitle
        if keyboardButton.isHidden != hasReadingMode || modeSwitch.isHidden == hasReadingMode {
            keyboardButton.isHidden = hasReadingMode
            modeSwitch.isHidden = !hasReadingMode
        }
        modeSwitch.reading = reading
    }

    // MARK: Gesta

    @objc private func pillTapped() {
        Haptics.tap()
        delegate?.sessionBarOpenOverview()
    }

    @objc private func pillPanned(_ gesture: UIPanGestureRecognizer) {
        if gesture.state == .began {
            let velocity = gesture.velocity(in: self)
            verticalPan = abs(velocity.y) > abs(velocity.x)
        }
        guard verticalPan else {
            delegate?.sessionBarSwitchPan(gesture)
            return
        }
        // Tah nahoru: přehled relací. Bublina se lehce zvedá s prstem.
        let lift = min(0, gesture.translation(in: self).y)
        switch gesture.state {
        case .changed:
            pill.transform = CGAffineTransform(translationX: 0, y: lift * 0.3)
        case .ended:
            Motion.spring(0.4, damping: 0.7, { self.pill.transform = .identity })
            if lift < -24 || gesture.velocity(in: self).y < -400 {
                Haptics.tap()
                delegate?.sessionBarOpenOverview()
            }
        case .cancelled, .failed:
            Motion.spring(0.4, damping: 0.7, { self.pill.transform = .identity })
        default:
            break
        }
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer, pan.view === pill else {
            return super.gestureRecognizerShouldBegin(gestureRecognizer)
        }
        let velocity = pan.velocity(in: self)
        return abs(velocity.x) > abs(velocity.y) || velocity.y < 0
    }

    // MARK: Nabídka relace (podržení)

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            self?.delegate?.sessionBarSessionMenu()
        }
    }
}

/// Kulaté skleněné tlačítko.
final class GlassCircleButton: UIView {
    var onTap: (() -> Void)?
    let button = UIButton(type: .system)
    private let panel = Glass.panel(cornerRadius: 26, interactive: true)

    var tint: UIColor = .label { didSet { button.tintColor = tint } }

    init(symbol: String, label: String, size: CGFloat = 52) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        panel.layer.cornerRadius = size / 2
        addSubview(panel)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.setImage(UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold)), for: .normal)
        button.accessibilityLabel = label
        button.addAction(UIAction { [weak self] _ in
            Haptics.tap()
            self?.onTap?()
        }, for: .touchUpInside)
        panel.contentView.addSubview(button)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: size),
            heightAnchor.constraint(equalToConstant: size),
            panel.topAnchor.constraint(equalTo: topAnchor),
            panel.bottomAnchor.constraint(equalTo: bottomAnchor),
            panel.leadingAnchor.constraint(equalTo: leadingAnchor),
            panel.trailingAnchor.constraint(equalTo: trailingAnchor),
            button.topAnchor.constraint(equalTo: panel.contentView.topAnchor),
            button.bottomAnchor.constraint(equalTo: panel.contentView.bottomAnchor),
            button.leadingAnchor.constraint(equalTo: panel.contentView.leadingAnchor),
            button.trailingAnchor.constraint(equalTo: panel.contentView.trailingAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) se nepoužívá") }
}

/// Přepínač Čtení / Terminál u relací s Claudem nebo Codexem (a u iTerm2).
/// Klepnutí na už vybraný Terminál otevře klávesnici.
final class ModeSwitch: UIView {
    var onChange: ((Bool) -> Void)?
    var onReselectTerminal: (() -> Void)?
    var reading = true { didSet { if reading != oldValue { refresh(animated: true) } } }

    private let panel = Glass.panel(cornerRadius: 26, interactive: true)
    private let knob = UIView()
    private let readButton = UIButton(type: .system)
    private let terminalButton = UIButton(type: .system)
    private var theme = Theme.current

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        addSubview(panel)
        knob.isUserInteractionEnabled = false
        knob.layer.cornerRadius = 21
        knob.layer.cornerCurve = .continuous
        panel.contentView.addSubview(knob)
        let symbol = UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        readButton.setImage(UIImage(systemName: "text.bubble", withConfiguration: symbol), for: .normal)
        readButton.accessibilityLabel = "Čtení"
        readButton.accessibilityHint = "Konverzace zalomená podle telefonu"
        terminalButton.setImage(UIImage(systemName: "keyboard", withConfiguration: symbol), for: .normal)
        terminalButton.accessibilityLabel = "Terminál"
        terminalButton.accessibilityHint = "Původní obrazovka a klávesnice"
        for button in [readButton, terminalButton] {
            button.translatesAutoresizingMaskIntoConstraints = false
            panel.contentView.addSubview(button)
        }
        readButton.addAction(UIAction { [weak self] _ in self?.choose(reading: true) }, for: .touchUpInside)
        terminalButton.addAction(UIAction { [weak self] _ in self?.choose(reading: false) }, for: .touchUpInside)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 100),
            heightAnchor.constraint(equalToConstant: 52),
            panel.topAnchor.constraint(equalTo: topAnchor),
            panel.bottomAnchor.constraint(equalTo: bottomAnchor),
            panel.leadingAnchor.constraint(equalTo: leadingAnchor),
            panel.trailingAnchor.constraint(equalTo: trailingAnchor),
            readButton.leadingAnchor.constraint(equalTo: panel.contentView.leadingAnchor, constant: 5),
            readButton.topAnchor.constraint(equalTo: panel.contentView.topAnchor, constant: 5),
            readButton.bottomAnchor.constraint(equalTo: panel.contentView.bottomAnchor, constant: -5),
            readButton.widthAnchor.constraint(equalToConstant: 45),
            terminalButton.trailingAnchor.constraint(equalTo: panel.contentView.trailingAnchor, constant: -5),
            terminalButton.topAnchor.constraint(equalTo: readButton.topAnchor),
            terminalButton.bottomAnchor.constraint(equalTo: readButton.bottomAnchor),
            terminalButton.widthAnchor.constraint(equalToConstant: 45),
        ])
        let swipe = UIPanGestureRecognizer(target: self, action: #selector(swiped(_:)))
        addGestureRecognizer(swipe)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) se nepoužívá") }

    func applyTheme(_ theme: TerminalTheme) {
        self.theme = theme
        refresh(animated: false)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        positionKnob()
    }

    private func positionKnob() {
        panel.contentView.layoutIfNeeded()
        let target = reading ? readButton.frame : terminalButton.frame
        guard target.width > 0 else { return }
        knob.frame = target.insetBy(dx: 0, dy: 0)
        knob.layer.cornerRadius = target.height / 2
    }

    private func refresh(animated: Bool) {
        knob.backgroundColor = theme.accentFill
        readButton.tintColor = reading ? .white : theme.foreground
        terminalButton.tintColor = reading ? theme.foreground : .white
        readButton.accessibilityTraits = reading ? [.button, .selected] : .button
        terminalButton.accessibilityTraits = reading ? .button : [.button, .selected]
        if animated { Motion.spring(0.38, damping: 0.78, { self.positionKnob() }) } else { positionKnob() }
    }

    private func choose(reading value: Bool) {
        if value == reading {
            if !value { onReselectTerminal?() }
            return
        }
        Haptics.select()
        reading = value
        onChange?(value)
    }

    @objc private func swiped(_ gesture: UIPanGestureRecognizer) {
        guard gesture.state == .ended else { return }
        let dx = gesture.translation(in: self).x
        if dx > 12 && reading { choose(reading: false) }
        if dx < -12 && !reading { choose(reading: true) }
    }
}

/// Tečky pořadí relací (jako stránky na ploše iPhonu).
final class PageDots: UIView {
    private let stack = UIStackView()
    private let label = UILabel()
    private var theme = Theme.current
    private var count = 0
    private var index = 0
    private static let maxDots = 7

    override init(frame: CGRect) {
        super.init(frame: frame)
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .horizontal
        stack.spacing = 5
        stack.alignment = .center
        addSubview(stack)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = UIFont.systemFont(ofSize: 12, weight: .semibold).withTabularDigits()
        addSubview(label)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.trailingAnchor.constraint(equalTo: trailingAnchor),
            label.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor),
            heightAnchor.constraint(equalToConstant: 16),
        ])
        isAccessibilityElement = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) se nepoužívá") }

    func applyTheme(_ theme: TerminalTheme) {
        self.theme = theme
        refresh()
    }

    func set(count: Int, index: Int) {
        guard count != self.count || index != self.index else { return }
        let rebuild = count != self.count
        self.count = count
        self.index = index
        if rebuild {
            stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
            if count > 1 && count <= PageDots.maxDots {
                for _ in 0..<count {
                    let dot = UIView()
                    dot.translatesAutoresizingMaskIntoConstraints = false
                    dot.layer.cornerRadius = 2.5
                    dot.widthAnchor.constraint(equalToConstant: 5).isActive = true
                    dot.heightAnchor.constraint(equalToConstant: 5).isActive = true
                    stack.addArrangedSubview(dot)
                }
            }
        }
        refresh()
    }

    private func refresh() {
        label.isHidden = count <= PageDots.maxDots
        label.text = "\(index + 1)/\(count)"
        label.textColor = theme.secondaryText
        for (position, dot) in stack.arrangedSubviews.enumerated() {
            dot.backgroundColor = position == index ? theme.foreground : theme.foreground.withAlphaComponent(0.25)
        }
    }
}

extension UIFont {
    func withTabularDigits() -> UIFont {
        let descriptor = fontDescriptor.addingAttributes([.featureSettings: [[
            UIFontDescriptor.FeatureKey.type: kNumberSpacingType,
            UIFontDescriptor.FeatureKey.selector: kMonospacedNumbersSelector,
        ]]])
        return UIFont(descriptor: descriptor, size: pointSize)
    }
}

// MARK: - Rychlé odpovědi Claudovi

/// Řádek kapslí nad spodní lištou podle toho, co Claude dělá: čeká na volbu (1, 2, 3, Esc),
/// nebo pracuje (Přerušit). Jinak schovaný.
final class QuickActionsView: UIView {
    struct Action {
        let title: String
        let symbol: String?
        let prominent: Bool
        let run: () -> Void
    }

    private let stack = UIStackView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .horizontal
        stack.spacing = 8
        stack.alignment = .center
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor),
            heightAnchor.constraint(equalToConstant: 40),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) se nepoužívá") }

    var isEmpty: Bool { stack.arrangedSubviews.isEmpty }

    func set(_ actions: [Action]) {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let theme = Theme.current
        for action in actions {
            let panel = Glass.panel(cornerRadius: 20, interactive: true, tint: action.prominent ? theme.accentFill : nil)
            let button = UIButton(type: .system)
            button.translatesAutoresizingMaskIntoConstraints = false
            var configuration = UIButton.Configuration.plain()
            configuration.title = action.title
            if let symbol = action.symbol {
                configuration.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .bold))
                configuration.imagePadding = 6
            }
            configuration.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16)
            configuration.baseForegroundColor = action.prominent ? .white : theme.foreground
            configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
                var updated = attributes
                updated.font = UIFont.systemFont(ofSize: 15, weight: .semibold)
                return updated
            }
            button.configuration = configuration
            let run = action.run
            button.addAction(UIAction { _ in
                Haptics.tap()
                run()
            }, for: .touchUpInside)
            panel.contentView.addSubview(button)
            NSLayoutConstraint.activate([
                panel.heightAnchor.constraint(equalToConstant: 40),
                panel.widthAnchor.constraint(greaterThanOrEqualToConstant: 48),
                button.topAnchor.constraint(equalTo: panel.contentView.topAnchor),
                button.bottomAnchor.constraint(equalTo: panel.contentView.bottomAnchor),
                button.leadingAnchor.constraint(equalTo: panel.contentView.leadingAnchor),
                button.trailingAnchor.constraint(equalTo: panel.contentView.trailingAnchor),
            ])
            if #unavailable(iOS 26.0), action.prominent { panel.backgroundColor = theme.accentFill }
            stack.addArrangedSubview(panel)
        }
    }
}

// MARK: - Záhlaví vpravo nahoře

/// Záhlaví jako v Mailu (malý řádek nad velkým titulkem), ale zarovnané doprava, aby levý horní
/// roh zůstal prázdný. Klepnutí otevře přehled relací, podržení nabídku relace.
/// Bez spojení je v malém řádku červená tečka a „Zkusit znovu“.
final class SessionHeaderView: UIView, UIContextMenuInteractionDelegate {
    var onTap: (() -> Void)?
    var onReconnect: (() -> Void)?
    var menuProvider: (() -> UIMenu?)?
    /// Akce vpravo (Claude, příkazy, nastavení).
    let actionsButton = GlassCircleButton(symbol: "asterisk", label: "Akce a Claude", size: 44)

    private let dot = UIView()
    private let statusLabel = UILabel()
    private let titleLabel = UILabel()
    private var actionable = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        dot.translatesAutoresizingMaskIntoConstraints = false
        dot.layer.cornerRadius = 3.5
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.font = UIFont.systemFont(ofSize: 12, weight: .semibold)
        statusLabel.textAlignment = .right
        statusLabel.lineBreakMode = .byTruncatingHead
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = Theme.titleFont(size: 26)
        titleLabel.textAlignment = .right
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.adjustsFontSizeToFitWidth = true
        titleLabel.minimumScaleFactor = 0.66
        actionsButton.button.showsMenuAsPrimaryAction = true
        for view in [dot, statusLabel, titleLabel, actionsButton] as [UIView] { addSubview(view) }
        NSLayoutConstraint.activate([
            actionsButton.trailingAnchor.constraint(equalTo: trailingAnchor),
            actionsButton.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            statusLabel.topAnchor.constraint(equalTo: topAnchor),
            statusLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),
            statusLabel.leadingAnchor.constraint(greaterThanOrEqualTo: dot.trailingAnchor, constant: 6),
            dot.centerYAnchor.constraint(equalTo: statusLabel.centerYAnchor),
            dot.widthAnchor.constraint(equalToConstant: 7),
            dot.heightAnchor.constraint(equalToConstant: 7),
            dot.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor),
            titleLabel.topAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: 0),
            titleLabel.trailingAnchor.constraint(equalTo: actionsButton.leadingAnchor, constant: -10),
            titleLabel.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor),
            titleLabel.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        dot.trailingAnchor.constraint(equalTo: statusLabel.leadingAnchor, constant: -6).isActive = true
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped(_:))))
        addInteraction(UIContextMenuInteraction(delegate: self))
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) se nepoužívá") }

    func set(title: String, status: String, color: UIColor?, actionable: Bool) {
        let theme = Theme.current
        self.actionable = actionable
        titleLabel.text = title
        titleLabel.textColor = theme.foreground
        actionsButton.tint = theme.accent
        statusLabel.text = actionable ? "\(status) · Zkusit znovu" : status
        statusLabel.textColor = actionable ? theme.foreground : theme.secondaryText
        dot.backgroundColor = color
        dot.isHidden = color == nil
        accessibilityLabel = "\(title), \(statusLabel.text ?? "")"
        accessibilityHint = actionable ? "Klepnutím znovu připojit" : "Přehled relací"
    }

    @objc private func tapped(_ gesture: UITapGestureRecognizer) {
        Haptics.tap()
        let point = gesture.location(in: self)
        if actionable && point.y < statusLabel.frame.maxY + 6 { onReconnect?() } else { onTap?() }
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in self?.menuProvider?() }
    }
}
