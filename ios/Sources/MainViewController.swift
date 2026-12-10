import PhotosUI
import SwiftTerm
import SwiftUI
import UIKit

/// Celá aplikace: nahoře karty relací, pod nimi terminál vybrané karty, dole lišta nad
/// klávesnicí (nebo skleněný panel, když je klávesnice schovaná).
final class MainViewController: UIViewController, TerminalSessionHost, SessionTabBarDelegate, KeyBarActions,
    DockDelegate, UIGestureRecognizerDelegate, PHPickerViewControllerDelegate {
    private let config: AppConfig?
    private var desktopError: String?
    private var sessions: [TerminalSession] = []
    private var selected = 0
    private let tabBar = SessionTabBar()
    private let container = UIView()
    private let dock = DockView()
    private let reader = AgentReaderView()
    private let modeBar = UIStackView()
    private let agentLabel = UILabel()
    private let modeControl = UISegmentedControl(items: ["Čtení", "Terminál"])
    private let replyButton = UIButton(type: .system)
    private var modeBarHeight: NSLayoutConstraint!
    private weak var readerSession: TerminalSession?

    private let banner = StatusBanner()
    private let toast = ToastView()
    private let scrollButton = RoundGlassButton(symbol: "arrow.down", label: "Na konec výstupu")
    private var keyboardVisible = false
    private var appActive = false
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var didAutoShowKeyboard = false
    private var pinchStart: CGFloat = 13
    private var pinchSize: CGFloat = 13
    private var bannerItem: DispatchWorkItem?
    private weak var photoTarget: TerminalSession?
    private var appliedThemeID = ""
    private let arguments = ProcessInfo.processInfo.arguments
    private var demo: Bool { arguments.contains("-MMDemo") }

    private static let maxSessions = 8

    private var current: TerminalSession? { sessions.indices.contains(selected) ? sessions[selected] : nil }

    init() {
        config = AppConfig.load()
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) se nepoužívá") }

    override var preferredStatusBarStyle: UIStatusBarStyle { Theme.current.statusBarStyle }

    // MARK: Rozvržení

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.current.background

        tabBar.translatesAutoresizingMaskIntoConstraints = false
        tabBar.delegate = self
        container.translatesAutoresizingMaskIntoConstraints = false
        container.clipsToBounds = true
        dock.delegate = self
        for subview in [container, tabBar, modeBar, dock, replyButton, scrollButton, banner, toast] { view.addSubview(subview) }

        setupReader()
        let safe = view.safeAreaLayoutGuide
        let keyboardTop = view.keyboardLayoutGuide.topAnchor
        let containerStretch = container.bottomAnchor.constraint(equalTo: keyboardTop)
        containerStretch.priority = .defaultLow
        let scrollStretch = scrollButton.bottomAnchor.constraint(equalTo: keyboardTop, constant: -12)
        scrollStretch.priority = .defaultLow
        NSLayoutConstraint.activate([
            tabBar.topAnchor.constraint(equalTo: safe.topAnchor),
            tabBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tabBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tabBar.heightAnchor.constraint(equalToConstant: 50),

            modeBar.topAnchor.constraint(equalTo: tabBar.bottomAnchor),
            modeBar.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16),
            modeBar.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -16),
            modeBarHeight,
            container.topAnchor.constraint(equalTo: modeBar.bottomAnchor, constant: 2),
            container.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 6),
            container.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -6),
            container.bottomAnchor.constraint(lessThanOrEqualTo: keyboardTop),
            container.bottomAnchor.constraint(lessThanOrEqualTo: dock.topAnchor, constant: -8),
            containerStretch,

            dock.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            dock.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -4),

            replyButton.centerYAnchor.constraint(equalTo: dock.centerYAnchor),
            replyButton.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16),
            replyButton.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -16),
            replyButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),

            banner.topAnchor.constraint(equalTo: modeBar.bottomAnchor, constant: 6),
            banner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            banner.widthAnchor.constraint(lessThanOrEqualTo: safe.widthAnchor, constant: -40),

            toast.topAnchor.constraint(equalTo: tabBar.bottomAnchor, constant: 6),
            toast.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 12),
            toast.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -12),

            scrollButton.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -16),
            scrollButton.bottomAnchor.constraint(lessThanOrEqualTo: keyboardTop, constant: -12),
            scrollButton.bottomAnchor.constraint(lessThanOrEqualTo: dock.topAnchor, constant: -12),
            scrollStretch,
        ])

        banner.onTap = { [weak self] in self?.current?.connection.reconnectNow() }
        scrollButton.button.addAction(UIAction { [weak self] _ in
            Haptics.tap()
            if self?.current?.readsScreen == true { self?.reader.goToEnd() }
            else { self?.current?.scrollToBottom() }
        }, for: .touchUpInside)

        guard let config else {
            showMissingConfig()
            return
        }
        // Ukázka pro náhledy začíná vždy jednou čistou kartou.
        let stored = demo ? ([SessionRecord(serverID: Connection.makeSessionID())], 0) : SessionStore.load()
        sessions = stored.0.map { makeSession($0, config: config) }
        selected = stored.1
        tabBar.reload(items: sessions.map(tabItem), selected: selected)
        showSelected(animated: false, from: nil, direction: 0)
        setupGestures()

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(keyboardChanged(_:)), name: UIResponder.keyboardWillShowNotification, object: nil)
        center.addObserver(self, selector: #selector(keyboardChanged(_:)), name: UIResponder.keyboardWillHideNotification, object: nil)
        center.addObserver(self, selector: #selector(preferencesChanged), name: Preferences.changed, object: nil)
        Notifier.shared.onOpenSession = { [weak self] id in self?.openSession(serverID: id) }
        appliedThemeID = Theme.current.id
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        applyTheme()
        guard config != nil, !didAutoShowKeyboard else { return }
        didAutoShowKeyboard = true
        if demo {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                MainActor.assumeIsolated { self?.runDemo() }
            }
        } else if Preferences.shared.keyboardOnLaunch && current?.readsScreen != true {
            _ = current?.terminalView.becomeFirstResponder()
        }
    }

    private func makeSession(_ record: SessionRecord, config: AppConfig) -> TerminalSession {
        let session = TerminalSession(record: record, config: config)
        session.host = self
        session.connection.onDesktopSnapshot = { [weak self, weak session] rows, screen in
            guard let self, let session, self.current === session else { return }
            self.desktopError = nil
            if let screen { session.showDesktopScreen(screen) }
            self.syncDesktopTabs(rows)
        }
        session.connection.onDesktopError = { [weak self] message in
            guard let self, self.desktopError != message else { return }
            self.desktopError = message
            self.toast.show(symbol: "exclamationmark.triangle", tint: Theme.pending,
                            title: "Synchronizace iTerm2", body: message, onTap: nil)
        }
        session.keyBar.actions = self
        let terminal = session.terminalView
        terminal.isHidden = true
        container.addSubview(terminal)
        NSLayoutConstraint.activate([
            terminal.topAnchor.constraint(equalTo: container.topAnchor),
            terminal.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            terminal.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            terminal.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        ])
        if appActive { session.resume() }
        return session
    }

    private func syncDesktopTabs(_ rows: [[String: String]]) {
        guard let config = current?.connection.config else { return }
        let counts = Dictionary(grouping: rows, by: { $0["name"] ?? "" }).mapValues(\.count)
        var positions = [String: Int]()
        var ids = Set<String>()
        var added: [TerminalSession] = []
        let existing = Dictionary(uniqueKeysWithValues: sessions.map { ($0.record.serverID, $0) })
        for row in rows {
            guard let id = row["id"], id.hasPrefix("iterm:"), UUID(uuidString: String(id.dropFirst(6))) != nil,
                  let name = row["name"], ids.insert(id).inserted else { continue }
            let tab = existing[id] ?? makeSession(SessionRecord(serverID: id), config: config)
            positions[name, default: 0] += 1
            let title = name.isEmpty ? "iTerm2" : name
            tab.updateDesktopName(counts[name, default: 0] > 1 ? "\(title) · \(positions[name, default: 1])" : title)
            if existing[id] == nil { added.append(tab) }
        }
        let removed = sessions.filter { $0.connection.isDesktop && !ids.contains($0.record.serverID) }
        guard !added.isEmpty || !removed.isEmpty else { tabBar.update(items: sessions.map(tabItem)); return }
        let previous = current
        let hadKeyboard = previous?.terminalView.isFirstResponder == true
        for tab in removed {
            tab.close(killRemote: false)
            tab.terminalView.removeFromSuperview()
        }
        sessions.removeAll { $0.connection.isDesktop && !ids.contains($0.record.serverID) }
        sessions.append(contentsOf: added)
        if sessions.isEmpty { sessions.append(makeSession(SessionRecord(serverID: Connection.makeSessionID()), config: config)) }
        selected = sessions.firstIndex { $0 === previous } ?? min(selected, sessions.count - 1)
        tabBar.reload(items: sessions.map(tabItem), selected: selected)
        showSelected(animated: false, from: nil, direction: 0)
        if hadKeyboard && current?.readsScreen != true { _ = current?.terminalView.becomeFirstResponder() }
    }

    private func setupReader() {
        modeBar.translatesAutoresizingMaskIntoConstraints = false
        modeBar.axis = .horizontal
        modeBar.alignment = .center
        modeBar.spacing = 12
        modeBar.clipsToBounds = true
        modeBarHeight = modeBar.heightAnchor.constraint(equalToConstant: 0)
        agentLabel.font = .preferredFont(forTextStyle: .headline)
        agentLabel.adjustsFontForContentSizeCategory = true
        modeControl.accessibilityLabel = "Zobrazení relace"
        modeControl.setContentHuggingPriority(.required, for: .horizontal)
        modeBar.addArrangedSubview(agentLabel)
        modeBar.addArrangedSubview(modeControl)
        modeControl.addAction(UIAction { [weak self] _ in
            guard let self, let session = self.current else { return }
            session.setReading(self.modeControl.selectedSegmentIndex == 0)
            self.refreshChrome()
        }, for: .valueChanged)

        reader.isHidden = true
        container.addSubview(reader)
        NSLayoutConstraint.activate([
            reader.topAnchor.constraint(equalTo: container.topAnchor),
            reader.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            reader.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            reader.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        ])
        reader.onScroll = { [weak self] aboveEnd in
            if self?.current?.readsScreen == true { self?.scrollButton.setVisible(aboveEnd) }
        }
        replyButton.translatesAutoresizingMaskIntoConstraints = false
        var style = UIButton.Configuration.tinted()
        style.cornerStyle = .capsule
        style.title = "Napsat zprávu"
        style.image = UIImage(systemName: "square.and.pencil")
        style.imagePadding = 8
        replyButton.configuration = style
        replyButton.isHidden = true
        replyButton.addAction(UIAction { [weak self] _ in self?.presentComposer() }, for: .touchUpInside)
    }

    private func updateReader(_ session: TerminalSession) {
        let reading = session.readsScreen
        let wasReading = !reader.isHidden
        if session !== readerSession || wasReading != reading {
            reader.reset()
            readerSession = session
            scrollButton.setVisible(false)
        }
        modeBar.isHidden = !session.hasReadingMode
        modeBarHeight.constant = session.hasReadingMode ? 42 : 0
        let name = session.readingAgent?.rawValue ?? "iTerm2"
        agentLabel.text = name
        modeControl.selectedSegmentIndex = reading ? 0 : 1
        reader.isHidden = !reading
        replyButton.isHidden = !reading
        dock.isHidden = reading
        session.terminalView.accessibilityElementsHidden = reading
        if reading {
            if session.terminalView.isFirstResponder { _ = session.terminalView.resignFirstResponder() }
            container.bringSubviewToFront(reader)
            replyButton.isEnabled = session.connection.isAttached
            reader.show(session.readingText(), agent: session.readingAgent?.rawValue ?? "Výstup")
        } else {
            scrollButton.setVisible(session.isScrolledUp)
        }
    }

    private func openKeyboard() {
        guard let session = current else { return }
        if session.readsScreen { session.setReading(false); refreshChrome() }
        _ = session.terminalView.becomeFirstResponder()
    }

    private func tabItem(_ session: TerminalSession) -> TabItem {
        TabItem(title: session.displayTitle, indicator: session.indicator, attention: session.attention, closable: !session.connection.isDesktop)
    }

    private func showMissingConfig() {
        tabBar.isHidden = true
        dock.isHidden = true
        let message = UILabel()
        message.translatesAutoresizingMaskIntoConstraints = false
        message.numberOfLines = 0
        message.textAlignment = .center
        message.font = UIFont.systemFont(ofSize: 15)
        message.textColor = Theme.current.secondaryText
        message.text = "Aplikace nemá klíč k Macu. Nahraj ji do telefonu znovu příkazem ios/scripts/sign-install.sh ze složky mm-cli."
        view.addSubview(message)
        NSLayoutConstraint.activate([
            message.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            message.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor, constant: 16),
            message.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor, constant: -16),
        ])
    }

    // MARK: Vzhled

    private func applyTheme() {
        let theme = Theme.current
        view.backgroundColor = theme.background
        if let window = view.window {
            window.overrideUserInterfaceStyle = theme.userInterfaceStyle
            window.tintColor = theme.accent
            window.backgroundColor = theme.background
        }
        tabBar.applyTheme()
        dock.applyTheme()
        agentLabel.textColor = theme.foreground
        replyButton.tintColor = theme.accent
        if let current { updateReader(current) }
        setNeedsStatusBarAppearanceUpdate()
    }

    @objc private func preferencesChanged() {
        sessions.forEach { $0.applyAppearance() }
        if let current { updateReader(current) }
        if Theme.current.id != appliedThemeID {
            appliedThemeID = Theme.current.id
            UIView.transition(with: view, duration: 0.3, options: [.transitionCrossDissolve, .allowUserInteraction]) {
                self.applyTheme()
            }
        }
    }

    // MARK: Životní cyklus (volá SceneDelegate)

    func appBecameActive() {
        appActive = true
        endBackgroundTask()
        // Vybraná karta první, ostatní hned po ní.
        current?.connection.watchesDesktop = !demo
        current?.resume()
        sessions.forEach { $0.resume() }
        Notifier.shared.clearBadge()
    }

    func appWillResignActive() {
        appActive = false
        current?.connection.watchesDesktop = false
    }

    /// Na pozadí spojení ještě chvíli drží (dokud iOS dovolí), ať dorazí oznámení o konci práce.
    func appEnteredBackground() {
        appActive = false
        guard backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "MM CLI spojení") { [weak self] in
            MainActor.assumeIsolated { self?.suspendAfterBackground() }
        }
        if backgroundTask == .invalid { suspendAfterBackground() }
    }

    private func suspendAfterBackground() {
        if !appActive { sessions.forEach { $0.suspend() } }
        endBackgroundTask()
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    // MARK: Karty

    private func showSelected(animated: Bool, from previous: TerminalSession?, direction: CGFloat) {
        guard let session = current else { return }
        let keepKeyboard = previous?.terminalView.isFirstResponder ?? false
        for item in sessions {
            item.isVisible = item === session
            item.connection.watchesDesktop = appActive && !demo && item.isVisible
            if item.connection.isDesktop && !item.isVisible && item.connection.state != .idle { item.suspend() }
        }
        if appActive { session.resume() }
        let incoming = session.terminalView
        incoming.isHidden = false
        container.bringSubviewToFront(incoming)

        if animated, let previous, previous !== session {
            let outgoing = previous.terminalView
            let offset = Motion.reduced ? 0 : 40 * direction
            incoming.alpha = 0
            incoming.transform = CGAffineTransform(translationX: offset, y: 0)
            Motion.spring(0.38, damping: 0.9, {
                incoming.alpha = 1
                incoming.transform = .identity
                outgoing.alpha = 0
                outgoing.transform = CGAffineTransform(translationX: -offset * 0.4, y: 0)
            }, completion: { [weak self] _ in
                outgoing.alpha = 1
                outgoing.transform = .identity
                if self?.current !== previous { outgoing.isHidden = true }
            })
        } else {
            for item in sessions where item !== session { item.terminalView.isHidden = true }
            incoming.alpha = 1
            incoming.transform = .identity
        }
        if keepKeyboard && !session.readsScreen { _ = incoming.becomeFirstResponder() }
        tabBar.select(selected, animated: animated)
        refreshChrome()
        save()
    }

    private func select(_ index: Int, animated: Bool = true) {
        guard sessions.indices.contains(index), index != selected else { return }
        let previous = current
        let direction: CGFloat = index > selected ? 1 : -1
        selected = index
        showSelected(animated: animated, from: previous, direction: direction)
    }

    private func select(_ session: TerminalSession?) {
        guard let session, let index = sessions.firstIndex(where: { $0 === session }) else { return }
        select(index)
    }

    private func openSession(serverID: String) {
        guard let index = sessions.firstIndex(where: { $0.record.serverID == serverID }) else { return }
        select(index, animated: false)
    }

    private func addSession(directory: String? = nil, command: String? = nil) {
        guard let config else { return }
        guard sessions.filter({ !$0.connection.isDesktop }).count < MainViewController.maxSessions else {
            Haptics.warning()
            toast.show(symbol: "square.stack.3d.up.slash", tint: Theme.pending, title: "Víc karet nejde",
                       body: "Nejvýš \(MainViewController.maxSessions). Nějakou zavři podržením.", onTap: nil)
            return
        }
        var record = SessionRecord(serverID: Connection.makeSessionID())
        record.cwd = directory
        let session = makeSession(record, config: config)
        session.resume()
        var parts: [String] = []
        if let directory { parts.append("cd \(MainViewController.shellQuote(directory))") }
        if let command { parts.append(command) }
        if !parts.isEmpty { session.runWhenReady(parts.joined(separator: " && ") + "\r") }

        let index = sessions.count
        sessions.append(session)
        tabBar.insert(tabItem(session), at: index)
        select(index)
        save()
    }

    private func requestClose(_ session: TerminalSession) {
        guard !session.connection.isDesktop, sessions.contains(where: { $0 === session }) else { return }
        guard session.isBusy else {
            close(session)
            return
        }
        let what = session.isClaude ? "Claude" : session.runningCommand.map(TerminalSession.commandName) ?? "příkaz"
        let alert = UIAlertController(title: "Zavřít kartu \(session.displayTitle)?",
                                      message: "Běží v ní \(what). Na Macu se ukončí taky.",
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Zrušit", style: .cancel))
        alert.addAction(UIAlertAction(title: "Zavřít", style: .destructive) { [weak self] _ in self?.close(session) })
        present(alert, animated: true)
    }

    private func close(_ session: TerminalSession, killRemote: Bool = true) {
        guard let config, let index = sessions.firstIndex(where: { $0 === session }) else { return }
        let wasCurrent = index == selected
        let hadKeyboard = session.terminalView.isFirstResponder
        sessions.remove(at: index)
        session.close(killRemote: killRemote)
        Haptics.tap()

        if sessions.isEmpty {
            // Vždycky aspoň jedna karta.
            let fresh = makeSession(SessionRecord(serverID: Connection.makeSessionID()), config: config)
            fresh.resume()
            sessions = [fresh]
            selected = 0
            tabBar.reload(items: sessions.map(tabItem), selected: 0)
        } else {
            let newSelection = wasCurrent ? min(index, sessions.count - 1) : (index < selected ? selected - 1 : selected)
            selected = newSelection
            tabBar.remove(at: index, newSelection: newSelection)
        }

        let terminal = session.terminalView
        if wasCurrent {
            showSelected(animated: false, from: nil, direction: 0)
            if hadKeyboard && current?.readsScreen != true { _ = current?.terminalView.becomeFirstResponder() }
            container.bringSubviewToFront(terminal)
        }
        Motion.spring(0.3, damping: 1, {
            terminal.alpha = 0
            if !Motion.reduced { terminal.transform = CGAffineTransform(scaleX: 0.96, y: 0.96) }
        }, completion: { _ in terminal.removeFromSuperview() })
        save()
    }

    private func rename(_ session: TerminalSession) {
        let alert = UIAlertController(title: "Název karty", message: "Prázdný název: automaticky podle složky a příkazu.",
                                      preferredStyle: .alert)
        alert.addTextField { field in
            field.text = session.record.name
            field.placeholder = session.displayTitle
            field.clearButtonMode = .whileEditing
            field.autocapitalizationType = .sentences
        }
        alert.addAction(UIAlertAction(title: "Zrušit", style: .cancel))
        alert.addAction(UIAlertAction(title: "Uložit", style: .default) { [weak alert] _ in
            session.rename(alert?.textFields?.first?.text)
        })
        present(alert, animated: true)
    }

    private func restart(_ session: TerminalSession) {
        let alert = UIAlertController(title: "Restartovat shell?",
                                      message: "Ukončí se, co v kartě běží, a otevře se čistý shell.",
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Zrušit", style: .cancel))
        alert.addAction(UIAlertAction(title: "Restartovat", style: .destructive) { _ in
            session.connection.restartSession()
        })
        present(alert, animated: true)
    }

    private func save() {
        guard !sessions.isEmpty else { return }
        SessionStore.save(sessions.map { $0.record }, selected: selected)
    }

    static func shellQuote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    // MARK: Stav a ovládací prvky

    private func refreshChrome() {
        guard let session = current else { return }
        updateReader(session)
        let state = session.connection.state
        if case .connected = state {
            bannerItem?.cancel()
            bannerItem = nil
            banner.setVisible(false)
            return
        }
        let color: UIColor
        let actionable: Bool
        switch state {
        case .waiting, .paused:
            color = Theme.offline
            actionable = true
        default:
            color = Theme.pending
            actionable = false
        }
        banner.set(text: session.statusLine, color: color, actionable: actionable)
        guard bannerItem == nil else { return }
        // Krátké přepojení (návrat z pozadí) neukazovat.
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.bannerItem = nil
                if let current = self.current, case .connected = current.connection.state { return }
                self.banner.setVisible(true)
            }
        }
        bannerItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: item)
    }

    @objc private func keyboardChanged(_ note: Notification) {
        let visible = note.name == UIResponder.keyboardWillShowNotification && (current?.terminalView.isFirstResponder ?? false)
        guard visible != keyboardVisible else { return }
        keyboardVisible = visible
        let duration = (note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double) ?? 0.25
        dock.isUserInteractionEnabled = !visible
        UIView.animate(withDuration: max(duration, 0.2), delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.dock.alpha = visible ? 0 : 1
            self.dock.transform = visible && !Motion.reduced ? CGAffineTransform(translationX: 0, y: 24).scaledBy(x: 0.9, y: 0.9) : .identity
        }
    }

    // MARK: Gesta

    private func setupGestures() {
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:)))
        pinch.delegate = self
        container.addGestureRecognizer(pinch)
        let directions: [UISwipeGestureRecognizer.Direction] = [.left, .right, .down, .up]
        for direction in directions {
            let swipe = UISwipeGestureRecognizer(target: self, action: #selector(swiped(_:)))
            swipe.direction = direction
            swipe.numberOfTouchesRequired = 2
            swipe.delegate = self
            container.addGestureRecognizer(swipe)
        }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        true
    }

    @objc private func swiped(_ gesture: UISwipeGestureRecognizer) {
        switch gesture.direction {
        case .left:
            if selected < sessions.count - 1 { Haptics.select(); select(selected + 1) } else { Haptics.warning() }
        case .right:
            if selected > 0 { Haptics.select(); select(selected - 1) } else { Haptics.warning() }
        case .down:
            if current?.terminalView.isFirstResponder == true {
                Haptics.tap()
                _ = current?.terminalView.resignFirstResponder()
            }
        case .up:
            if current?.terminalView.isFirstResponder == false {
                Haptics.tap()
                if current?.readsScreen == true { presentComposer() } else { openKeyboard() }
            }
        default:
            break
        }
    }

    @objc private func pinched(_ gesture: UIPinchGestureRecognizer) {
        switch gesture.state {
        case .began:
            pinchStart = CGFloat(Preferences.shared.fontSize)
            pinchSize = pinchStart
        case .changed:
            let raw = (pinchStart * gesture.scale * 2).rounded() / 2
            let size = min(max(raw, CGFloat(Preferences.minFont)), CGFloat(Preferences.maxFont))
            if size != pinchSize {
                pinchSize = size
                current?.previewFont(size: size)
                if size == CGFloat(Preferences.minFont) || size == CGFloat(Preferences.maxFont) { Haptics.select() }
            }
        case .ended, .cancelled:
            if Double(pinchSize) != Preferences.shared.fontSize { Preferences.shared.fontSize = Double(pinchSize) }
        default:
            break
        }
    }

    private func adjustFont(by delta: Double) {
        let prefs = Preferences.shared
        prefs.fontSize = min(max(prefs.fontSize + delta, Preferences.minFont), Preferences.maxFont)
    }

    // MARK: Oznámení

    private func describe(_ event: SessionEvent, in session: TerminalSession) -> (title: String, body: String, symbol: String, tint: UIColor)? {
        let prefs = Preferences.shared
        switch event {
        case .notification(let title, let body):
            return (title.isEmpty ? "Oznámení" : title, body, "bell.fill", Theme.current.accent)
        case .claudeNeedsInput(let message):
            guard prefs.notifyClaude else { return nil }
            return ("Claude čeká na odpověď", message, "asterisk", Theme.attention)
        case .claudeDone(let message):
            guard prefs.notifyClaude else { return nil }
            return ("Claude dokončil práci", message, "checkmark.circle.fill", Theme.online)
        case .claudeFailed(let message):
            guard prefs.notifyClaude else { return nil }
            return ("Claude narazil na chybu", message, "exclamationmark.triangle.fill", Theme.offline)
        case .commandFinished(let command, let code, let duration):
            let name = TerminalSession.commandName(command)
            let detail = MainViewController.format(duration) + (code == 0 ? "" : " · kód \(code)")
            return code == 0
                ? ("Doběhlo: \(name)", detail, "checkmark.circle.fill", Theme.online)
                : ("Skončilo chybou: \(name)", detail, "xmark.octagon.fill", Theme.offline)
        case .bell:
            return ("Zvonek", "", "bell.fill", Theme.current.accent)
        }
    }

    static func format(_ duration: TimeInterval) -> String {
        let seconds = Int(duration.rounded())
        if seconds < 60 { return "\(seconds) s" }
        if seconds < 3600 { return "\(seconds / 60) min \(seconds % 60) s" }
        return "\(seconds / 3600) h \(seconds % 3600 / 60) min"
    }

    // MARK: TerminalSessionHost

    func sessionDidUpdate(_ session: TerminalSession) {
        tabBar.update(items: sessions.map(tabItem))
        if session === current { refreshChrome() }
    }

    func session(_ session: TerminalSession, didEmit event: SessionEvent) {
        guard let info = describe(event, in: session) else { return }
        let place = session.displayTitle
        let body = info.body.isEmpty || info.body == place ? place : "\(place) · \(info.body)"
        let isCurrent = session === current

        if appActive {
            if isCurrent {
                // Na kartu se díváš: stačí jemná odezva.
                switch event {
                case .claudeDone: Haptics.success()
                case .claudeNeedsInput, .claudeFailed: Haptics.warning()
                default: break
                }
                return
            }
            session.markAttention()
            if case .bell = event { return }
            Haptics.success()
            toast.show(symbol: info.symbol, tint: info.tint, title: info.title, body: body) { [weak self, weak session] in
                self?.select(session)
            }
        } else {
            if !isCurrent { session.markAttention() }
            if case .bell = event { return }
            Notifier.shared.post(title: info.title, body: body, sessionID: session.record.serverID)
        }
    }

    func sessionShellEnded(_ session: TerminalSession, code: Int) {
        if sessions.count > 1 {
            // Jako v Terminálu: po `exit` se karta zavře.
            close(session, killRemote: false)
        } else {
            session.connection(session.connection, notice: "relace skončila")
            session.connection.continueWithNewSession()
        }
    }

    func sessionScrollChanged(_ session: TerminalSession) {
        if session === current && !session.readsScreen { scrollButton.setVisible(session.isScrolledUp) }
    }

    func sessionDidConnect(_ session: TerminalSession) {
        let pending = SessionStore.pendingKills
        if !pending.isEmpty {
            session.connection.killRemoteSessions(pending)
            SessionStore.pendingKills = []
        }
        if !demo { Notifier.shared.requestAuthorizationIfNeeded() }
    }

    func sessionRecordChanged(_ session: TerminalSession) {
        save()
    }

    // MARK: SessionTabBarDelegate

    func tabBar(_ bar: SessionTabBar, didSelect index: Int) {
        if index == selected {
            if current?.readsScreen == true { reader.goToEnd() }
            else if current?.isScrolledUp == true { current?.scrollToBottom() }
            return
        }
        select(index)
    }

    func tabBar(_ bar: SessionTabBar, didClose index: Int) {
        guard sessions.indices.contains(index) else { return }
        requestClose(sessions[index])
    }

    func tabBarAddSession(_ bar: SessionTabBar) {
        addSession()
    }

    func tabBarAddMenu(_ bar: SessionTabBar) -> [UIMenuElement] {
        let shell = UIAction(title: "Terminál", image: UIImage(systemName: "terminal")) { [weak self] _ in self?.addSession() }
        let claude = UIAction(title: "Claude", image: UIImage(systemName: "asterisk")) { [weak self] _ in
            self?.addSession(command: "claude")
        }
        let resume = UIAction(title: "Claude: pokračovat v poslední", image: UIImage(systemName: "arrow.uturn.forward")) { [weak self] _ in
            self?.addSession(command: "claude --continue")
        }
        var elements: [UIMenuElement] = [UIMenu(options: .displayInline, children: [shell, claude, resume])]
        let directories = Array(Preferences.shared.recentDirectories.prefix(6))
        if !directories.isEmpty {
            let shellHere = directories.map { directory in
                UIAction(title: TerminalSession.folderName(directory), subtitle: TerminalSession.displayPath(directory),
                         image: UIImage(systemName: "folder")) { [weak self] _ in self?.addSession(directory: directory) }
            }
            let claudeHere = directories.map { directory in
                UIAction(title: TerminalSession.folderName(directory), subtitle: TerminalSession.displayPath(directory),
                         image: UIImage(systemName: "folder")) { [weak self] _ in
                    self?.addSession(directory: directory, command: "claude")
                }
            }
            elements.append(UIMenu(options: .displayInline, children: [
                UIMenu(title: "Claude ve složce", image: UIImage(systemName: "asterisk"), children: claudeHere),
                UIMenu(title: "Terminál ve složce", image: UIImage(systemName: "folder"), children: shellHere),
            ]))
        }
        return elements
    }

    func tabBar(_ bar: SessionTabBar, menuForTabAt index: Int) -> UIMenu? {
        guard sessions.indices.contains(index) else { return nil }
        let session = sessions[index]
        let rename = UIAction(title: "Přejmenovat", image: UIImage(systemName: "pencil")) { [weak self] _ in self?.rename(session) }
        if session.connection.isDesktop {
            return UIMenu(title: "iTerm2 na Macu", children: [rename])
        }
        let duplicate = UIAction(title: "Nová karta ve stejné složce", image: UIImage(systemName: "plus.square.on.square"),
                                 attributes: session.cwd == nil ? .disabled : []) { [weak self] _ in
            self?.addSession(directory: session.cwd)
        }
        let restart = UIAction(title: "Restartovat shell", image: UIImage(systemName: "arrow.counterclockwise")) { [weak self] _ in
            self?.restart(session)
        }
        let close = UIAction(title: "Zavřít kartu", image: UIImage(systemName: "xmark"), attributes: .destructive) { [weak self] _ in
            self?.requestClose(session)
        }
        let title = session.cwd.map(TerminalSession.displayPath) ?? session.statusLine
        return UIMenu(title: title, children: [
            UIMenu(options: .displayInline, children: [rename, duplicate]),
            UIMenu(options: .displayInline, children: [restart, close]),
        ])
    }

    func tabBarMainMenu(_ bar: SessionTabBar) -> [UIMenuElement] {
        let compose = UIAction(title: "Napsat zprávu", image: UIImage(systemName: "square.and.pencil")) { [weak self] _ in
            self?.presentComposer()
        }
        let snippets = UIAction(title: "Příkazy", image: UIImage(systemName: "bolt")) { [weak self] _ in self?.presentSnippets() }
        let photo = UIAction(title: "Poslat fotku na Mac", image: UIImage(systemName: "photo")) { [weak self] _ in
            self?.pickPhotoForTerminal()
        }
        let keyboard = keyboardVisible
            ? UIAction(title: "Skrýt klávesnici", image: UIImage(systemName: "keyboard.chevron.compact.down")) { [weak self] _ in
                _ = self?.current?.terminalView.resignFirstResponder()
            }
            : UIAction(title: "Zobrazit klávesnici", image: UIImage(systemName: "keyboard")) { [weak self] _ in
                self?.openKeyboard()
            }
        let reconnect = UIAction(title: "Znovu připojit", image: UIImage(systemName: "arrow.clockwise")) { [weak self] _ in
            self?.sessions.forEach { $0.connection.reconnectNow() }
        }
        let smaller = UIAction(title: "Menší písmo", image: UIImage(systemName: "textformat.size.smaller")) { [weak self] _ in
            self?.adjustFont(by: -1)
        }
        let larger = UIAction(title: "Větší písmo", image: UIImage(systemName: "textformat.size.larger")) { [weak self] _ in
            self?.adjustFont(by: 1)
        }
        let settings = UIAction(title: "Nastavení", image: UIImage(systemName: "gearshape")) { [weak self] _ in
            self?.presentSettings()
        }
        return [
            UIMenu(title: current?.statusLine ?? "", options: .displayInline, children: [compose, snippets, photo]),
            UIMenu(options: .displayInline, children: [keyboard, reconnect]),
            UIMenu(title: "", options: .displayInline, preferredElementSize: .small, children: [smaller, larger]),
            UIMenu(options: .displayInline, children: [settings]),
        ]
    }

    // MARK: Claude

    private func claudeMenuElements() -> [UIMenuElement] {
        guard let session = current else { return [] }
        let compose = UIAction(title: "Napsat zprávu", image: UIImage(systemName: "square.and.pencil")) { [weak self] _ in
            self?.presentComposer()
        }
        let photo = UIAction(title: "Přiložit fotku", image: UIImage(systemName: "photo")) { [weak self] _ in
            self?.pickPhotoForTerminal()
        }
        let start = UIMenu(title: "Spustit Claude", image: UIImage(systemName: "play"), children: [
            UIAction(title: "Nová konverzace", image: UIImage(systemName: "asterisk")) { _ in session.run("claude") },
            UIAction(title: "Pokračovat v poslední", image: UIImage(systemName: "arrow.uturn.forward")) { _ in
                session.run("claude --continue")
            },
            UIAction(title: "Vybrat starší", image: UIImage(systemName: "clock.arrow.circlepath")) { _ in
                session.run("claude --resume")
            },
        ])
        let control = UIMenu(options: .displayInline, children: [
            UIAction(title: "Přerušit", subtitle: "Esc", image: UIImage(systemName: "stop.circle")) { _ in session.type("\u{1b}") },
            UIAction(title: "Přepnout režim", subtitle: "Shift Tab: plán, automaticky…",
                     image: UIImage(systemName: "arrow.triangle.2.circlepath")) { _ in session.type("\u{1b}[Z") },
            UIAction(title: "Upravit předchozí zprávu", subtitle: "Esc Esc", image: UIImage(systemName: "arrow.uturn.backward")) { _ in
                session.type("\u{1b}")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                    MainActor.assumeIsolated { session.type("\u{1b}") }
                }
            },
        ])
        let answers = UIMenu(title: "Odpovědět volbou", options: .displayInline, preferredElementSize: .small, children: ["1", "2", "3"].map { key in
            UIAction(title: key) { _ in session.type(key) }
        })
        let commands: [(String, String)] = [
            ("/clear", "Nová konverzace"), ("/compact", "Zhustit kontext"), ("/context", "Zaplnění kontextu"),
            ("/model", "Změnit model"), ("/resume", "Starší konverzace"), ("/review", "Kontrola kódu"),
            ("/usage", "Využití limitů"), ("/status", "Stav a nastavení"), ("/help", "Nápověda"),
        ]
        let slash = UIMenu(title: "Příkazy Claude", image: UIImage(systemName: "slash.circle"), children: commands.map { command, detail in
            UIAction(title: command, subtitle: detail) { _ in
                session.type(command)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    MainActor.assumeIsolated { session.type("\r") }
                }
            }
        })
        let top = UIMenu(options: .displayInline, children: [compose, photo])
        if session.isClaude {
            return [top, control, answers, slash]
        }
        return [top, start, slash, control]
    }

    // MARK: KeyBarActions, DockDelegate

    func keyBarHideKeyboard(_ bar: KeyBar) {
        _ = current?.terminalView.resignFirstResponder()
    }

    func keyBarCompose(_ bar: KeyBar) {
        presentComposer()
    }

    func keyBarClaudeMenu(_ bar: KeyBar) -> [UIMenuElement] {
        claudeMenuElements()
    }

    func dockShowKeyboard() {
        openKeyboard()
    }

    func dockCompose() {
        presentComposer()
    }

    func dockSnippets() {
        presentSnippets()
    }

    func dockClaudeMenu() -> [UIMenuElement] {
        claudeMenuElements()
    }

    // MARK: Okna

    private func presentComposer() {
        guard let session = current, presentedViewController == nil else { return }
        let composer = ComposerViewController(targetTitle: session.displayTitle)
        composer.onSend = { [weak session] text, submit in session?.paste(text, submit: submit) }
        composer.uploader = { [weak session] data, name, done in
            guard let session else {
                done(.failure(Connection.UploadError.notConnected))
                return
            }
            session.connection.upload(data, name: name, completion: done)
        }
        present(composer, animated: true)
    }

    private func presentSnippets() {
        guard presentedViewController == nil else { return }
        let view = SnippetsView(onRun: { [weak self] command, run in
            guard let self else { return }
            self.dismiss(animated: true)
            guard let session = self.current else { return }
            if run { session.run(command) } else { session.type(command) }
        }, onDone: { [weak self] in self?.dismiss(animated: true) })
        let host = UIHostingController(rootView: view)
        host.modalPresentationStyle = .pageSheet
        if let sheet = host.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
        }
        present(host, animated: true)
    }

    private func presentSettings() {
        guard let config, presentedViewController == nil else { return }
        let connection = current?.connection
        let route: String
        if case .connected(let host)? = connection?.state {
            route = TerminalSession.route(for: host)
        } else {
            route = "bez spojení"
        }
        let view = SettingsView(macName: config.name, route: route, defaultHosts: config.defaultHosts,
                                currentHosts: connection?.config.hosts ?? config.hosts,
                                onHostsChange: { [weak self] list in self?.sessions.forEach { $0.connection.updateHosts(list) } },
                                onDone: { [weak self] in self?.dismiss(animated: true) })
        let host = UIHostingController(rootView: view)
        host.modalPresentationStyle = .pageSheet
        if let sheet = host.sheetPresentationController {
            sheet.detents = [.large()]
            sheet.prefersGrabberVisible = true
        }
        present(host, animated: true)
    }

    // MARK: Fotka rovnou do terminálu

    private func pickPhotoForTerminal() {
        guard presentedViewController == nil else { return }
        photoTarget = current
        var configuration = PHPickerConfiguration()
        configuration.filter = .images
        configuration.selectionLimit = 4
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = self
        present(picker, animated: true)
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard let session = photoTarget else { return }
        for result in results where result.itemProvider.canLoadObject(ofClass: UIImage.self) {
            result.itemProvider.loadObject(ofClass: UIImage.self) { [weak self, weak session] object, _ in
                let image = object as? UIImage
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self, let session, let data = image.flatMap(ComposerViewController.jpegData) else { return }
                        self.toast.show(symbol: "arrow.up.circle", tint: Theme.current.accent, title: "Nahrávám fotku na Mac",
                                        body: "", onTap: nil)
                        session.connection.upload(data, name: "foto.jpg") { [weak self] result in
                            switch result {
                            case .success(let path):
                                session.paste(path + " ", submit: false)
                                self?.toast.show(symbol: "checkmark.circle.fill", tint: Theme.online, title: "Fotka je na Macu",
                                                 body: TerminalSession.displayPath(path), onTap: nil)
                                Haptics.success()
                            case .failure(let error):
                                self?.toast.show(symbol: "exclamationmark.triangle.fill", tint: Theme.offline,
                                                 title: "Fotka se nenahrála", body: error.localizedDescription, onTap: nil)
                                Haptics.warning()
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: Ukázka (náhledy z GitHub Actions)

    private func runDemo() {
        if arguments.contains("-MMReader") {
            let sample = #"\033[2J\033[3J\033[H\033]7722;cmd;codex\007› Které testy už prošly?\n\n• Ověřil jsem připojení k Macu i obnovení relace po výpadku sítě.\n\n  ⎿ Připojení přes TLS: OK\n  ⎿ Obnovení obrazovky: OK\n\n› Jak zopakuju kontrolu?\n\n• Ve složce projektu spusť tento příkaz:\n\n    ios/Tests/run.sh\n\nVýsledek najdeš na posledním řádku výstupu.\n"#
            addSession(command: "printf " + MainViewController.shellQuote(sample) + "; sleep 900")
            return
        }
        current?.run("cd ~ && ls -la")
        addSession(directory: "/tmp", command: "printf '\\033]2;✳ Oprava přihlášení\\007'; sleep 900")
        addSession(directory: "/usr", command: "ls")
        if arguments.contains("-MMFirst") { select(0, animated: false) } else { select(1, animated: false) }
        if arguments.contains("-MMKeyboard") { _ = current?.terminalView.becomeFirstResponder() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.arguments.contains("-MMToast") {
                    self.toast.show(symbol: "checkmark.circle.fill", tint: Theme.online, title: "Claude dokončil práci",
                                    body: "mm-cli · Upravil 4 soubory, testy prošly.", onTap: nil)
                }
                if self.arguments.contains("-MMSettings") { self.presentSettings() }
                if self.arguments.contains("-MMComposer") { self.presentComposer() }
                if self.arguments.contains("-MMSnippets") { self.presentSnippets() }
            }
        }
    }
}
