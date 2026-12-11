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

/// Skleněná bublina dole nad lištou (jako tipy v Mailu): co se stalo v jiné relaci.
/// Klepnutí přepne, tah dolů nebo do strany zavře. Vpravo může mít akci v barvě relace.
final class ToastView: UIView {
    var onTap: (() -> Void)?

    private let panel = Glass.panel(cornerRadius: 26, interactive: true)
    private let icon = UIImageView()
    private let titleLabel = UILabel()
    private let bodyLabel = UILabel()
    private let actionLabel = UILabel()
    private var hideItem: DispatchWorkItem?

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        alpha = 0
        isHidden = true
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.28
        layer.shadowRadius = 22
        layer.shadowOffset = CGSize(width: 0, height: 10)
        addSubview(panel)

        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.contentMode = .center
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 16, weight: .bold)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = UIFont.systemFont(ofSize: 15, weight: .semibold)
        titleLabel.numberOfLines = 2
        bodyLabel.translatesAutoresizingMaskIntoConstraints = false
        bodyLabel.font = UIFont.systemFont(ofSize: 13, weight: .regular)
        bodyLabel.numberOfLines = 2
        actionLabel.translatesAutoresizingMaskIntoConstraints = false
        actionLabel.font = UIFont.systemFont(ofSize: 15, weight: .semibold)
        actionLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        actionLabel.setContentHuggingPriority(.required, for: .horizontal)
        let text = UIStackView(arrangedSubviews: [titleLabel, bodyLabel])
        text.translatesAutoresizingMaskIntoConstraints = false
        text.axis = .vertical
        text.spacing = 1
        for view in [icon, text, actionLabel] as [UIView] { panel.contentView.addSubview(view) }

        NSLayoutConstraint.activate([
            panel.topAnchor.constraint(equalTo: topAnchor),
            panel.bottomAnchor.constraint(equalTo: bottomAnchor),
            panel.leadingAnchor.constraint(equalTo: leadingAnchor),
            panel.trailingAnchor.constraint(equalTo: trailingAnchor),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 52),
            icon.leadingAnchor.constraint(equalTo: panel.contentView.leadingAnchor, constant: 18),
            icon.centerYAnchor.constraint(equalTo: panel.contentView.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 22),
            text.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 12),
            text.topAnchor.constraint(equalTo: panel.contentView.topAnchor, constant: 10),
            text.bottomAnchor.constraint(equalTo: panel.contentView.bottomAnchor, constant: -10),
            actionLabel.leadingAnchor.constraint(greaterThanOrEqualTo: text.trailingAnchor, constant: 12),
            actionLabel.trailingAnchor.constraint(equalTo: panel.contentView.trailingAnchor, constant: -20),
            actionLabel.centerYAnchor.constraint(equalTo: panel.contentView.centerYAnchor),
        ])

        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(dragged(_:))))
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) se nepoužívá") }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: 26).cgPath
    }

    func show(symbol: String, tint: UIColor, title: String, body: String, action: String? = nil,
              duration: TimeInterval = 4.5, onTap: (() -> Void)?) {
        let theme = Theme.current
        icon.image = UIImage(systemName: symbol)
        icon.tintColor = tint
        titleLabel.text = title
        titleLabel.textColor = theme.foreground
        bodyLabel.text = body
        bodyLabel.textColor = theme.secondaryText
        bodyLabel.isHidden = body.isEmpty
        actionLabel.text = action ?? (onTap == nil ? nil : "Otevřít")
        actionLabel.textColor = theme.accent
        actionLabel.isHidden = actionLabel.text == nil
        accessibilityLabel = body.isEmpty ? title : "\(title). \(body)"
        accessibilityHint = actionLabel.text
        self.onTap = onTap

        hideItem?.cancel()
        superview?.bringSubviewToFront(self)
        if isHidden {
            isHidden = false
            transform = Motion.reduced ? .identity : CGAffineTransform(translationX: 0, y: 28).scaledBy(x: 0.94, y: 0.94)
        }
        Motion.spring(0.5, damping: 0.8, {
            self.alpha = 1
            self.transform = .identity
        })
        UIAccessibility.post(notification: .announcement, argument: accessibilityLabel)
        let item = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.hide() } }
        hideItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: item)
    }

    func hide(toward offset: CGPoint = CGPoint(x: 0, y: 24)) {
        hideItem?.cancel()
        guard !isHidden else { return }
        Motion.spring(0.35, damping: 1, {
            self.alpha = 0
            if !Motion.reduced { self.transform = CGAffineTransform(translationX: offset.x, y: offset.y).scaledBy(x: 0.96, y: 0.96) }
        }, completion: { _ in
            if self.alpha == 0 { self.isHidden = true }
        })
    }

    @objc private func tapped() {
        Haptics.tap()
        onTap?()
        hide()
    }

    @objc private func dragged(_ gesture: UIPanGestureRecognizer) {
        let move = gesture.translation(in: self)
        switch gesture.state {
        case .began:
            hideItem?.cancel()
        case .changed:
            // Nahoru jen s odporem, dolů a do strany volně.
            let y = move.y < 0 ? move.y * 0.2 : move.y
            transform = CGAffineTransform(translationX: move.x, y: y)
            alpha = 1 - min(1, max(abs(move.x) / 220, y / 90)) * 0.7
        case .ended, .cancelled:
            let velocity = gesture.velocity(in: self)
            if move.y > 30 || velocity.y > 500 {
                hide(toward: CGPoint(x: move.x, y: 80))
            } else if abs(move.x) > 90 || abs(velocity.x) > 700 {
                hide(toward: CGPoint(x: move.x > 0 ? 420 : -420, y: move.y))
            } else {
                Motion.spring(0.4, damping: 0.75, {
                    self.transform = .identity
                    self.alpha = 1
                })
                let item = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.hide() } }
                hideItem = item
                DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: item)
            }
        default:
            break
        }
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
