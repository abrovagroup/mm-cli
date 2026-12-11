import PhotosUI
import SwiftTerm
import SwiftUI
import UIKit

/// Celá aplikace ve vzhledu Mailu: atmosféra tónu relace, terminál na skle, dole lišta s relací.
/// Nahoře nic není (levý horní roh je rozbitý), jen při výpadku spojení kapsle se stavem.
/// Relace se přepínají tahem po spodní liště nebo od okraje, přehled je v listu zespodu.
final class MainViewController: UIViewController, TerminalSessionHost, KeyBarActions, SessionBarDelegate,
    UIGestureRecognizerDelegate, PHPickerViewControllerDelegate {
    private let config: AppConfig?
    private var desktopError: String?
    private var sessions: [TerminalSession] = []
    private var selected = 0

    private let atmosphere = AtmosphereView()
    private let status = ConnectionStatusView()
    private let pane = PaneView()
    private let container = UIView()
    private let reader = AgentReaderView()
    private let peekReader = AgentReaderView()
    private let bar = SessionBar()
    private let quick = QuickActionsView()
    private let bottomStack = UIStackView()
    private let toast = ToastView()
    private let scrollButton = RoundGlassButton(symbol: "arrow.down", label: "Na konec výstupu")
    private weak var readerSession: TerminalSession?
    private let overview = SessionsModel()
    private var edgePans: [UIScreenEdgePanGestureRecognizer] = []

    // Rozvržení kolem rozbitého rohu (konstanty se počítají v updateZoneLayout).
    private var paneLeading: NSLayoutConstraint!
    private var paneTrailing: NSLayoutConstraint!
    private var statusLeading: NSLayoutConstraint!
    /// Stav spojení vedle rozbitého rohu, nebo (bez rohu, na šířku) nahoře na skle.
    private var statusInBand: [NSLayoutConstraint] = []
    private var statusOnPane: [NSLayoutConstraint] = []
    private var barLeading: NSLayoutConstraint!
    private var barTrailing: NSLayoutConstraint!
    private var zone: CGRect = .zero

    private var keyboardVisible = false
    private var appActive = false
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var didAutoShowKeyboard = false
    private var pinchStart: CGFloat = 13
    private var pinchSize: CGFloat = 13
    private var offlineItem: DispatchWorkItem?
    private var showOffline = false
    private weak var photoTarget: TerminalSession?
    private var appliedThemeID = ""
    private var quickSignature = ""
    private var swipe: SwipeState?
    private let arguments = ProcessInfo.processInfo.arguments
    private var demo: Bool { arguments.contains("-MMDemo") }

    private static let maxSessions = 8

    private var current: TerminalSession? { sessions.indices.contains(selected) ? sessions[selected] : nil }

    /// Rozpracované přepínání relací tahem.
    private struct SwipeState {
        var target: Int?
        var crossed = false
        weak var page: UIView?
        weak var incoming: UIView?
    }

    init() {
        config = AppConfig.load()
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) se nepoužívá") }

    override var preferredStatusBarStyle: UIStatusBarStyle { Theme.current.statusBarStyle }

    // MARK: Rozvržení

    override func viewDidLoad() {
        super.viewDidLoad()
        Theme.systemIsDark = traitCollection.userInterfaceStyle != .light
        atmosphere.translatesAutoresizingMaskIntoConstraints = false
        pane.translatesAutoresizingMaskIntoConstraints = false
        container.translatesAutoresizingMaskIntoConstraints = false
        container.clipsToBounds = true
        pane.addSubview(container)
        pane.content = container
        bar.delegate = self
        bottomStack.translatesAutoresizingMaskIntoConstraints = false
        bottomStack.axis = .vertical
        bottomStack.spacing = 10
        bottomStack.alignment = .fill
        bottomStack.addArrangedSubview(quick)
        bottomStack.addArrangedSubview(bar)
        quick.isHidden = true
        for subview in [atmosphere, pane, bottomStack, scrollButton, status, toast] as [UIView] { view.addSubview(subview) }

        // Tah od okraje displeje: předchozí / další relace, obrazovka jede s prstem.
        for edge: UIRectEdge in [.left, .right] {
            let pan = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(edgePanned(_:)))
            pan.edges = edge
            pan.delegate = self
            view.addGestureRecognizer(pan)
            edgePans.append(pan)
        }
        setupReader()
        let safe = view.safeAreaLayoutGuide
        let keyboardTop = view.keyboardLayoutGuide.topAnchor
        let paneStretch = pane.bottomAnchor.constraint(equalTo: keyboardTop, constant: -6)
        paneStretch.priority = .defaultLow
        let paneTopSafe = pane.topAnchor.constraint(equalTo: safe.topAnchor, constant: 4)
        let toastStretch = toast.bottomAnchor.constraint(equalTo: keyboardTop, constant: -10)
        toastStretch.priority = .defaultLow
        paneLeading = pane.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 8)
        paneTrailing = view.trailingAnchor.constraint(equalTo: pane.trailingAnchor, constant: 8)
        statusLeading = status.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 16)
        statusInBand = [
            status.topAnchor.constraint(equalTo: safe.topAnchor, constant: 10),
            status.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -12),
            statusLeading,
        ]
        statusOnPane = [
            status.topAnchor.constraint(equalTo: pane.topAnchor, constant: 12),
            status.centerXAnchor.constraint(equalTo: pane.centerXAnchor),
            status.widthAnchor.constraint(lessThanOrEqualTo: pane.widthAnchor, constant: -40),
        ]
        barLeading = bottomStack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12)
        barTrailing = view.trailingAnchor.constraint(equalTo: bottomStack.trailingAnchor, constant: 12)

        NSLayoutConstraint.activate([
            atmosphere.topAnchor.constraint(equalTo: view.topAnchor),
            atmosphere.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            atmosphere.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            atmosphere.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            paneLeading, paneTrailing, paneTopSafe,
            pane.bottomAnchor.constraint(lessThanOrEqualTo: keyboardTop, constant: -6),
            pane.bottomAnchor.constraint(lessThanOrEqualTo: bottomStack.topAnchor, constant: -10),
            paneStretch,
            container.topAnchor.constraint(equalTo: pane.topAnchor, constant: 10),
            container.bottomAnchor.constraint(equalTo: pane.bottomAnchor, constant: -6),
            container.leadingAnchor.constraint(equalTo: pane.leadingAnchor, constant: 8),
            container.trailingAnchor.constraint(equalTo: pane.trailingAnchor, constant: -6),

            barLeading, barTrailing,
            bottomStack.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -4),

            toast.leadingAnchor.constraint(equalTo: bottomStack.leadingAnchor),
            toast.trailingAnchor.constraint(equalTo: bottomStack.trailingAnchor),
            toast.bottomAnchor.constraint(lessThanOrEqualTo: keyboardTop, constant: -10),
            toast.bottomAnchor.constraint(lessThanOrEqualTo: bottomStack.topAnchor, constant: -12),
            toastStretch,

            scrollButton.trailingAnchor.constraint(equalTo: pane.trailingAnchor, constant: -12),
            scrollButton.bottomAnchor.constraint(equalTo: pane.bottomAnchor, constant: -12),
        ])

        status.onReconnect = { [weak self] in self?.current?.connection.reconnectNow() }
        scrollButton.button.addAction(UIAction { [weak self] _ in
            Haptics.tap()
            if self?.current?.readsScreen == true { self?.reader.goToEnd() }
            else { self?.current?.scrollToBottom() }
        }, for: .touchUpInside)
        setupOverviewActions()

        guard let config else {
            showMissingConfig()
            return
        }
        // Ukázka pro náhledy začíná vždy jednou čistou relací.
        let stored = demo ? ([SessionRecord(serverID: Connection.makeSessionID(), tone: Tone.ruby.id)], 0) : SessionStore.load()
        sessions = stored.0.map { makeSession($0, config: config) }
        selected = stored.1
        sessions.forEach(assignToneIfNeeded)
        showSelected(animated: false, from: nil, direction: 0)
        setupGestures()

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(keyboardChanged(_:)), name: UIResponder.keyboardWillShowNotification, object: nil)
        center.addObserver(self, selector: #selector(keyboardChanged(_:)), name: UIResponder.keyboardWillHideNotification, object: nil)
        center.addObserver(self, selector: #selector(preferencesChanged), name: Preferences.changed, object: nil)
        Notifier.shared.onOpenSession = { [weak self] id in self?.openSession(serverID: id) }
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _: UITraitCollection) in
            self.systemAppearanceChanged()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        systemAppearanceChanged()
        applyTheme(animated: false)
        guard config != nil, !didAutoShowKeyboard else { return }
        didAutoShowKeyboard = true
        if demo {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                MainActor.assumeIsolated { self?.runDemo() }
            }
            return
        }
        if Preferences.shared.keyboardOnLaunch && current?.readsScreen != true {
            _ = current?.terminalView.becomeFirstResponder()
        }
        showGestureTipIfNeeded()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateZoneLayout()
    }

    /// Rozbitý roh: na výšku sklo s terminálem sahá až nahoru a roh vynechá výřezem (tvar L),
    /// na šířku je terminál vedle rohu. Lišta i stav spojení jsou mimo roh.
    private func updateZoneLayout() {
        let orientation = view.window?.windowScene?.interfaceOrientation ?? .portrait
        let newZone = DeadZone.rect(in: view.bounds.size, orientation: orientation)
        let safe = view.safeAreaInsets
        let landscape = orientation.isLandscape
        var leading = safe.left + 8
        var trailing = safe.right + 8
        var barLeft = safe.left + 12
        var notchCorner = false
        if newZone != .zero {
            if newZone.minY <= 0 && newZone.minX <= 0 && !landscape {
                notchCorner = true
                if statusLeading.constant != newZone.maxX + 12 { statusLeading.constant = newZone.maxX + 12 }
            } else if newZone.minY <= 0 {
                // Vpravo nahoře (na šířku): terminál vedle rohu.
                trailing = max(trailing, view.bounds.width - newZone.minX + 8)
            } else if newZone.minX <= 0 {
                // Vlevo dole (na šířku): terminál i lišta vpravo od rohu.
                leading = max(leading, newZone.maxX + 8)
                barLeft = max(barLeft, newZone.maxX + 12)
            }
        }
        let barRight = safe.right + 12
        var changed = false
        func set(_ constraint: NSLayoutConstraint, _ value: CGFloat) {
            guard constraint.constant != value else { return }
            constraint.constant = value
            changed = true
        }
        set(paneLeading, leading)
        set(paneTrailing, trailing)
        set(barLeading, barLeft)
        set(barTrailing, barRight)
        if statusInBand.first?.isActive != notchCorner {
            NSLayoutConstraint.deactivate(notchCorner ? statusOnPane : statusInBand)
            NSLayoutConstraint.activate(notchCorner ? statusInBand : statusOnPane)
            changed = true
        }
        zone = newZone
        // Výřez se počítá ze skutečné polohy skla, po změně konstant ho nejdřív rozvrhnout.
        if changed { view.layoutIfNeeded() }
        var notch = CGSize.zero
        if notchCorner {
            let frame = pane.frame
            notch = CGSize(width: max(0, newZone.maxX + 8 - frame.minX), height: max(0, newZone.maxY + 8 - frame.minY))
        }
        pane.notch = notch
        let clearance = max(0, notch.height - 10)
        reader.topClearance = clearance
        peekReader.topClearance = clearance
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
        // Tah od okraje má přednost před posouváním terminálu.
        edgePans.forEach { terminal.panGestureRecognizer.require(toFail: $0) }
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

    /// Nová relace dostane tón, který ještě žádná nemá (jako projekty v Mailu).
    private func assignToneIfNeeded(_ session: TerminalSession) {
        guard session.record.tone == nil else { return }
        let used = Set(sessions.compactMap { $0 === session ? nil : $0.record.tone })
        let index = sessions.firstIndex { $0 === session } ?? sessions.count
        let tone = Tone.all.first { !used.contains($0.id) } ?? Tone.all[index % Tone.all.count]
        session.setTone(tone)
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
        guard !added.isEmpty || !removed.isEmpty else { refreshChrome(); return }
        let previous = current
        let hadKeyboard = previous?.terminalView.isFirstResponder == true
        for tab in removed {
            tab.close(killRemote: false)
            tab.terminalView.removeFromSuperview()
        }
        sessions.removeAll { $0.connection.isDesktop && !ids.contains($0.record.serverID) }
        sessions.append(contentsOf: added)
        added.forEach(assignToneIfNeeded)
        if sessions.isEmpty { sessions.append(makeSession(SessionRecord(serverID: Connection.makeSessionID()), config: config)) }
        selected = sessions.firstIndex { $0 === previous } ?? min(selected, sessions.count - 1)
        showSelected(animated: false, from: nil, direction: 0)
        if hadKeyboard && current?.readsScreen != true { _ = current?.terminalView.becomeFirstResponder() }
    }

    private func setupReader() {
        for view in [reader, peekReader] {
            view.isHidden = true
            container.addSubview(view)
            NSLayoutConstraint.activate([
                view.topAnchor.constraint(equalTo: container.topAnchor),
                view.bottomAnchor.constraint(equalTo: container.bottomAnchor),
                view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            ])
        }
        peekReader.isUserInteractionEnabled = false
        edgePans.forEach { reader.panGestureRecognizer.require(toFail: $0) }
        reader.onScroll = { [weak self] aboveEnd in
            if self?.current?.readsScreen == true { self?.scrollButton.setVisible(aboveEnd) }
        }
    }

    private func updateReader(_ session: TerminalSession) {
        let reading = session.readsScreen
        let wasReading = !reader.isHidden
        if session !== readerSession || wasReading != reading {
            reader.reset()
            readerSession = session
            scrollButton.setVisible(false)
        }
        reader.isHidden = !reading
        // Čtení je průhledné (leží na skle), terminál pod ním musí zmizet.
        if session.isVisible && swipe == nil { session.terminalView.isHidden = reading }
        session.terminalView.accessibilityElementsHidden = reading
        if reading {
            if session.terminalView.isFirstResponder { _ = session.terminalView.resignFirstResponder() }
            container.bringSubviewToFront(reader)
            reader.show(session.readingText(), agent: session.readingAgent?.rawValue ?? "Výstup", tone: session.tone)
        } else {
            scrollButton.setVisible(session.isScrolledUp)
        }
    }

    private func openKeyboard() {
        guard let session = current else { return }
        if session.readsScreen {
            session.setReading(false)
            refreshChrome()
        }
        _ = session.terminalView.becomeFirstResponder()
    }

    private func showMissingConfig() {
        bottomStack.isHidden = true
        let message = UILabel()
        message.translatesAutoresizingMaskIntoConstraints = false
        message.numberOfLines = 0
        message.textAlignment = .center
        message.font = UIFont.systemFont(ofSize: 16)
        message.textColor = Theme.current.secondaryText
        message.text = "Aplikace nemá klíč k Macu. Nahraj ji do telefonu znovu příkazem ios/scripts/sign-install.sh ze složky mm-cli."
        pane.addSubview(message)
        NSLayoutConstraint.activate([
            message.centerYAnchor.constraint(equalTo: pane.centerYAnchor),
            message.leadingAnchor.constraint(equalTo: pane.leadingAnchor, constant: 24),
            message.trailingAnchor.constraint(equalTo: pane.trailingAnchor, constant: -24),
        ])
        applyTheme(animated: false)
    }

    // MARK: Vzhled

    private func systemAppearanceChanged() {
        let style = view.window?.windowScene?.traitCollection.userInterfaceStyle ?? traitCollection.userInterfaceStyle
        let dark = style != .light
        guard dark != Theme.systemIsDark else { return }
        Theme.systemIsDark = dark
        if Preferences.shared.appearance == "system" { preferencesChanged() }
    }

    private func applyTheme(animated: Bool) {
        Theme.activeTone = current?.tone ?? .ruby
        let theme = Theme.current
        if let window = view.window {
            window.overrideUserInterfaceStyle = Preferences.shared.appearance == "system" ? .unspecified : theme.userInterfaceStyle
            window.tintColor = theme.accent
            window.backgroundColor = UIColor(hex: theme.tone.atmosphere(dark: theme.isDark).base)
        }
        atmosphere.set(tone: theme.tone, dark: theme.isDark, animated: animated)
        pane.applyTheme(theme)
        bar.applyTheme()
        scrollButton.button.tintColor = theme.foreground
        appliedThemeID = theme.id
        refreshChrome()
        setNeedsStatusBarAppearanceUpdate()
    }

    @objc private func preferencesChanged() {
        sessions.forEach { $0.applyAppearance() }
        view.setNeedsLayout()
        Theme.activeTone = current?.tone ?? .ruby
        if Theme.current.id != appliedThemeID {
            applyTheme(animated: true)
        } else if let current {
            updateReader(current)
        }
    }

    // MARK: Životní cyklus (volá SceneDelegate)

    func appBecameActive() {
        appActive = true
        endBackgroundTask()
        // Vybraná relace první, ostatní hned po ní.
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

    // MARK: Relace

    private func showSelected(animated: Bool, from previous: TerminalSession?, direction: CGFloat) {
        guard let session = current else { return }
        let keepKeyboard = previous?.terminalView.isFirstResponder ?? false
        // Odjíždějící obrazovka: čtení se vyfotí (sdílí ho obě relace), terminál jede sám.
        var outgoing: UIView?
        if animated, let previous, previous !== session {
            if previous.readsScreen && !reader.isHidden, let snapshot = reader.snapshotView(afterScreenUpdates: false) {
                snapshot.frame = reader.frame
                container.addSubview(snapshot)
                outgoing = snapshot
            } else {
                outgoing = previous.terminalView
            }
        }
        for item in sessions {
            item.isVisible = item === session
            item.connection.watchesDesktop = appActive && !demo && item.isVisible
            if item.connection.isDesktop && !item.isVisible && item.connection.state != .idle { item.suspend() }
        }
        if appActive { session.resume() }
        for item in sessions where item !== session && item.terminalView !== outgoing {
            item.terminalView.isHidden = true
            item.terminalView.transform = .identity
        }
        let terminal = session.terminalView
        terminal.isHidden = false
        terminal.alpha = 1
        terminal.transform = .identity
        container.bringSubviewToFront(terminal)
        if Theme.activeTone != session.tone || Theme.current.id != appliedThemeID {
            applyTheme(animated: animated || previous != nil)
        } else {
            refreshChrome()
        }
        let incoming: UIView = session.readsScreen ? reader : terminal

        if let outgoing, let previous {
            container.bringSubviewToFront(outgoing)
            container.bringSubviewToFront(incoming)
            let offset = Motion.reduced ? 0 : container.bounds.width * 0.35 * direction
            incoming.alpha = 0
            incoming.transform = CGAffineTransform(translationX: offset, y: 0)
            Motion.spring(0.42, damping: 0.9, {
                incoming.alpha = 1
                incoming.transform = .identity
                outgoing.alpha = 0
                outgoing.transform = CGAffineTransform(translationX: -offset * 0.5, y: 0)
            }, completion: { [weak self] _ in
                outgoing.alpha = 1
                outgoing.transform = .identity
                if outgoing !== previous.terminalView { outgoing.removeFromSuperview() }
                if self?.current !== previous { previous.terminalView.isHidden = true }
            })
        }
        if keepKeyboard && !session.readsScreen { _ = terminal.becomeFirstResponder() }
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
            toast.show(symbol: "square.stack.3d.up.slash", tint: Theme.pending, title: "Víc relací nejde",
                       body: "Nejvýš \(MainViewController.maxSessions). Nějakou zavři v přehledu tahem doleva.", onTap: nil)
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
        assignToneIfNeeded(session)
        Haptics.tap()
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
        let alert = UIAlertController(title: "Zavřít relaci \(session.displayTitle)?",
                                      message: "Běží v ní \(what). Na Macu se ukončí taky.",
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Zrušit", style: .cancel))
        alert.addAction(UIAlertAction(title: "Zavřít", style: .destructive) { [weak self] _ in self?.close(session) })
        topPresenter.present(alert, animated: true)
    }

    private func close(_ session: TerminalSession, killRemote: Bool = true) {
        guard let config, let index = sessions.firstIndex(where: { $0 === session }) else { return }
        let wasCurrent = index == selected
        let hadKeyboard = session.terminalView.isFirstResponder
        sessions.remove(at: index)
        session.close(killRemote: killRemote)
        Haptics.tap()

        if sessions.isEmpty {
            // Vždycky aspoň jedna relace.
            let fresh = makeSession(SessionRecord(serverID: Connection.makeSessionID()), config: config)
            fresh.resume()
            sessions = [fresh]
            assignToneIfNeeded(fresh)
            selected = 0
        } else {
            selected = wasCurrent ? min(index, sessions.count - 1) : (index < selected ? selected - 1 : selected)
        }

        let terminal = session.terminalView
        if wasCurrent {
            showSelected(animated: false, from: nil, direction: 0)
            if hadKeyboard && current?.readsScreen != true { _ = current?.terminalView.becomeFirstResponder() }
            container.bringSubviewToFront(terminal)
            Motion.spring(0.3, damping: 1, {
                terminal.alpha = 0
                if !Motion.reduced { terminal.transform = CGAffineTransform(scaleX: 0.96, y: 0.96) }
            }, completion: { _ in terminal.removeFromSuperview() })
        } else {
            terminal.removeFromSuperview()
            refreshChrome()
        }
        save()
    }

    private func moveSessions(from source: IndexSet, to destination: Int) {
        let previous = current
        sessions.move(fromOffsets: source, toOffset: destination)
        selected = sessions.firstIndex { $0 === previous } ?? 0
        Haptics.select()
        refreshChrome()
        save()
    }

    private func rename(_ session: TerminalSession) {
        let alert = UIAlertController(title: "Název relace", message: "Prázdný název: automaticky podle složky a příkazu.",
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
        topPresenter.present(alert, animated: true)
    }

    private func restart(_ session: TerminalSession) {
        let alert = UIAlertController(title: "Restartovat shell?",
                                      message: "Ukončí se, co v relaci běží, a otevře se čistý shell.",
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Zrušit", style: .cancel))
        alert.addAction(UIAlertAction(title: "Restartovat", style: .destructive) { _ in
            session.connection.restartSession()
        })
        topPresenter.present(alert, animated: true)
    }

    private func save() {
        guard !sessions.isEmpty else { return }
        SessionStore.save(sessions.map { $0.record }, selected: selected)
    }

    static func shellQuote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private var topPresenter: UIViewController {
        var top: UIViewController = self
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        return top
    }

    // MARK: Popis relací

    func item(for session: TerminalSession) -> SessionItem {
        let agent = session.readingAgent
        let symbol: String?
        if session.isClaude || agent == .claude {
            symbol = "asterisk"
        } else if agent == .codex {
            symbol = "chevron.left.forwardslash.chevron.right"
        } else if session.connection.isDesktop {
            symbol = "macwindow"
        } else if session.displayTitle == "~" {
            symbol = "house.fill"
        } else {
            symbol = nil
        }
        return SessionItem(id: session.record.serverID, title: session.displayTitle, subtitle: subtitle(for: session),
                           tone: session.tone, indicator: session.indicator, attention: session.attention,
                           closable: !session.connection.isDesktop, symbol: symbol)
    }

    private func subtitle(for session: TerminalSession) -> String {
        var place = session.cwd.map(TerminalSession.displayPath) ?? (session.connection.isDesktop ? "iTerm2 na Macu" : "")
        if place == session.displayTitle || place == "~" && session.displayTitle == "~" { place = "" }
        let status: String?
        switch session.indicator {
        case .offline: status = "bez spojení"
        case .connecting: status = "připojuji…"
        case .claudeWorking: status = "Claude pracuje"
        case .claudeWaiting: status = "čeká na odpověď"
        case .running: status = session.runningCommand.map { "běží \(TerminalSession.commandName($0))" }
        case .claudeIdle: status = session.attention ? "hotovo" : nil
        case .idle: status = session.attention ? "nové" : nil
        }
        return [place, status].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    // MARK: Stav a ovládací prvky

    private func refreshChrome() {
        guard let session = current else { return }
        updateReader(session)
        bar.configure(item(for: session), index: selected, count: sessions.count,
                      hasReadingMode: session.hasReadingMode, reading: session.readsScreen)
        refreshStatus(session)
        refreshQuickActions(session)
        if presentedViewController != nil { refreshOverview() }
    }

    /// Stav spojení nahoře jen tehdy, když vybraná relace není připojená, a to až po chvíli
    /// (krátké přepojení po návratu z pozadí se nehlásí).
    private func refreshStatus(_ session: TerminalSession) {
        switch session.connection.state {
        case .connected:
            offlineItem?.cancel()
            offlineItem = nil
            showOffline = false
            status.setVisible(false)
            return
        case .waiting(let reason), .paused(let reason):
            status.set(text: reason, color: Theme.offline, actionable: true)
        case .idle, .connecting:
            status.set(text: "Připojuji k \(session.connection.config.name)…", color: Theme.pending, actionable: false)
        }
        if showOffline {
            status.setVisible(true)
            return
        }
        guard offlineItem == nil else { return }
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.offlineItem = nil
                self.showOffline = true
                if let current = self.current { self.refreshStatus(current) }
            }
        }
        offlineItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: item)
    }

    /// Kapsle nad lištou podle toho, co Claude dělá.
    private func refreshQuickActions(_ session: TerminalSession) {
        var actions: [QuickActionsView.Action] = []
        let indicator = session.indicator
        switch indicator {
        case .claudeWaiting:
            actions = ["1", "2", "3"].map { key in
                QuickActionsView.Action(title: key, symbol: nil, prominent: false) { [weak session] in session?.type(key) }
            }
            actions.append(QuickActionsView.Action(title: "Esc", symbol: nil, prominent: false) { [weak session] in
                session?.type("\u{1b}")
            })
            if session.readsScreen {
                actions.append(QuickActionsView.Action(title: "Volby", symbol: "keyboard", prominent: false) { [weak self] in
                    self?.openKeyboard()
                })
            }
        case .claudeWorking:
            actions = [QuickActionsView.Action(title: "Přerušit", symbol: "stop.fill", prominent: false) { [weak session] in
                session?.type("\u{1b}")
            }]
        default:
            break
        }
        let signature = "\(session.record.serverID)-\(indicator)-\(session.readsScreen)"
        guard signature != quickSignature else { return }
        quickSignature = signature
        let hide = actions.isEmpty
        if !hide { quick.set(actions) }
        guard quick.isHidden != hide else { return }
        Motion.spring(0.4, damping: 0.86, {
            self.quick.isHidden = hide
            self.quick.alpha = hide ? 0 : 1
            self.view.layoutIfNeeded()
        })
    }

    @objc private func keyboardChanged(_ note: Notification) {
        let visible = note.name == UIResponder.keyboardWillShowNotification && (current?.terminalView.isFirstResponder ?? false)
        guard visible != keyboardVisible else { return }
        keyboardVisible = visible
        let duration = (note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double) ?? 0.25
        bottomStack.isUserInteractionEnabled = !visible
        UIView.animate(withDuration: max(duration, 0.2), delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.bottomStack.alpha = visible ? 0 : 1
            self.bottomStack.transform = visible && !Motion.reduced ? CGAffineTransform(translationX: 0, y: 24).scaledBy(x: 0.94, y: 0.94) : .identity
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
        !(gestureRecognizer is UIScreenEdgePanGestureRecognizer)
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer is UIScreenEdgePanGestureRecognizer else { return true }
        // Ne v rozbitém rohu a ne, když je otevřené jiné okno.
        let point = gestureRecognizer.location(in: view)
        return presentedViewController == nil && !zone.contains(point) && sessions.count > 1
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

    @objc private func edgePanned(_ gesture: UIScreenEdgePanGestureRecognizer) {
        handleSwitchPan(gesture)
    }

    /// Přepínání relací tahem: současná obrazovka jede s prstem, sousední přijíždí z boku,
    /// atmosféra se průběžně prolíná do tónu sousední relace. Po puštění se dokončí, nebo vrátí.
    private func handleSwitchPan(_ gesture: UIPanGestureRecognizer) {
        let width = container.bounds.width + 28
        let dx = gesture.translation(in: view).x
        switch gesture.state {
        case .began:
            let page: UIView = current?.readsScreen == true ? reader : (current?.terminalView ?? container)
            swipe = SwipeState(target: nil, crossed: false, page: page, incoming: nil)
        case .changed:
            guard var state = swipe else { return }
            let direction = dx < 0 ? 1 : -1
            let target = selected + direction
            let valid = sessions.indices.contains(target) && dx != 0
            if state.target != (valid ? target : nil) {
                hidePeek(state)
                state.incoming = nil
                state.target = valid ? target : nil
                if valid { state.incoming = preparePeek(sessions[target]) }
            }
            let offset = valid ? dx : dx * 0.25
            state.page?.transform = CGAffineTransform(translationX: offset, y: 0)
            if let incoming = state.incoming {
                incoming.transform = CGAffineTransform(translationX: offset + CGFloat(direction) * width, y: 0)
            }
            let progress = min(1, abs(dx) / width)
            atmosphere.preview(valid ? sessions[target].tone : nil, progress: progress)
            bar.pillContentView.transform = CGAffineTransform(translationX: offset * 0.18, y: 0)
            bar.pillContentView.alpha = 1 - progress * 0.6
            let crossed = valid && abs(dx) > width * 0.33
            if crossed != state.crossed {
                state.crossed = crossed
                if crossed { Haptics.threshold() }
            }
            swipe = state
        case .ended, .cancelled, .failed:
            guard let state = swipe else { return }
            swipe = nil
            let velocity = gesture.velocity(in: view).x
            let flung = abs(velocity) > 650 && (velocity < 0) == (dx < 0)
            let commit = gesture.state == .ended && state.target != nil && (state.crossed || flung)
            let direction: CGFloat = dx < 0 ? 1 : -1
            let page = state.page
            let incoming = state.incoming
            if commit, let target = state.target {
                let remaining = width - abs(dx)
                let speed = remaining > 0 ? min(abs(velocity) / remaining, 8) : 0
                Motion.spring(0.36, damping: 0.92, velocity: speed, {
                    page?.transform = CGAffineTransform(translationX: -direction * width, y: 0)
                    incoming?.transform = .identity
                    self.bar.pillContentView.alpha = 0
                }, completion: { [weak self] _ in
                    guard let self else { return }
                    page?.transform = .identity
                    self.hidePeek(state)
                    // Mezitím mohla relace zmizet (iTerm2 zavřel panel).
                    guard self.sessions.indices.contains(target) else {
                        self.showSelected(animated: false, from: nil, direction: 0)
                        return
                    }
                    let previous = self.current
                    self.selected = target
                    Haptics.select()
                    self.showSelected(animated: false, from: previous, direction: direction)
                    self.bar.pillContentView.transform = CGAffineTransform(translationX: direction * 24, y: 0)
                    Motion.spring(0.4, damping: 0.85, {
                        self.bar.pillContentView.transform = .identity
                        self.bar.pillContentView.alpha = 1
                    })
                })
            } else {
                if state.target == nil && abs(dx) > 40 { Haptics.warning() }
                atmosphere.cancelPreview()
                Motion.spring(0.45, damping: 0.82, {
                    page?.transform = .identity
                    incoming?.transform = CGAffineTransform(translationX: direction * width, y: 0)
                    self.bar.pillContentView.transform = .identity
                    self.bar.pillContentView.alpha = 1
                }, completion: { [weak self] _ in self?.hidePeek(state) })
            }
        default:
            break
        }
    }

    /// Sousední relace, která při tahu přijíždí z boku: čtení, nebo terminál.
    private func preparePeek(_ session: TerminalSession) -> UIView {
        if session.readsScreen {
            peekReader.reset()
            peekReader.show(session.readingText(), agent: session.readingAgent?.rawValue ?? "Výstup", tone: session.tone)
            peekReader.isHidden = false
            container.bringSubviewToFront(peekReader)
            return peekReader
        }
        let terminal = session.terminalView
        terminal.isHidden = false
        terminal.alpha = 1
        container.bringSubviewToFront(terminal)
        return terminal
    }

    private func hidePeek(_ state: SwipeState) {
        guard let incoming = state.incoming else { return }
        incoming.transform = .identity
        if incoming === peekReader {
            peekReader.isHidden = true
        } else if let index = state.target, sessions.indices.contains(index), index != selected {
            incoming.isHidden = true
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

    private func showGestureTipIfNeeded(force: Bool = false) {
        let prefs = Preferences.shared
        guard force || prefs.tipsShown < 3, sessions.count > 0 else { return }
        prefs.tipsShown += 1
        DispatchQueue.main.asyncAfter(deadline: .now() + (force ? 0 : 1.5)) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.presentedViewController == nil else { return }
                self.toast.show(symbol: "hand.draw", tint: Theme.current.accent,
                                title: "Tip: relace přepínáš tahem po liště",
                                body: "Nahoru přehled, podržením nabídka.", action: "Gesta", duration: 8) { [weak self] in
                    self?.presentGestures()
                }
            }
        }
    }

    // MARK: Oznámení

    private func describe(_ event: SessionEvent, in session: TerminalSession) -> (title: String, body: String, symbol: String, tint: UIColor)? {
        let prefs = Preferences.shared
        switch event {
        case .notification(let title, let body):
            return (title.isEmpty ? "Oznámení" : title, body, "bell.fill", session.tone.accent(dark: Theme.isDark))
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
            return ("Zvonek", "", "bell.fill", session.tone.accent(dark: Theme.isDark))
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
        if session === current { refreshChrome() } else if presentedViewController != nil { refreshOverview() }
    }

    func session(_ session: TerminalSession, didEmit event: SessionEvent) {
        guard let info = describe(event, in: session) else { return }
        let place = session.displayTitle
        let body = info.body.isEmpty || info.body == place ? place : "\(place) · \(info.body)"
        let isCurrent = session === current

        if appActive {
            if isCurrent {
                // Na relaci se díváš: stačí jemná odezva.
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
            toast.show(symbol: info.symbol, tint: info.tint, title: info.title, body: body, action: "Přepnout") { [weak self, weak session] in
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
            // Jako v Terminálu: po `exit` se relace zavře.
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
        if session === current && session.tone != Theme.activeTone { applyTheme(animated: true) }
    }

    // MARK: SessionBarDelegate

    func sessionBarShowKeyboard() {
        openKeyboard()
    }

    func sessionBarSetReading(_ reading: Bool) {
        guard let session = current else { return }
        session.setReading(reading)
        refreshChrome()
        if !reading { _ = session.terminalView.becomeFirstResponder() }
    }

    func sessionBarCompose() {
        presentComposer()
    }

    func sessionBarActionsMenu() -> [UIMenuElement] {
        actionsMenuElements()
    }

    func sessionBarOpenOverview() {
        presentOverview()
    }

    func sessionBarSessionMenu() -> UIMenu? {
        sessionMenu(for: current)
    }

    func sessionBarSwitchPan(_ gesture: UIPanGestureRecognizer) {
        handleSwitchPan(gesture)
    }

    func sessionBarStep(_ delta: Int) {
        let target = selected + delta
        guard sessions.indices.contains(target) else { return }
        select(target)
        UIAccessibility.post(notification: .announcement, argument: current?.displayTitle)
    }

    // MARK: Nabídky

    /// Nabídka relace (podržení spodní lišty).
    private func sessionMenu(for session: TerminalSession?) -> UIMenu? {
        guard let session else { return nil }
        let rename = UIAction(title: "Přejmenovat", image: UIImage(systemName: "pencil")) { [weak self] _ in self?.rename(session) }
        let tones = UIMenu(title: "Barva", image: UIImage(systemName: "paintpalette"), children: Tone.all.map { tone in
            UIAction(title: tone.name, state: tone == session.tone ? .on : .off) { _ in
                Haptics.select()
                session.setTone(tone)
            }
        })
        let overview = UIAction(title: "Všechny relace", image: UIImage(systemName: "square.stack")) { [weak self] _ in
            self?.presentOverview()
        }
        if session.connection.isDesktop {
            return UIMenu(title: "iTerm2 na Macu", children: [
                UIMenu(options: .displayInline, children: [rename, tones]),
                UIMenu(options: .displayInline, children: [overview]),
            ])
        }
        let duplicate = UIAction(title: "Nová relace ve stejné složce", image: UIImage(systemName: "plus.square.on.square"),
                                 attributes: session.cwd == nil ? .disabled : []) { [weak self] _ in
            self?.addSession(directory: session.cwd)
        }
        let restart = UIAction(title: "Restartovat shell", image: UIImage(systemName: "arrow.counterclockwise")) { [weak self] _ in
            self?.restart(session)
        }
        let close = UIAction(title: "Zavřít relaci", image: UIImage(systemName: "xmark"), attributes: .destructive) { [weak self] _ in
            self?.requestClose(session)
        }
        let title = session.cwd.map(TerminalSession.displayPath) ?? session.statusLine
        return UIMenu(title: title, children: [
            UIMenu(options: .displayInline, children: [rename, tones, duplicate]),
            UIMenu(options: .displayInline, children: [overview]),
            UIMenu(options: .displayInline, children: [restart, close]),
        ])
    }

    /// Akce (podržení Napsat, ✳ na liště kláves): zpráva, fotka, příkazy a Claude.
    private func actionsMenuElements() -> [UIMenuElement] {
        guard let session = current else { return [] }
        let compose = UIAction(title: "Napsat zprávu", image: UIImage(systemName: "square.and.pencil")) { [weak self] _ in
            self?.presentComposer()
        }
        let photo = UIAction(title: "Poslat fotku na Mac", image: UIImage(systemName: "photo")) { [weak self] _ in
            self?.pickPhotoForTerminal()
        }
        let snippets = UIAction(title: "Příkazy", image: UIImage(systemName: "bolt")) { [weak self] _ in self?.presentSnippets() }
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
        let smaller = UIAction(title: "Menší písmo", image: UIImage(systemName: "textformat.size.smaller")) { [weak self] _ in
            self?.adjustFont(by: -1)
        }
        let larger = UIAction(title: "Větší písmo", image: UIImage(systemName: "textformat.size.larger")) { [weak self] _ in
            self?.adjustFont(by: 1)
        }
        let reconnect = UIAction(title: "Znovu připojit", image: UIImage(systemName: "arrow.clockwise")) { [weak self] _ in
            self?.sessions.forEach { $0.connection.reconnectNow() }
        }
        let settings = UIAction(title: "Nastavení", image: UIImage(systemName: "gearshape")) { [weak self] _ in
            self?.presentSettings()
        }
        let top = UIMenu(options: .displayInline, children: [compose, photo, snippets])
        let claude: [UIMenuElement] = session.isClaude ? [control, slash] : [start, slash]
        return [
            top,
            UIMenu(title: session.isClaude ? "Claude" : "", options: .displayInline, children: claude),
            UIMenu(options: .displayInline, preferredElementSize: .small, children: [smaller, larger]),
            UIMenu(options: .displayInline, children: [reconnect, settings]),
        ]
    }

    // MARK: KeyBarActions

    func keyBarHideKeyboard(_ bar: KeyBar) {
        _ = current?.terminalView.resignFirstResponder()
    }

    func keyBarCompose(_ bar: KeyBar) {
        presentComposer()
    }

    func keyBarClaudeMenu(_ bar: KeyBar) -> [UIMenuElement] {
        actionsMenuElements()
    }

    // MARK: Přehled relací

    private func setupOverviewActions() {
        var actions = SessionsModel.Actions()
        actions.select = { [weak self] id in
            guard let self, let index = self.sessions.firstIndex(where: { $0.record.serverID == id }) else { return }
            self.dismiss(animated: true)
            if index != self.selected { Haptics.select() }
            self.select(index)
        }
        actions.close = { [weak self] id in
            guard let self, let session = self.sessions.first(where: { $0.record.serverID == id }) else { return }
            self.requestClose(session)
            self.refreshOverview()
        }
        actions.rename = { [weak self] id, name in
            self?.sessions.first { $0.record.serverID == id }?.rename(name)
            self?.refreshOverview()
        }
        actions.setTone = { [weak self] id, tone in
            Haptics.select()
            self?.sessions.first { $0.record.serverID == id }?.setTone(tone)
            self?.refreshOverview()
        }
        actions.duplicate = { [weak self] id in
            guard let self, let session = self.sessions.first(where: { $0.record.serverID == id }) else { return }
            self.dismiss(animated: true)
            self.addSession(directory: session.cwd)
        }
        actions.restart = { [weak self] id in
            guard let self, let session = self.sessions.first(where: { $0.record.serverID == id }) else { return }
            self.restart(session)
        }
        actions.move = { [weak self] source, destination in
            self?.moveSessions(from: source, to: destination)
        }
        actions.newSession = { [weak self] directory, command in
            self?.dismiss(animated: true)
            self?.addSession(directory: directory, command: command)
        }
        actions.snippets = { [weak self] in
            self?.dismiss(animated: true) { self?.presentSnippets() }
        }
        actions.settings = { [weak self] in
            self?.dismiss(animated: true) { self?.presentSettings() }
        }
        actions.gestures = { [weak self] in
            self?.dismiss(animated: true) { self?.presentGestures() }
        }
        actions.reconnect = { [weak self] in
            self?.sessions.forEach { $0.connection.reconnectNow() }
        }
        overview.actions = actions
    }

    private func refreshOverview() {
        overview.items = sessions.map(item)
        overview.currentID = current?.record.serverID ?? ""
        overview.names = Dictionary(uniqueKeysWithValues: sessions.map { ($0.record.serverID, $0.record.name ?? "") })
        overview.canDuplicate = Set(sessions.filter { $0.cwd != nil }.map(\.record.serverID))
        overview.recentDirectories = Preferences.shared.recentDirectories
        let count = sessions.count
        let noun = count == 1 ? "relace" : (count < 5 ? "relace" : "relací")
        let route: String
        if case .connected(let host)? = current?.connection.state { route = TerminalSession.route(for: host) } else { route = "bez spojení" }
        overview.macLine = "\(config?.name ?? "Mac") · \(route) · \(count) \(noun)"
    }

    private func presentOverview() {
        guard config != nil, presentedViewController == nil else { return }
        if current?.terminalView.isFirstResponder == true { _ = current?.terminalView.resignFirstResponder() }
        refreshOverview()
        let host = ProtectedHostingController(rootView: SessionsView(model: overview))
        host.view.backgroundColor = .clear
        presentSheet(host, medium: true)
    }

    private func presentGestures() {
        guard presentedViewController == nil else { return }
        let host = ProtectedHostingController(rootView: GesturesView(onDone: { [weak self] in self?.dismiss(animated: true) }))
        host.view.backgroundColor = .clear
        presentSheet(host, medium: true)
    }

    /// List zespodu, nikdy ne přes rozbitý roh.
    private func presentSheet(_ controller: UIViewController, medium: Bool) {
        controller.modalPresentationStyle = .pageSheet
        if let sheet = controller.sheetPresentationController {
            DeadZone.applyDetents(to: sheet, in: view, medium: medium)
            sheet.prefersGrabberVisible = true
            sheet.preferredCornerRadius = 30
            sheet.prefersScrollingExpandsWhenScrolledToEdge = true
        }
        controller.overrideUserInterfaceStyle = Theme.current.userInterfaceStyle
        controller.view.tintColor = Theme.current.accent
        present(controller, animated: true)
    }

    // MARK: Okna

    private func presentComposer() {
        guard let session = current, presentedViewController == nil else { return }
        let composer = ComposerViewController(targetTitle: session.displayTitle, tone: session.tone)
        composer.onSend = { [weak session] text, submit in session?.paste(text, submit: submit) }
        composer.uploader = { [weak session] data, name, done in
            guard let session else {
                done(.failure(Connection.UploadError.notConnected))
                return
            }
            session.connection.upload(data, name: name, completion: done)
        }
        presentSheet(composer, medium: false)
        // S klávesnicí iOS list roztáhne až nahoru, táhlo by pak bylo v rozbitém rohu.
        composer.sheetPresentationController?.prefersGrabberVisible = false
    }

    private func presentSnippets() {
        guard presentedViewController == nil else { return }
        let view = SnippetsView(onRun: { [weak self] command, run in
            guard let self else { return }
            self.dismiss(animated: true)
            guard let session = self.current else { return }
            if run { session.run(command) } else { session.type(command) }
        }, onDone: { [weak self] in self?.dismiss(animated: true) })
        let host = ProtectedHostingController(rootView: view)
        host.view.backgroundColor = .clear
        presentSheet(host, medium: true)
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
        let session = current
        let view = SettingsView(macName: config.name, route: route, defaultHosts: config.defaultHosts,
                                currentHosts: connection?.config.hosts ?? config.hosts,
                                sessionTitle: session?.displayTitle ?? "", sessionTone: session?.tone ?? .ruby,
                                onToneChange: { tone in session?.setTone(tone) },
                                onHostsChange: { [weak self] list in self?.sessions.forEach { $0.connection.updateHosts(list) } },
                                onEditDeadZone: { [weak self] in self?.presentDeadZoneEditor() },
                                onGestures: { [weak self] in
                                    self?.dismiss(animated: true) { self?.presentGestures() }
                                },
                                onDone: { [weak self] in self?.dismiss(animated: true) })
        let host = ProtectedHostingController(rootView: view)
        host.view.backgroundColor = .clear
        presentSheet(host, medium: false)
    }

    private func presentDeadZoneEditor() {
        let editor = DeadZoneEditorViewController()
        editor.modalPresentationStyle = .fullScreen
        editor.onDone = { [weak self] in self?.view.setNeedsLayout() }
        topPresenter.present(editor, animated: true)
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
        if let sheet = picker.sheetPresentationController { DeadZone.applyDetents(to: sheet, in: view, medium: true) }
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
                                    body: "mm-cli · Upravil 4 soubory, testy prošly.", action: "Přepnout", onTap: {})
                }
                if self.arguments.contains("-MMTip") { self.showGestureTipIfNeeded(force: true) }
                if self.arguments.contains("-MMSessions") { self.presentOverview() }
                if self.arguments.contains("-MMSettings") { self.presentSettings() }
                if self.arguments.contains("-MMComposer") { self.presentComposer() }
                if self.arguments.contains("-MMSnippets") { self.presentSnippets() }
                if self.arguments.contains("-MMGestures") { self.presentGestures() }
                if self.arguments.contains("-MMDeadZone") { self.presentDeadZoneEditor() }
            }
        }
    }
}

/// Sklo pod terminálem: tónovaná plocha s jemným odleskem okraje (jako panely v Mailu).
/// Na výšku sahá až nahoru a rozbitý roh vynechá výřezem (tvar L), terminál pod výřezem
/// se nevykreslí.
final class PaneView: UIView {
    /// Výřez vlevo nahoře v bodech skla (šířka od levého okraje, výška od horního), nebo nic.
    var notch: CGSize = .zero { didSet { if notch != oldValue { setNeedsLayout() } } }
    /// Obsah (terminál a čtení), který se ořízne stejným tvarem.
    weak var content: UIView?

    private let fill = CAShapeLayer()
    private let rim = CAGradientLayer()
    private let rimMask = CAShapeLayer()
    private let contentMask = CAShapeLayer()
    private static let radius: CGFloat = 26

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.35
        layer.shadowRadius = 30
        layer.shadowOffset = CGSize(width: 0, height: 18)
        layer.insertSublayer(fill, at: 0)
        rim.startPoint = CGPoint(x: 0.1, y: 0)
        rim.endPoint = CGPoint(x: 0.9, y: 1)
        rim.locations = [0, 0.3, 0.72, 1]
        rim.zPosition = 10
        rimMask.fillColor = UIColor.clear.cgColor
        rimMask.strokeColor = UIColor.black.cgColor
        rimMask.lineWidth = 1
        rim.mask = rimMask
        layer.addSublayer(rim)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) se nepoužívá") }

    func applyTheme(_ theme: TerminalTheme) {
        backgroundColor = .clear
        fill.fillColor = theme.paneTint.cgColor
        rim.colors = [theme.rimHighlight.cgColor, UIColor.clear.cgColor, UIColor.clear.cgColor, theme.rimLow.cgColor]
        layer.shadowOpacity = theme.isDark ? 0.4 : 0.12
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let shape = PaneView.shape(in: bounds, notch: notch, radius: PaneView.radius, inner: 18)
        fill.frame = bounds
        fill.path = shape
        rim.frame = bounds
        rimMask.path = PaneView.shape(in: bounds.insetBy(dx: 0.5, dy: 0.5),
                                      notch: notch == .zero ? .zero : CGSize(width: notch.width - 0.5, height: notch.height - 0.5),
                                      radius: PaneView.radius - 0.5, inner: 18.5)
        layer.shadowPath = shape
        if let content {
            let frame = content.frame
            if notch == .zero {
                content.layer.mask = nil
            } else {
                // Výřez pro obsah o kousek větší, ať text nelepí na hranu skla.
                let local = CGSize(width: notch.width - frame.minX + 6, height: notch.height - frame.minY + 6)
                contentMask.frame = content.bounds
                contentMask.path = PaneView.shape(in: content.bounds, notch: local, radius: 18, inner: 12)
                content.layer.mask = contentMask
            }
        }
        CATransaction.commit()
    }

    /// Zaoblený obdélník, případně s výřezem vlevo nahoře (zaoblené i vnitřní rohy).
    static func shape(in rect: CGRect, notch: CGSize, radius: CGFloat, inner: CGFloat) -> CGPath {
        guard notch.width > 0, notch.height > 0, notch.width < rect.width - 2 * radius,
              notch.height < rect.height - 2 * radius else {
            return UIBezierPath(roundedRect: rect, cornerRadius: radius).cgPath
        }
        let nx = rect.minX + notch.width
        let ny = rect.minY + notch.height
        let points = [
            CGPoint(x: nx, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY),
            CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.minX, y: ny), CGPoint(x: nx, y: ny),
        ]
        let radii = [min(radius, notch.height / 2), radius, radius, radius, min(radius, notch.width / 2), min(inner, notch.height / 2)]
        let path = CGMutablePath()
        path.move(to: CGPoint(x: nx, y: (rect.minY + ny) / 2))
        for index in points.indices {
            path.addArc(tangent1End: points[index], tangent2End: points[(index + 1) % points.count], radius: radii[index])
        }
        path.closeSubpath()
        return path
    }
}
