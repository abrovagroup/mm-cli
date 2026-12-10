import UIKit

struct TabItem: Equatable {
    var title: String
    var indicator: TabIndicator
    var attention: Bool
    var closable: Bool
}

@MainActor
protocol SessionTabBarDelegate: AnyObject {
    func tabBar(_ bar: SessionTabBar, didSelect index: Int)
    func tabBar(_ bar: SessionTabBar, didClose index: Int)
    func tabBarAddSession(_ bar: SessionTabBar)
    func tabBarAddMenu(_ bar: SessionTabBar) -> [UIMenuElement]
    func tabBar(_ bar: SessionTabBar, menuForTabAt index: Int) -> UIMenu?
    func tabBarMainMenu(_ bar: SessionTabBar) -> [UIMenuElement]
}

/// Horní lišta: karty relací jako kapsle (vybraná má podklad, který mezi nimi plyne),
/// vpravo skleněná kapsle s „+“ (podržením nabídka) a „…“.
final class SessionTabBar: UIView, UIContextMenuInteractionDelegate {
    weak var delegate: SessionTabBarDelegate?

    private let scrollView = UIScrollView()
    private let stack = UIStackView()
    private let highlight = UIView()
    private let actionsPanel = Glass.panel(cornerRadius: 19, interactive: true)
    private let addButton = UIButton(type: .system)
    private let menuButton = UIButton(type: .system)
    private let divider = UIView()
    private var chips: [TabChip] = []
    private(set) var selectedIndex = 0
    private var theme = Theme.current

    override init(frame: CGRect) {
        super.init(frame: frame)
        build()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) se nepoužívá") }

    private func build() {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.alwaysBounceHorizontal = true
        scrollView.contentInset = UIEdgeInsets(top: 0, left: 10, bottom: 0, right: 10)
        scrollView.clipsToBounds = false
        addSubview(scrollView)

        highlight.layer.cornerRadius = 17
        highlight.layer.cornerCurve = .continuous
        highlight.isUserInteractionEnabled = false
        highlight.alpha = 0
        scrollView.addSubview(highlight)

        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .horizontal
        stack.spacing = 4
        stack.alignment = .center
        scrollView.addSubview(stack)

        addSubview(actionsPanel)
        let symbol = UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        addButton.translatesAutoresizingMaskIntoConstraints = false
        addButton.setImage(UIImage(systemName: "plus", withConfiguration: symbol), for: .normal)
        addButton.accessibilityLabel = "Nová karta"
        addButton.accessibilityHint = "Podržením další možnosti"
        addButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            Haptics.tap()
            self.delegate?.tabBarAddSession(self)
        }, for: .touchUpInside)
        addButton.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] completion in
            MainActor.assumeIsolated {
                guard let self, let delegate = self.delegate else { completion([]); return }
                completion(delegate.tabBarAddMenu(self))
            }
        }])
        addButton.showsMenuAsPrimaryAction = false

        menuButton.translatesAutoresizingMaskIntoConstraints = false
        menuButton.setImage(UIImage(systemName: "ellipsis", withConfiguration: symbol), for: .normal)
        menuButton.accessibilityLabel = "Nabídka"
        menuButton.showsMenuAsPrimaryAction = true
        menuButton.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] completion in
            MainActor.assumeIsolated {
                guard let self, let delegate = self.delegate else { completion([]); return }
                completion(delegate.tabBarMainMenu(self))
            }
        }])

        divider.translatesAutoresizingMaskIntoConstraints = false
        actionsPanel.contentView.addSubview(addButton)
        actionsPanel.contentView.addSubview(divider)
        actionsPanel.contentView.addSubview(menuButton)

        NSLayoutConstraint.activate([
            actionsPanel.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -12),
            actionsPanel.centerYAnchor.constraint(equalTo: centerYAnchor),
            actionsPanel.heightAnchor.constraint(equalToConstant: 38),
            addButton.leadingAnchor.constraint(equalTo: actionsPanel.contentView.leadingAnchor, constant: 4),
            addButton.topAnchor.constraint(equalTo: actionsPanel.contentView.topAnchor),
            addButton.bottomAnchor.constraint(equalTo: actionsPanel.contentView.bottomAnchor),
            addButton.widthAnchor.constraint(equalToConstant: 38),
            divider.leadingAnchor.constraint(equalTo: addButton.trailingAnchor),
            divider.centerYAnchor.constraint(equalTo: actionsPanel.contentView.centerYAnchor),
            divider.widthAnchor.constraint(equalToConstant: 1),
            divider.heightAnchor.constraint(equalToConstant: 18),
            menuButton.leadingAnchor.constraint(equalTo: divider.trailingAnchor),
            menuButton.trailingAnchor.constraint(equalTo: actionsPanel.contentView.trailingAnchor, constant: -4),
            menuButton.topAnchor.constraint(equalTo: actionsPanel.contentView.topAnchor),
            menuButton.bottomAnchor.constraint(equalTo: actionsPanel.contentView.bottomAnchor),
            menuButton.widthAnchor.constraint(equalToConstant: 38),

            scrollView.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: actionsPanel.leadingAnchor, constant: -6),
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),

            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            stack.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor),
        ])
        applyTheme()
    }

    func applyTheme() {
        theme = Theme.current
        highlight.backgroundColor = theme.strongFill
        addButton.tintColor = theme.foreground
        menuButton.tintColor = theme.foreground
        divider.backgroundColor = theme.foreground.withAlphaComponent(0.14)
        chips.forEach { $0.applyTheme(theme) }
    }

    // MARK: Obsah

    /// Celý seznam najednou (při spuštění).
    func reload(items: [TabItem], selected: Int) {
        chips.forEach { $0.removeFromSuperview() }
        chips = []
        for item in items { stack.addArrangedSubview(makeChip(item)) }
        selectedIndex = min(max(selected, 0), max(items.count - 1, 0))
        refreshSelection(animated: false)
    }

    func update(items: [TabItem]) {
        guard items.count == chips.count else {
            reload(items: items, selected: selectedIndex)
            return
        }
        for (chip, item) in zip(chips, items) where chip.item != item {
            chip.item = item
        }
        refreshClosable()
    }

    func insert(_ item: TabItem, at index: Int) {
        let chip = makeChip(item)
        stack.insertArrangedSubview(chip, at: index)
        chips.remove(at: chips.count - 1)
        chips.insert(chip, at: index)
        chip.alpha = 0
        chip.transform = Motion.reduced ? .identity : CGAffineTransform(scaleX: 0.6, y: 0.6)
        layoutIfNeeded()
        Motion.spring(0.5, damping: 0.78, {
            chip.alpha = 1
            chip.transform = .identity
        })
        refreshClosable()
    }

    func remove(at index: Int, newSelection: Int) {
        guard chips.indices.contains(index) else { return }
        let chip = chips.remove(at: index)
        selectedIndex = min(max(newSelection, 0), max(chips.count - 1, 0))
        Motion.spring(0.38, damping: 0.9, {
            chip.alpha = 0
            chip.transform = Motion.reduced ? .identity : CGAffineTransform(scaleX: 0.6, y: 0.6)
            chip.isHidden = true
            self.stack.layoutIfNeeded()
        }, completion: { _ in chip.removeFromSuperview() })
        refreshSelection(animated: true)
    }

    func select(_ index: Int, animated: Bool) {
        guard chips.indices.contains(index) else { return }
        selectedIndex = index
        refreshSelection(animated: animated)
    }

    private func makeChip(_ item: TabItem) -> TabChip {
        let chip = TabChip(item: item)
        chip.applyTheme(theme)
        chip.addAction(UIAction { [weak self, weak chip] _ in
            guard let self, let chip, let index = self.chips.firstIndex(of: chip) else { return }
            if index != self.selectedIndex { Haptics.select() }
            self.delegate?.tabBar(self, didSelect: index)
        }, for: .touchUpInside)
        chip.onClose = { [weak self, weak chip] in
            guard let self, let chip, let index = self.chips.firstIndex(of: chip) else { return }
            self.delegate?.tabBar(self, didClose: index)
        }
        chip.addInteraction(UIContextMenuInteraction(delegate: self))
        chips.append(chip)
        return chip
    }

    private func refreshClosable() {
        for (index, chip) in chips.enumerated() {
            chip.showsClose = index == selectedIndex && chips.count > 1 && chip.item.closable
        }
    }

    private func refreshSelection(animated: Bool) {
        for (index, chip) in chips.enumerated() { chip.isSelectedTab = index == selectedIndex }
        refreshClosable()
        setNeedsLayout()
        if animated {
            Motion.spring(0.42, damping: 0.82, {
                self.layoutIfNeeded()
                self.positionHighlight()
            })
        } else {
            layoutIfNeeded()
            positionHighlight()
        }
        if chips.indices.contains(selectedIndex) {
            let frame = chips[selectedIndex].frame.insetBy(dx: -24, dy: 0)
            scrollView.scrollRectToVisible(stack.convert(frame, to: scrollView), animated: animated)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        positionHighlight()
    }

    private func positionHighlight() {
        guard chips.indices.contains(selectedIndex) else {
            highlight.alpha = 0
            return
        }
        let chip = chips[selectedIndex]
        highlight.frame = stack.convert(chip.frame, to: scrollView)
        highlight.alpha = 1
    }

    // MARK: Kontextová nabídka karty

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard let chip = interaction.view as? TabChip, let index = chips.firstIndex(of: chip) else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            guard let self else { return nil }
            return self.delegate?.tabBar(self, menuForTabAt: index)
        }
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                configuration: UIContextMenuConfiguration,
                                highlightPreviewForItemWithIdentifier identifier: NSCopying) -> UITargetedPreview? {
        guard let chip = interaction.view else { return nil }
        let parameters = UIPreviewParameters()
        parameters.visiblePath = UIBezierPath(roundedRect: chip.bounds, cornerRadius: chip.bounds.height / 2)
        parameters.backgroundColor = theme.background
        return UITargetedPreview(view: chip, parameters: parameters)
    }
}

/// Jedna karta: stav (tečka nebo hvězdička Clauda), název, u vybrané křížek.
final class TabChip: UIControl {
    var item: TabItem { didSet { refreshContent() } }
    var onClose: (() -> Void)?
    var isSelectedTab = false { didSet { if isSelectedTab != oldValue { refreshColors() } } }
    var showsClose = false {
        didSet {
            guard showsClose != oldValue else { return }
            closeButton.isHidden = !showsClose
            closeWidth.constant = showsClose ? 22 : 0
        }
    }

    private let dot = UIView()
    private let icon = UIImageView()
    private let label = UILabel()
    private let badge = UIView()
    private let closeButton = UIButton(type: .system)
    private var closeWidth: NSLayoutConstraint!
    private var theme = Theme.current
    private var pulsing = false

    init(item: TabItem) {
        self.item = item
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isAccessibilityElement = true
        accessibilityTraits = .button

        dot.translatesAutoresizingMaskIntoConstraints = false
        dot.layer.cornerRadius = 3.5
        dot.isUserInteractionEnabled = false
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.image = UIImage(systemName: "asterisk", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .heavy))
        icon.contentMode = .center
        icon.isUserInteractionEnabled = false

        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = UIFont.systemFont(ofSize: 14, weight: .semibold)
        label.lineBreakMode = .byTruncatingTail
        label.isUserInteractionEnabled = false

        badge.translatesAutoresizingMaskIntoConstraints = false
        badge.layer.cornerRadius = 4
        badge.isUserInteractionEnabled = false
        badge.isHidden = true

        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.setImage(UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .bold)), for: .normal)
        closeButton.accessibilityLabel = "Zavřít kartu"
        closeButton.isHidden = true
        closeButton.addAction(UIAction { [weak self] _ in self?.onClose?() }, for: .touchUpInside)

        for view in [dot, icon, label, closeButton, badge] { addSubview(view) }
        closeWidth = closeButton.widthAnchor.constraint(equalToConstant: 0)
        let labelWidth = label.widthAnchor.constraint(lessThanOrEqualToConstant: 168)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 34),
            dot.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 13),
            dot.centerYAnchor.constraint(equalTo: centerYAnchor),
            dot.widthAnchor.constraint(equalToConstant: 7),
            dot.heightAnchor.constraint(equalToConstant: 7),
            icon.centerXAnchor.constraint(equalTo: dot.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: dot.centerYAnchor),
            label.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: 8),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            labelWidth,
            closeButton.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 2),
            closeButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            closeButton.heightAnchor.constraint(equalToConstant: 30),
            closeWidth,
            closeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -9),
            badge.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            badge.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            badge.widthAnchor.constraint(equalToConstant: 8),
            badge.heightAnchor.constraint(equalToConstant: 8),
        ])
        refreshContent()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) se nepoužívá") }

    func applyTheme(_ theme: TerminalTheme) {
        self.theme = theme
        refreshColors()
    }

    private func refreshContent() {
        label.text = item.title
        badge.isHidden = !item.attention
        accessibilityLabel = item.title
        accessibilityValue = TabChip.describe(item.indicator) + (item.attention ? ", nové" : "")
        refreshColors()
    }

    private func refreshColors() {
        label.textColor = isSelectedTab ? theme.foreground : theme.secondaryText
        closeButton.tintColor = theme.secondaryText
        badge.backgroundColor = Theme.attention
        let (claude, color, pulse) = indicatorStyle()
        dot.isHidden = claude
        icon.isHidden = !claude
        dot.backgroundColor = color
        icon.tintColor = color
        setPulsing(pulse && !Motion.reduced)
    }

    /// Hvězdička Clauda místo tečky, barva, pulzování.
    private func indicatorStyle() -> (Bool, UIColor, Bool) {
        switch item.indicator {
        case .offline: return (false, Theme.offline, false)
        case .connecting: return (false, Theme.pending, true)
        case .idle: return (false, Theme.online, false)
        case .running: return (false, theme.accent, true)
        case .claudeWorking: return (true, theme.accent, true)
        case .claudeWaiting: return (true, Theme.attention, false)
        case .claudeIdle: return (true, theme.secondaryText, false)
        }
    }

    private func setPulsing(_ on: Bool) {
        guard on != pulsing else { return }
        pulsing = on
        for layer in [dot.layer, icon.layer] {
            layer.removeAnimation(forKey: "pulse")
            guard on else { continue }
            let animation = CABasicAnimation(keyPath: "opacity")
            animation.fromValue = 1
            animation.toValue = 0.3
            animation.duration = 0.85
            animation.autoreverses = true
            animation.repeatCount = .infinity
            animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            layer.add(animation, forKey: "pulse")
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // Animace se po návratu do okna ztratí, obnovit.
        if window != nil, pulsing {
            pulsing = false
            refreshColors()
        }
    }

    private static func describe(_ indicator: TabIndicator) -> String {
        switch indicator {
        case .offline: return "bez spojení"
        case .connecting: return "připojuje se"
        case .idle: return "připojeno"
        case .running: return "běží příkaz"
        case .claudeWorking: return "Claude pracuje"
        case .claudeWaiting: return "Claude čeká na odpověď"
        case .claudeIdle: return "Claude"
        }
    }
}
