import SwiftTerm
import UIKit

/// Celá aplikace: terminál přes celou obrazovku, nad ním úzký pruh se stavem spojení a nabídkou.
final class TerminalViewController: UIViewController, TerminalViewDelegate, ConnectionDelegate {
    private var connection: Connection?
    private var terminalView: TerminalView!
    private let header = UIView()
    private let statusDot = UIView()
    private let statusLabel = UILabel()
    private let menuButton = UIButton(type: .system)
    private var fontSize: CGFloat
    private var pinchBaseSize: CGFloat = 13
    private var didShowKeyboard = false

    private static let fontKey = "fontSize"
    private static let minFont: CGFloat = 8
    private static let maxFont: CGFloat = 28

    init() {
        let saved = UserDefaults.standard.double(forKey: TerminalViewController.fontKey)
        fontSize = saved > 0 ? CGFloat(saved) : 13
        super.init(nibName: nil, bundle: nil)
        if let config = AppConfig.load() {
            connection = Connection(config: config)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) se nepoužívá") }

    override var prefersStatusBarHidden: Bool { true }
    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    // MARK: Rozvržení

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.background
        overrideUserInterfaceStyle = .dark

        let terminal = TerminalView(frame: view.bounds, font: Theme.terminalFont(size: fontSize))
        terminal.translatesAutoresizingMaskIntoConstraints = false
        terminal.terminalDelegate = self
        terminal.nativeBackgroundColor = Theme.background
        terminal.nativeForegroundColor = Theme.foreground
        terminal.caretColor = Theme.caret
        terminal.selectedTextBackgroundColor = Theme.selection
        terminal.installColors(Theme.ansi)
        terminal.keyboardAppearance = .dark
        terminal.optionAsMetaKey = true
        terminal.backgroundColor = Theme.background
        view.addSubview(terminal)
        terminalView = terminal
        terminal.addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:))))

        header.translatesAutoresizingMaskIntoConstraints = false
        header.backgroundColor = Theme.background
        view.addSubview(header)

        statusDot.translatesAutoresizingMaskIntoConstraints = false
        statusDot.layer.cornerRadius = 3.5
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.font = UIFont.systemFont(ofSize: 13, weight: .semibold)
        statusLabel.textColor = Theme.muted
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.isUserInteractionEnabled = true
        statusLabel.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(statusTapped)))
        header.addSubview(statusDot)
        header.addSubview(statusLabel)

        menuButton.translatesAutoresizingMaskIntoConstraints = false
        menuButton.setImage(UIImage(systemName: "ellipsis.circle",
                                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .regular)),
                            for: .normal)
        menuButton.tintColor = Theme.muted
        menuButton.showsMenuAsPrimaryAction = true
        menuButton.menu = makeMenu()
        menuButton.accessibilityLabel = "Nabídka"
        header.addSubview(menuButton)

        let safe = view.safeAreaLayoutGuide
        let headerToSafeArea = header.bottomAnchor.constraint(equalTo: safe.topAnchor)
        headerToSafeArea.priority = .defaultHigh
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: view.topAnchor),
            header.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            headerToSafeArea,
            header.heightAnchor.constraint(greaterThanOrEqualToConstant: 34),

            statusDot.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 20),
            statusDot.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            statusDot.widthAnchor.constraint(equalToConstant: 7),
            statusDot.heightAnchor.constraint(equalToConstant: 7),
            statusLabel.leadingAnchor.constraint(equalTo: statusDot.trailingAnchor, constant: 8),
            statusLabel.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: menuButton.leadingAnchor, constant: -12),

            menuButton.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -8),
            menuButton.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            menuButton.widthAnchor.constraint(equalToConstant: 44),
            menuButton.heightAnchor.constraint(equalToConstant: 34),

            terminal.topAnchor.constraint(equalTo: header.bottomAnchor),
            terminal.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 4),
            terminal.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -4),
            terminal.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
        ])

        if let connection {
            connection.delegate = self
            show(state: connection.state)
        } else {
            showMissingConfig()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if !didShowKeyboard && connection != nil {
            didShowKeyboard = true
            _ = terminalView.becomeFirstResponder()
        }
    }

    private func showMissingConfig() {
        statusDot.backgroundColor = Theme.offline
        statusLabel.text = "Chybí nastavení připojení"
        let message = UILabel()
        message.translatesAutoresizingMaskIntoConstraints = false
        message.numberOfLines = 0
        message.textAlignment = .center
        message.font = UIFont.systemFont(ofSize: 15)
        message.textColor = Theme.muted
        message.text = "Aplikace nemá klíč k Macu. Nahraj ji do telefonu znovu příkazem ios/scripts/sign-install.sh ze složky mm-cli."
        view.addSubview(message)
        NSLayoutConstraint.activate([
            message.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            message.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor, constant: 16),
            message.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor, constant: -16),
        ])
    }

    // MARK: Životní cyklus (volá SceneDelegate)

    func appBecameActive() {
        connection?.resume()
    }

    func appEnteredBackground() {
        connection?.suspend()
    }

    // MARK: Stav spojení

    private func show(state: Connection.State) {
        guard let connection else { return }
        let name = connection.config.name
        switch state {
        case .idle, .connecting:
            statusDot.backgroundColor = Theme.pending
            statusLabel.text = "Připojuji k \(name)…"
        case .connected(let host):
            statusDot.backgroundColor = Theme.online
            statusLabel.text = "\(name) · \(TerminalViewController.route(for: host))"
        case .waiting(let reason):
            statusDot.backgroundColor = Theme.offline
            statusLabel.text = reason
        case .paused(let reason):
            statusDot.backgroundColor = Theme.offline
            statusLabel.text = "\(reason) · klepni pro připojení"
        }
    }

    private static func route(for host: String) -> String {
        if host.hasPrefix("100.") || host.hasSuffix(".ts.net") || host.hasPrefix("fd7a:") { return "Tailscale" }
        return "místní síť"
    }

    @objc private func statusTapped() {
        guard let connection else { return }
        switch connection.state {
        case .connected: break
        default: connection.reconnectNow()
        }
    }

    // MARK: Nabídka

    private func makeMenu() -> UIMenu {
        let reconnect = UIAction(title: "Znovu připojit", image: UIImage(systemName: "arrow.clockwise")) { [weak self] _ in
            self?.connection?.reconnectNow()
        }
        let newSession = UIAction(title: "Nová relace", image: UIImage(systemName: "plus.rectangle")) { [weak self] _ in
            self?.confirmNewSession()
        }
        let hideKeyboard = UIAction(title: "Skrýt klávesnici", image: UIImage(systemName: "keyboard.chevron.compact.down")) { [weak self] _ in
            _ = self?.terminalView.resignFirstResponder()
        }
        let larger = UIAction(title: "Větší písmo", image: UIImage(systemName: "textformat.size.larger")) { [weak self] _ in
            guard let self else { return }
            self.setFontSize(self.fontSize + 1)
        }
        let smaller = UIAction(title: "Menší písmo", image: UIImage(systemName: "textformat.size.smaller")) { [weak self] _ in
            guard let self else { return }
            self.setFontSize(self.fontSize - 1)
        }
        let hosts = UIAction(title: "Adresy Macu…", image: UIImage(systemName: "network")) { [weak self] _ in
            self?.editHosts()
        }
        return UIMenu(children: [
            UIMenu(options: .displayInline, children: [reconnect, newSession, hideKeyboard]),
            UIMenu(options: .displayInline, children: [larger, smaller]),
            UIMenu(options: .displayInline, children: [hosts]),
        ])
    }

    private func confirmNewSession() {
        let alert = UIAlertController(title: "Nová relace",
                                      message: "Shell na Macu se ukončí i s tím, co v něm právě běží, a otevře se nový.",
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Zrušit", style: .cancel))
        alert.addAction(UIAlertAction(title: "Ukončit a otevřít nový", style: .destructive) { [weak self] _ in
            self?.connection?.restartSession()
        })
        present(alert, animated: true)
    }

    private func editHosts() {
        guard let connection else { return }
        let alert = UIAlertController(title: "Adresy Macu",
                                      message: "Zkouší se všechny najednou, použije se první, která odpoví. Odděl čárkou.",
                                      preferredStyle: .alert)
        alert.addTextField { field in
            field.text = connection.config.hosts.joined(separator: ", ")
            field.autocapitalizationType = .none
            field.autocorrectionType = .no
            field.keyboardType = .URL
            field.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: "Zrušit", style: .cancel))
        alert.addAction(UIAlertAction(title: "Výchozí", style: .default) { [weak self] _ in
            self?.connection?.updateHosts([])
        })
        alert.addAction(UIAlertAction(title: "Uložit", style: .default) { [weak self, weak alert] _ in
            let text = alert?.textFields?.first?.text ?? ""
            let list = text.split(whereSeparator: { $0 == "," || $0 == " " || $0 == "\n" }).map(String.init)
            self?.connection?.updateHosts(list)
        })
        present(alert, animated: true)
    }

    // MARK: Písmo

    private func setFontSize(_ size: CGFloat) {
        let clamped = min(max(size, TerminalViewController.minFont), TerminalViewController.maxFont)
        guard clamped != fontSize else { return }
        fontSize = clamped
        terminalView.font = Theme.terminalFont(size: clamped)
        UserDefaults.standard.set(Double(clamped), forKey: TerminalViewController.fontKey)
    }

    @objc private func pinched(_ gesture: UIPinchGestureRecognizer) {
        switch gesture.state {
        case .began:
            pinchBaseSize = fontSize
        case .changed:
            let target = (pinchBaseSize * gesture.scale * 2).rounded() / 2
            if abs(target - fontSize) >= 0.5 { setFontSize(target) }
        default:
            break
        }
    }

    // MARK: ConnectionDelegate

    func connection(_ connection: Connection, didChange state: Connection.State) {
        show(state: state)
    }

    func connection(_ connection: Connection, didReceive data: Data) {
        terminalView.feed(byteArray: [UInt8](data)[...])
    }

    func connectionShouldReset(_ connection: Connection) {
        // Úplný reset, smazat i historii nad obrazovkou; obsah pak přijde znovu ze serveru.
        terminalView.feed(text: "\u{1b}c\u{1b}[3J\u{1b}[H\u{1b}[2J")
    }

    func connection(_ connection: Connection, notice: String) {
        terminalView.feed(text: "\r\n\u{1b}[2m[\(notice)]\u{1b}[0m\r\n")
    }

    // MARK: TerminalViewDelegate

    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        connection?.send(data)
    }

    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        connection?.resize(cols: newCols, rows: newRows)
    }

    func setTerminalTitle(source: TerminalView, title: String) {}

    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}

    func scrolled(source: TerminalView, position: Double) {}

    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}

    func requestOpenLink(source: TerminalView, request: TerminalLinkRequest) {
        guard let url = URL(string: request.link), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else { return }
        UIApplication.shared.open(url)
    }

    func bell(source: TerminalView) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    func clipboardCopy(source: TerminalView, content: Data) {
        UIPasteboard.general.string = String(decoding: content, as: UTF8.self)
    }
}
