import SwiftTerm
import UIKit

@MainActor
protocol KeyBarActions: AnyObject {
    func keyBarHideKeyboard(_ bar: KeyBar)
    func keyBarCompose(_ bar: KeyBar)
    func keyBarClaudeMenu(_ bar: KeyBar) -> [UIMenuElement]
}

/// Lišta nad klávesnicí: vlevo skrýt klávesnici, uprostřed posuvný pás kláves terminálu,
/// vpravo akce a Claude. Tah dolů po liště klávesnici schová.
final class KeyBar: UIView, UIInputViewAudioFeedback {
    weak var terminal: TerminalView?
    weak var actions: KeyBarActions?

    var enableInputClicksWhenVisible: Bool { true }

    private enum Key {
        case compose, esc, tab, shiftTab, ctrl, alt, up, down, left, right, ctrlC, newline, home, end
        case text(String)
    }

    private let hideButton = UIButton(type: .system)
    private let claudeButton = UIButton(type: .system)
    private let hidePanel = Glass.panel(cornerRadius: 22, interactive: true)
    private let claudePanel = Glass.panel(cornerRadius: 22, interactive: true)
    private let keysPanel = Glass.panel(cornerRadius: 22)
    private let scrollView = UIScrollView()
    private let stack = UIStackView()
    private var keyButtons: [KeyButton] = []
    private weak var ctrlButton: KeyButton?
    private weak var altButton: KeyButton?
    private var theme: TerminalTheme?

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 390, height: 58))
        autoresizingMask = [.flexibleWidth]
        backgroundColor = .clear
        build()
        NotificationCenter.default.addObserver(self, selector: #selector(modifiersReset),
                                               name: .terminalViewControlModifierReset, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(modifiersReset),
                                               name: .terminalViewMetaModifierReset, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) se nepoužívá") }

    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: 58) }

    private func build() {
        for panel in [hidePanel, keysPanel, claudePanel] { addSubview(panel) }

        hideButton.translatesAutoresizingMaskIntoConstraints = false
        hideButton.setImage(UIImage(systemName: "keyboard.chevron.compact.down",
                                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .medium)), for: .normal)
        hideButton.accessibilityLabel = "Skrýt klávesnici"
        hideButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            Haptics.key()
            self.actions?.keyBarHideKeyboard(self)
        }, for: .touchUpInside)
        hidePanel.contentView.addSubview(hideButton)

        claudeButton.translatesAutoresizingMaskIntoConstraints = false
        claudeButton.setImage(UIImage(systemName: "asterisk",
                                      withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .bold)), for: .normal)
        claudeButton.accessibilityLabel = "Akce a Claude"
        claudeButton.showsMenuAsPrimaryAction = true
        claudeButton.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] completion in
            MainActor.assumeIsolated {
                guard let self, let actions = self.actions else { completion([]); return }
                completion(actions.keyBarClaudeMenu(self))
            }
        }])
        claudePanel.contentView.addSubview(claudeButton)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.alwaysBounceHorizontal = true
        scrollView.delaysContentTouches = true
        scrollView.canCancelContentTouches = true
        keysPanel.contentView.addSubview(scrollView)

        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .horizontal
        stack.spacing = 2
        stack.alignment = .center
        scrollView.addSubview(stack)

        let keys: [Key] = [
            .compose, .esc, .shiftTab, .up, .down, .left, .right, .tab, .ctrl, .alt, .ctrlC, .newline,
            .text("/"), .text("@"), .text("!"), .text("#"), .text("~"), .text("|"), .text("-"), .text("_"),
            .text(":"), .text("$"), .text("*"), .text("\\"), .text("`"), .text("\""), .text("'"),
            .text("<"), .text(">"), .text("&"), .text(";"), .text("="), .text("{"), .text("}"),
            .text("["), .text("]"), .text("("), .text(")"), .home, .end,
        ]
        for key in keys { stack.addArrangedSubview(makeButton(for: key)) }
        let swipe = UISwipeGestureRecognizer(target: self, action: #selector(swipedDown))
        swipe.direction = .down
        addGestureRecognizer(swipe)

        NSLayoutConstraint.activate([
            hidePanel.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor, constant: 8),
            hidePanel.centerYAnchor.constraint(equalTo: centerYAnchor),
            hidePanel.widthAnchor.constraint(equalToConstant: 44),
            hidePanel.heightAnchor.constraint(equalToConstant: 44),
            hideButton.topAnchor.constraint(equalTo: hidePanel.contentView.topAnchor),
            hideButton.bottomAnchor.constraint(equalTo: hidePanel.contentView.bottomAnchor),
            hideButton.leadingAnchor.constraint(equalTo: hidePanel.contentView.leadingAnchor),
            hideButton.trailingAnchor.constraint(equalTo: hidePanel.contentView.trailingAnchor),

            claudePanel.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -8),
            claudePanel.centerYAnchor.constraint(equalTo: centerYAnchor),
            claudePanel.widthAnchor.constraint(equalToConstant: 44),
            claudePanel.heightAnchor.constraint(equalToConstant: 44),
            claudeButton.topAnchor.constraint(equalTo: claudePanel.contentView.topAnchor),
            claudeButton.bottomAnchor.constraint(equalTo: claudePanel.contentView.bottomAnchor),
            claudeButton.leadingAnchor.constraint(equalTo: claudePanel.contentView.leadingAnchor),
            claudeButton.trailingAnchor.constraint(equalTo: claudePanel.contentView.trailingAnchor),

            keysPanel.leadingAnchor.constraint(equalTo: hidePanel.trailingAnchor, constant: 6),
            keysPanel.trailingAnchor.constraint(equalTo: claudePanel.leadingAnchor, constant: -6),
            keysPanel.centerYAnchor.constraint(equalTo: centerYAnchor),
            keysPanel.heightAnchor.constraint(equalToConstant: 44),

            scrollView.topAnchor.constraint(equalTo: keysPanel.contentView.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: keysPanel.contentView.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: keysPanel.contentView.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: keysPanel.contentView.trailingAnchor),

            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: 4),
            stack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -4),
            stack.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor),
        ])
        applyTheme(Theme.current)
    }

    @objc private func swipedDown() {
        Haptics.tap()
        actions?.keyBarHideKeyboard(self)
    }

    private func makeButton(for key: Key) -> KeyButton {
        let button = KeyButton()
        switch key {
        case .compose:
            button.setSymbol("square.and.pencil", label: "Napsat zprávu")
            button.isProminent = true
            button.onTap = { [weak self] in
                guard let self else { return }
                self.actions?.keyBarCompose(self)
            }
        case .esc:
            button.setText("esc", label: "Escape, u Clauda přerušit")
            button.onTap = { [weak self] in self?.send([0x1b]) }
        case .tab:
            button.setSymbol("arrow.right.to.line", label: "Tabulátor")
            button.onTap = { [weak self] in self?.send([0x09]) }
        case .shiftTab:
            button.setText("⇧⇥", label: "Shift Tab, u Clauda přepnout režim")
            button.onTap = { [weak self] in self?.send([0x1b, 0x5b, 0x5a]) }
        case .ctrl:
            button.setText("ctrl", label: "Control")
            button.isToggle = true
            button.onTap = { [weak self] in self?.toggleControl() }
            ctrlButton = button
        case .alt:
            button.setSymbol("option", label: "Option")
            button.isToggle = true
            button.onTap = { [weak self] in self?.toggleMeta() }
            altButton = button
        case .up:
            button.setSymbol("arrow.up", label: "Nahoru")
            button.repeats = true
            button.onTap = { [weak self] in self?.terminal?.sendKeyUp() }
        case .down:
            button.setSymbol("arrow.down", label: "Dolů")
            button.repeats = true
            button.onTap = { [weak self] in self?.terminal?.sendKeyDown() }
        case .left:
            button.setSymbol("arrow.left", label: "Doleva")
            button.repeats = true
            button.onTap = { [weak self] in self?.terminal?.sendKeyLeft() }
        case .right:
            button.setSymbol("arrow.right", label: "Doprava")
            button.repeats = true
            button.onTap = { [weak self] in self?.terminal?.sendKeyRight() }
        case .ctrlC:
            button.setText("^C", label: "Control C, ukončit příkaz")
            button.onTap = { [weak self] in self?.send([0x03]) }
        case .newline:
            button.setText("⇧↵", label: "Nový řádek bez odeslání")
            button.onTap = { [weak self] in self?.send([0x0a]) }
        case .home:
            button.setText("home", label: "Na začátek řádku")
            button.onTap = { [weak self] in self?.terminal?.sendKeyHome() }
        case .end:
            button.setText("end", label: "Na konec řádku")
            button.onTap = { [weak self] in self?.terminal?.sendKeyEnd() }
        case .text(let text):
            button.setText(text, label: text)
            button.onTap = { [weak self] in self?.terminal?.insertText(text) }
        }
        button.onPress = { [weak self] in self?.playClick() }
        keyButtons.append(button)
        return button
    }

    func applyTheme(_ theme: TerminalTheme) {
        self.theme = theme
        overrideUserInterfaceStyle = theme.userInterfaceStyle
        hideButton.tintColor = theme.foreground
        claudeButton.tintColor = theme.accent
        keyButtons.forEach { $0.applyTheme(theme) }
        updateModifiers()
    }

    private func playClick() {
        UIDevice.current.playInputClick()
        Haptics.key()
    }

    private func send(_ bytes: [UInt8]) {
        terminal?.send(bytes)
    }

    private func toggleControl() {
        guard let terminal else { return }
        terminal.controlModifier.toggle()
        updateModifiers()
    }

    private func toggleMeta() {
        guard let terminal else { return }
        terminal.metaModifier.toggle()
        updateModifiers()
    }

    @objc private func modifiersReset() {
        updateModifiers()
    }

    private func updateModifiers() {
        ctrlButton?.isActive = terminal?.controlModifier ?? false
        altButton?.isActive = terminal?.metaModifier ?? false
    }
}

/// Jedna klávesa lišty: text v systémovém písmu nebo symbol, při stisku se lehce zmenší.
final class KeyButton: UIControl {
    var onTap: (() -> Void)?
    var onPress: (() -> Void)?
    /// Šipky: drží se, opakují se.
    var repeats = false
    /// Ctrl, Option: zůstane zapnutá pro další klávesu.
    var isToggle = false
    var isProminent = false
    var isActive = false { didSet { if isActive != oldValue { refresh(animated: true) } } }

    private let fill = UIView()
    private let label = UILabel()
    private let icon = UIImageView()
    private var theme = Theme.current
    private var repeatTimer: Timer?
    private var repeatStart: DispatchWorkItem?

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        isAccessibilityElement = true
        accessibilityTraits = .keyboardKey

        fill.translatesAutoresizingMaskIntoConstraints = false
        fill.isUserInteractionEnabled = false
        fill.layer.cornerRadius = 12
        fill.layer.cornerCurve = .continuous
        addSubview(fill)

        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = UIFont.systemFont(ofSize: 16, weight: .medium)
        label.textAlignment = .center
        addSubview(label)

        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.contentMode = .center
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        addSubview(icon)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 36),
            widthAnchor.constraint(greaterThanOrEqualToConstant: 40),
            fill.topAnchor.constraint(equalTo: topAnchor),
            fill.bottomAnchor.constraint(equalTo: bottomAnchor),
            fill.leadingAnchor.constraint(equalTo: leadingAnchor),
            fill.trailingAnchor.constraint(equalTo: trailingAnchor),
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 10),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10),
            icon.centerXAnchor.constraint(equalTo: centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])

        addTarget(self, action: #selector(touchDown), for: .touchDown)
        addTarget(self, action: #selector(touchUp), for: .touchUpInside)
        addTarget(self, action: #selector(touchCancel), for: [.touchUpOutside, .touchCancel, .touchDragExit])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) se nepoužívá") }

    func setText(_ text: String, label accessibility: String) {
        label.text = text
        icon.image = nil
        accessibilityLabel = accessibility
    }

    func setSymbol(_ name: String, label accessibility: String) {
        icon.image = UIImage(systemName: name)
        label.text = nil
        accessibilityLabel = accessibility
    }

    func applyTheme(_ theme: TerminalTheme) {
        self.theme = theme
        refresh(animated: false)
    }

    private func refresh(animated: Bool) {
        let changes = {
            if self.isActive {
                self.fill.backgroundColor = self.theme.accentFill
                self.label.textColor = .white
                self.icon.tintColor = .white
            } else {
                self.fill.backgroundColor = self.isHighlighted ? self.theme.strongFill : .clear
                let color = self.isProminent ? self.theme.accent : self.theme.foreground
                self.label.textColor = color
                self.icon.tintColor = color
            }
        }
        if animated { UIView.animate(withDuration: 0.15, animations: changes) } else { changes() }
        accessibilityTraits = isActive ? [.keyboardKey, .selected] : .keyboardKey
    }

    @objc private func touchDown() {
        isHighlighted = true
        refresh(animated: false)
        if !Motion.reduced {
            UIView.animate(withDuration: 0.12, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.transform = CGAffineTransform(scaleX: 0.9, y: 0.9)
            }
        }
        if repeats {
            fire()
            let start = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated { self?.startRepeating() }
            }
            repeatStart = start
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.42, execute: start)
        }
    }

    @objc private func touchUp() {
        if !repeats { fire() }
        release()
    }

    @objc private func touchCancel() {
        release()
    }

    private func fire() {
        onPress?()
        onTap?()
    }

    private func startRepeating() {
        guard isHighlighted else { return }
        let timer = Timer(timeInterval: 0.07, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.onTap?() }
        }
        RunLoop.main.add(timer, forMode: .common)
        repeatTimer = timer
    }

    private func release() {
        repeatStart?.cancel()
        repeatStart = nil
        repeatTimer?.invalidate()
        repeatTimer = nil
        isHighlighted = false
        Motion.spring(0.3, damping: 0.7, { self.transform = .identity })
        refresh(animated: true)
    }
}
