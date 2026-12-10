import UIKit
import UserNotifications

// MARK: - Systémová oznámení

/// Oznámení iOS, když je aplikace na pozadí (nebo neaktivní). Klepnutí otevře příslušnou kartu.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()

    /// Klepnutí na oznámení: ID relace na Macu.
    var onOpenSession: ((String) -> Void)? {
        didSet {
            if let pending = pendingOpen, let onOpenSession {
                pendingOpen = nil
                onOpenSession(pending)
            }
        }
    }

    private var pendingOpen: String?
    private var badge = 0

    func configure() {
        UNUserNotificationCenter.current().delegate = self
    }

    /// Jednou, až se aplikace poprvé spojí s Macem.
    func requestAuthorizationIfNeeded() {
        let key = "notificationsRequested"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    func post(title: String, body: String, sessionID: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.threadIdentifier = sessionID
        content.userInfo = ["session": sessionID]
        badge += 1
        content.badge = NSNumber(value: badge)
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { _ in }
    }

    func clearBadge() {
        badge = 0
        let center = UNUserNotificationCenter.current()
        center.setBadgeCount(0) { _ in }
        center.removeAllDeliveredNotifications()
    }

    private func open(_ sessionID: String) {
        if let onOpenSession {
            onOpenSession(sessionID)
        } else {
            pendingOpen = sessionID
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let sessionID = response.notification.request.content.userInfo["session"] as? String
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                if let sessionID { Notifier.shared.open(sessionID) }
            }
        }
        completionHandler()
    }
}

// MARK: - Bublina uvnitř aplikace

/// Skleněná bublina pod kartami: co se stalo v jiné kartě. Klepnutí přepne, tah nahoru zavře.
final class ToastView: UIView {
    var onTap: (() -> Void)?

    private let panel = Glass.panel(cornerRadius: 22, interactive: true)
    private let icon = UIImageView()
    private let titleLabel = UILabel()
    private let bodyLabel = UILabel()
    private var hideItem: DispatchWorkItem?

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        alpha = 0
        isHidden = true
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.25
        layer.shadowRadius = 18
        layer.shadowOffset = CGSize(width: 0, height: 8)
        addSubview(panel)

        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.contentMode = .center
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 15, weight: .bold)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = UIFont.systemFont(ofSize: 15, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail
        bodyLabel.translatesAutoresizingMaskIntoConstraints = false
        bodyLabel.font = UIFont.systemFont(ofSize: 13, weight: .regular)
        bodyLabel.numberOfLines = 2
        for view in [icon, titleLabel, bodyLabel] { panel.contentView.addSubview(view) }

        NSLayoutConstraint.activate([
            panel.topAnchor.constraint(equalTo: topAnchor),
            panel.bottomAnchor.constraint(equalTo: bottomAnchor),
            panel.leadingAnchor.constraint(equalTo: leadingAnchor),
            panel.trailingAnchor.constraint(equalTo: trailingAnchor),
            icon.leadingAnchor.constraint(equalTo: panel.contentView.leadingAnchor, constant: 16),
            icon.centerYAnchor.constraint(equalTo: panel.contentView.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 22),
            titleLabel.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 12),
            titleLabel.trailingAnchor.constraint(equalTo: panel.contentView.trailingAnchor, constant: -18),
            titleLabel.topAnchor.constraint(equalTo: panel.contentView.topAnchor, constant: 12),
            bodyLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            bodyLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),
            bodyLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            bodyLabel.bottomAnchor.constraint(equalTo: panel.contentView.bottomAnchor, constant: -12),
        ])

        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        let swipe = UISwipeGestureRecognizer(target: self, action: #selector(swipedUp))
        swipe.direction = .up
        addGestureRecognizer(swipe)
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) se nepoužívá") }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: 22).cgPath
    }

    func show(symbol: String, tint: UIColor, title: String, body: String, onTap: (() -> Void)?) {
        let theme = Theme.current
        icon.image = UIImage(systemName: symbol)
        icon.tintColor = tint
        titleLabel.text = title
        titleLabel.textColor = theme.foreground
        bodyLabel.text = body
        bodyLabel.textColor = theme.secondaryText
        bodyLabel.isHidden = body.isEmpty
        accessibilityLabel = body.isEmpty ? title : "\(title). \(body)"
        self.onTap = onTap

        hideItem?.cancel()
        superview?.bringSubviewToFront(self)
        if isHidden {
            isHidden = false
            transform = Motion.reduced ? .identity : CGAffineTransform(translationX: 0, y: -30).scaledBy(x: 0.94, y: 0.94)
        }
        Motion.spring(0.5, damping: 0.8, {
            self.alpha = 1
            self.transform = .identity
        })
        UIAccessibility.post(notification: .announcement, argument: accessibilityLabel)
        let item = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.hide() } }
        hideItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.5, execute: item)
    }

    func hide() {
        hideItem?.cancel()
        guard !isHidden else { return }
        Motion.spring(0.35, damping: 1, {
            self.alpha = 0
            if !Motion.reduced { self.transform = CGAffineTransform(translationX: 0, y: -24).scaledBy(x: 0.96, y: 0.96) }
        }, completion: { _ in
            if self.alpha == 0 { self.isHidden = true }
        })
    }

    @objc private func tapped() {
        Haptics.tap()
        onTap?()
        hide()
    }

    @objc private func swipedUp() {
        hide()
    }
}

// MARK: - Panel dole (klávesnice schovaná)

@MainActor
protocol DockDelegate: AnyObject {
    func dockShowKeyboard()
    func dockCompose()
    func dockSnippets()
    func dockClaudeMenu() -> [UIMenuElement]
}

/// Skleněná kapsle dole, když je klávesnice schovaná: klávesnice, napsat, Claude, příkazy.
final class DockView: UIView {
    weak var delegate: DockDelegate?

    private let panel = Glass.panel(cornerRadius: 26, interactive: true)
    private let stack = UIStackView()
    private var buttons: [UIButton] = []
    private var claudeButton: UIButton!

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        addSubview(panel)
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .horizontal
        stack.spacing = 2
        panel.contentView.addSubview(stack)

        let keyboard = makeButton("keyboard", "Klávesnice") { [weak self] in self?.delegate?.dockShowKeyboard() }
        let compose = makeButton("square.and.pencil", "Napsat zprávu") { [weak self] in self?.delegate?.dockCompose() }
        let claude = makeButton("asterisk", "Claude", action: nil)
        claude.showsMenuAsPrimaryAction = true
        claude.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] completion in
            MainActor.assumeIsolated { completion(self?.delegate?.dockClaudeMenu() ?? []) }
        }])
        claudeButton = claude
        let snippets = makeButton("bolt", "Příkazy") { [weak self] in self?.delegate?.dockSnippets() }
        for button in [keyboard, compose, claude, snippets] { stack.addArrangedSubview(button) }

        NSLayoutConstraint.activate([
            panel.topAnchor.constraint(equalTo: topAnchor),
            panel.bottomAnchor.constraint(equalTo: bottomAnchor),
            panel.leadingAnchor.constraint(equalTo: leadingAnchor),
            panel.trailingAnchor.constraint(equalTo: trailingAnchor),
            heightAnchor.constraint(equalToConstant: 52),
            stack.topAnchor.constraint(equalTo: panel.contentView.topAnchor, constant: 4),
            stack.bottomAnchor.constraint(equalTo: panel.contentView.bottomAnchor, constant: -4),
            stack.leadingAnchor.constraint(equalTo: panel.contentView.leadingAnchor, constant: 6),
            stack.trailingAnchor.constraint(equalTo: panel.contentView.trailingAnchor, constant: -6),
        ])
        applyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) se nepoužívá") }

    private func makeButton(_ symbol: String, _ label: String, action: (() -> Void)?) -> UIButton {
        let button = UIButton(type: .system)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.setImage(UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold)), for: .normal)
        button.accessibilityLabel = label
        button.widthAnchor.constraint(equalToConstant: 54).isActive = true
        if let action {
            button.addAction(UIAction { _ in
                Haptics.tap()
                action()
            }, for: .touchUpInside)
        }
        buttons.append(button)
        return button
    }

    func applyTheme() {
        let theme = Theme.current
        buttons.forEach { $0.tintColor = theme.foreground }
        claudeButton.tintColor = theme.accent
    }
}

// MARK: - Stav spojení

/// Kapsle pod kartami, jen když vybraná karta není připojená. Klepnutí připojí hned.
final class StatusBanner: UIView {
    var onTap: (() -> Void)?

    private let panel = Glass.panel(cornerRadius: 17)
    private let dot = UIView()
    private let label = UILabel()
    private var shown = false

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        alpha = 0
        isHidden = true
        addSubview(panel)
        dot.translatesAutoresizingMaskIntoConstraints = false
        dot.layer.cornerRadius = 3.5
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = UIFont.systemFont(ofSize: 13, weight: .semibold)
        label.lineBreakMode = .byTruncatingTail
        panel.contentView.addSubview(dot)
        panel.contentView.addSubview(label)
        NSLayoutConstraint.activate([
            panel.topAnchor.constraint(equalTo: topAnchor),
            panel.bottomAnchor.constraint(equalTo: bottomAnchor),
            panel.leadingAnchor.constraint(equalTo: leadingAnchor),
            panel.trailingAnchor.constraint(equalTo: trailingAnchor),
            heightAnchor.constraint(equalToConstant: 34),
            dot.leadingAnchor.constraint(equalTo: panel.contentView.leadingAnchor, constant: 14),
            dot.centerYAnchor.constraint(equalTo: panel.contentView.centerYAnchor),
            dot.widthAnchor.constraint(equalToConstant: 7),
            dot.heightAnchor.constraint(equalToConstant: 7),
            label.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: panel.contentView.trailingAnchor, constant: -14),
            label.centerYAnchor.constraint(equalTo: panel.contentView.centerYAnchor),
        ])
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) se nepoužívá") }

    func set(text: String, color: UIColor, actionable: Bool) {
        label.text = actionable ? "\(text) · Zkusit znovu" : text
        label.textColor = Theme.current.foreground
        dot.backgroundColor = color
        accessibilityLabel = label.text
    }

    func setVisible(_ visible: Bool) {
        guard visible != shown else { return }
        shown = visible
        if visible {
            isHidden = false
            transform = Motion.reduced ? .identity : CGAffineTransform(translationX: 0, y: -12)
        }
        Motion.spring(0.4, damping: 0.85, {
            self.alpha = visible ? 1 : 0
            self.transform = visible || Motion.reduced ? .identity : CGAffineTransform(translationX: 0, y: -12)
        }, completion: { _ in
            if !self.shown { self.isHidden = true }
        })
    }

    @objc private func tapped() {
        Haptics.tap()
        onTap?()
    }
}

/// Kulaté skleněné tlačítko (posun na konec výstupu).
final class RoundGlassButton: UIView {
    private let panel = Glass.panel(cornerRadius: 22, interactive: true)
    let button = UIButton(type: .system)
    private var shown = false

    init(symbol: String, label: String) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        alpha = 0
        isHidden = true
        addSubview(panel)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.setImage(UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .bold)), for: .normal)
        button.accessibilityLabel = label
        panel.contentView.addSubview(button)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 44),
            heightAnchor.constraint(equalToConstant: 44),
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

    func setVisible(_ visible: Bool) {
        guard visible != shown else { return }
        shown = visible
        if visible {
            isHidden = false
            transform = Motion.reduced ? .identity : CGAffineTransform(scaleX: 0.5, y: 0.5)
        }
        Motion.spring(0.4, damping: 0.75, {
            self.alpha = visible ? 1 : 0
            self.transform = visible || Motion.reduced ? .identity : CGAffineTransform(scaleX: 0.5, y: 0.5)
        }, completion: { _ in
            if !self.shown { self.isHidden = true }
        })
    }
}
