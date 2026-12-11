import SwiftTerm
import UIKit

/// Co se v kartě stalo a může stát za oznámení.
enum SessionEvent {
    case notification(title: String, body: String)
    case claudeNeedsInput(message: String)
    case claudeDone(message: String)
    case claudeFailed(message: String)
    case commandFinished(command: String, code: Int, duration: TimeInterval)
    case bell
}

/// Tečka nebo ikona u karty.
enum TabIndicator: Equatable {
    case offline, connecting, idle, running, claudeWorking, claudeWaiting, claudeIdle
}

@MainActor
protocol TerminalSessionHost: AnyObject {
    func sessionDidUpdate(_ session: TerminalSession)
    func session(_ session: TerminalSession, didEmit event: SessionEvent)
    func sessionShellEnded(_ session: TerminalSession, code: Int)
    func sessionScrollChanged(_ session: TerminalSession)
    func sessionDidConnect(_ session: TerminalSession)
    func sessionRecordChanged(_ session: TerminalSession)
}

/// Jedna karta: terminál, jeho spojení s Macem a co o něm víme (složka, běžící příkaz, stav Clauda).
///
/// Složku a příkaz hlásí shell na Macu sekvencemi OSC 7722 (integrace v MM CLI Serveru), stav
/// Clauda hlásí sám Claude Code sekvencemi OSC 7501 (pracuje, čeká na odpověď, hotovo).
@MainActor
final class TerminalSession: NSObject, TerminalViewDelegate, @preconcurrency ConnectionDelegate {
    let terminalView: TerminalView
    let connection: Connection
    let keyBar: KeyBar
    weak var host: TerminalSessionHost?

    private(set) var record: SessionRecord
    private(set) var attention = false
    private(set) var terminalTitle: String?
    private(set) var runningCommand: String?
    private(set) var commandStart: Date?
    private(set) var claudeState: TerminalProgramStatusState?
    private(set) var claudeMessage: String?
    private(set) var isScrolledUp = false

    /// Složka, ve které shell naposledy ukázal výzvu.
    var cwd: String? { record.cwd }

    var isVisible = false {
        didSet {
            if isVisible && attention {
                attention = false
                scheduleUpdate()
            }
        }
    }

    private var lastDesktopScreen: String?
    private var desktopAgent: AgentScreen.Agent?
    private var readerUpdateScheduled = false
    private var nativeReaderText: String?

    var readingAgent: AgentScreen.Agent? {
        if connection.isDesktop { return desktopAgent }
        if isClaude { return .claude }
        if runningCommand.map(TerminalSession.commandName) == "codex" { return .codex }
        return nil
    }

    var hasReadingMode: Bool { connection.isDesktop || readingAgent != nil }
    var readsScreen: Bool { hasReadingMode && (record.prefersReading ?? (readingAgent != nil)) }

    func setReading(_ enabled: Bool) {
        record.prefersReading = enabled
        nativeReaderText = nil
        host?.sessionRecordChanged(self)
    }

    func readingText() -> String {
        if connection.isDesktop { return lastDesktopScreen ?? "" }
        if let nativeReaderText { return nativeReaderText }
        let rows = terminalView.terminalContentSnapshot(region: .history(maximumScrollbackRows: 100))?.rows ?? []
        var text = ""
        for row in rows {
            if !row.isWrapped && !text.isEmpty { text += "\n" }
            text += row.text
        }
        nativeReaderText = text
        return text
    }
    private var oscObservation: TerminalOscObservation?
    private var lastBell = Date.distantPast
    private var updateScheduled = false
    private var appliedFontSize: CGFloat = 0
    private var appliedThemeID = ""
    private var appliedCursor = ""
    private var startupInput: String?
    private var startupFallback: DispatchWorkItem?
    private var shellReady = false

    init(record: SessionRecord, config: AppConfig) {
        self.record = record
        let size = CGFloat(Preferences.shared.fontSize)
        terminalView = TerminalView(frame: CGRect(x: 0, y: 0, width: 390, height: 640), font: Theme.terminalFont(size: size))
        connection = Connection(config: config, sessionID: record.serverID)
        keyBar = KeyBar()
        super.init()
        appliedFontSize = size
        terminalView.translatesAutoresizingMaskIntoConstraints = false
        terminalView.terminalDelegate = self
        terminalView.optionAsMetaKey = true
        terminalView.inputAccessoryView = keyBar
        keyBar.terminal = terminalView
        connection.delegate = self
        applyAppearance(force: true)

        oscObservation = terminalView.observeOscEvents(codes: [7722]) { [weak self] event in
            let payload = event.payload
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.handleShellReport(payload) }
            }
        }
    }

    // MARK: Popis karty

    var displayTitle: String {
        if let name = record.name, !name.isEmpty { return name }
        let busy = runningCommand != nil || claudeState != nil
        if busy, let title = terminalTitle, !title.isEmpty { return title }
        if let command = runningCommand { return TerminalSession.commandName(command) }
        if let cwd = record.cwd { return TerminalSession.folderName(cwd) }
        return record.lastTitle ?? "Terminál"
    }

    var isClaude: Bool {
        claudeState != nil || runningCommand.map { TerminalSession.commandName($0) == "claude" } ?? false
    }

    /// Je potřeba se ptát před zavřením: něco běží.
    var isBusy: Bool { runningCommand != nil || claudeState == .working || claudeState == .blocked }

    var indicator: TabIndicator {
        if connection.isDesktop && !isVisible { return .idle }
        switch connection.state {
        case .connected:
            break
        case .connecting, .idle:
            return .connecting
        case .waiting, .paused:
            return .offline
        }
        if let claudeState {
            switch claudeState {
            case .working: return .claudeWorking
            case .blocked: return .claudeWaiting
            default: return .claudeIdle
            }
        }
        if isClaude { return .claudeIdle }
        return runningCommand == nil ? .idle : .running
    }

    var statusLine: String {
        switch connection.state {
        case .idle, .connecting: return "Připojuji k \(connection.config.name)…"
        case .connected(let host): return "\(connection.config.name) · \(TerminalSession.route(for: host))"
        case .waiting(let reason): return reason
        case .paused(let reason): return reason
        }
    }

    static func route(for host: String) -> String {
        if host.hasPrefix("100.") || host.hasSuffix(".ts.net") || host.hasPrefix("fd7a:") { return "Tailscale" }
        return "místní síť"
    }

    static func commandName(_ command: String) -> String {
        let words = command.split(separator: " ").map(String.init)
        // Přeskočit proměnné prostředí a sudo/exec na začátku.
        let skip: Set<String> = ["sudo", "exec", "time", "nohup", "env"]
        let name = words.first { !$0.contains("=") && !skip.contains($0) } ?? words.first ?? command
        return (name as NSString).lastPathComponent
    }

    static func folderName(_ path: String) -> String {
        if path == "/" { return "/" }
        if path.hasPrefix("/Users/"), path.split(separator: "/").count == 2 { return "~" }
        return (path as NSString).lastPathComponent
    }

    /// Cesta pro zobrazení: domovská složka jako ~.
    static func displayPath(_ path: String) -> String {
        let parts = path.split(separator: "/", omittingEmptySubsequences: true)
        if path.hasPrefix("/Users/"), parts.count >= 2 {
            let rest = parts.dropFirst(2).joined(separator: "/")
            return rest.isEmpty ? "~" : "~/" + rest
        }
        return path
    }

    // MARK: Ovládání

    func resume() {
        if !connection.isDesktop || isVisible { connection.resume() }
    }

    func updateDesktopName(_ name: String) {
        record.lastTitle = name
    }

    func showDesktopScreen(_ screen: String) {
        guard screen != lastDesktopScreen else { return }
        lastDesktopScreen = screen
        desktopAgent = AgentScreen.identify(title: record.lastTitle, screen: screen)
        // Omit empty cells at the right edge of a wide Mac screen before reflow.
        let lines = screen.components(separatedBy: .newlines).map { line in
            String(String(line.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })
                .reversed().drop(while: { $0 == " " }).reversed())
        }
        let text = lines.joined(separator: "\r\n").trimmingCharacters(in: .newlines)
        terminalView.feed(text: "\u{1b}[3J\u{1b}[H\u{1b}[2J" + text)
        scheduleUpdate()
    }
    func suspend() { connection.suspend() }

    /// Napíše text do terminálu, jako by ho uživatel psal.
    func type(_ text: String) {
        connection.send(text: text)
    }

    /// Spustí příkaz v shellu.
    func run(_ command: String) {
        connection.send(text: command + "\r")
    }

    /// Vloží text jako schránku (u Clauda a shellu se zachovají nové řádky), případně i odešle.
    func paste(_ text: String, submit: Bool) {
        terminalView.pasteText(text)
        if submit {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
                MainActor.assumeIsolated { self?.connection.send(text: "\r") }
            }
        }
    }

    func rename(_ name: String?) {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        record.name = (trimmed?.isEmpty ?? true) ? nil : trimmed
        host?.sessionRecordChanged(self)
        scheduleUpdate()
    }

    func markAttention() {
        guard !isVisible, !attention else { return }
        attention = true
        scheduleUpdate()
    }

    func scrollToBottom() {
        terminalView.scroll(toPosition: 1)
        isScrolledUp = false
        host?.sessionScrollChanged(self)
    }

    /// Příkaz pro novou kartu: pošle se, až je shell připravený (první hlášení složky),
    /// u shellu bez integrace chvíli po připojení.
    func runWhenReady(_ text: String) {
        startupInput = text
        if shellReady { flushStartupInput() }
    }

    private func flushStartupInput() {
        startupFallback?.cancel()
        startupFallback = nil
        guard let text = startupInput else { return }
        startupInput = nil
        connection.send(text: text)
    }

    /// Karta se zavírá. Když shell nejde ukončit hned (bez spojení), ukončí ho později jiná karta.
    func close(killRemote: Bool = true) {
        oscObservation = nil
        startupFallback?.cancel()
        let delivered = connection.close(killRemote: killRemote)
        if killRemote && !connection.isDesktop && !delivered {
            var pending = SessionStore.pendingKills
            pending.append(record.serverID)
            SessionStore.pendingKills = pending
        }
    }

    /// Barva relace (dlaždice, tlačítka, kurzor, atmosféra).
    var tone: Tone { Tone.with(id: record.tone) }

    func setTone(_ tone: Tone) {
        guard record.tone != tone.id else { return }
        record.tone = tone.id
        applyAppearance()
        host?.sessionRecordChanged(self)
        scheduleUpdate()
    }

    func applyAppearance(force: Bool = false) {
        let theme = Theme.palette(for: tone)
        let prefs = Preferences.shared
        let size = CGFloat(prefs.fontSize)
        if force || abs(size - appliedFontSize) > 0.01 {
            appliedFontSize = size
            terminalView.font = Theme.terminalFont(size: size)
        }
        if force || theme.id != appliedThemeID {
            appliedThemeID = theme.id
            // Terminál je průhledný a leží na skle. Podklad má téměř nulovou průhlednost, aby inverzní
            // text (bloky výběru, kurzor) dostal správnou neprůhlednou barvu podkladu.
            terminalView.nativeBackgroundColor = theme.background.withAlphaComponent(0.01)
            terminalView.nativeForegroundColor = theme.foreground
            terminalView.caretColor = theme.caret
            terminalView.caretTextColor = theme.background
            terminalView.selectedTextBackgroundColor = theme.selection
            terminalView.installColors(theme.ansi)
            terminalView.backgroundColor = .clear
            terminalView.isOpaque = false
            terminalView.indicatorStyle = theme.isDark ? .white : .black
            if terminalView.keyboardAppearance != theme.keyboardAppearance {
                terminalView.keyboardAppearance = theme.keyboardAppearance
                if terminalView.isFirstResponder { terminalView.reloadInputViews() }
            }
        }
        let cursor = "\(prefs.cursorShape)-\(prefs.cursorBlinks)"
        if force || cursor != appliedCursor {
            appliedCursor = cursor
            terminalView.setCursorStyle(prefs.cursorStyle)
        }
        keyBar.applyTheme(theme)
    }

    /// Za pinch: velikost písma jen tady, do nastavení se uloží až po skončení gesta.
    func previewFont(size: CGFloat) {
        guard abs(size - appliedFontSize) > 0.01 else { return }
        appliedFontSize = size
        terminalView.font = Theme.terminalFont(size: size)
    }

    // MARK: Hlášení shellu (OSC 7722)

    private func handleShellReport(_ payload: [UInt8]) {
        let text = String(decoding: payload, as: UTF8.self)
        guard let separator = text.firstIndex(of: ";") else { return }
        let kind = text[..<separator]
        let value = String(text[text.index(after: separator)...])
        switch kind {
        case "cwd":
            shellReady = true
            if startupInput != nil { flushStartupInput() }
            guard record.cwd != value else { return }
            record.cwd = value
            Preferences.shared.remember(directory: value)
            host?.sessionRecordChanged(self)
        case "cmd":
            runningCommand = TerminalSession.clean(value)
            commandStart = Date()
            terminalTitle = nil
        case "done":
            let code = Int(value) ?? 0
            if let command = runningCommand, let start = commandStart {
                let duration = Date().timeIntervalSince(start)
                let prefs = Preferences.shared
                let wasClaude = TerminalSession.commandName(command) == "claude"
                if prefs.notifyCommands, !wasClaude, duration >= Double(prefs.commandThreshold) {
                    host?.session(self, didEmit: .commandFinished(command: command, code: code, duration: duration))
                }
            }
            runningCommand = nil
            commandStart = nil
            claudeState = nil
            claudeMessage = nil
            terminalTitle = nil
        default:
            return
        }
        scheduleUpdate()
    }

    /// Text od programu v terminálu: bez řídicích a neviditelných znaků, nanejvýš 300 znaků.
    static func clean(_ text: String) -> String {
        let scalars = text.unicodeScalars.filter { scalar in
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator: return false
            default: return true
            }
        }
        var result = String(String.UnicodeScalarView(scalars)).trimmingCharacters(in: .whitespaces)
        if result.count > 300 { result = String(result.prefix(300)) + "…" }
        return result
    }

    /// Titulek od programu (Claude dává před něj ✳ nebo točící se znak): jen text.
    static func cleanTitle(_ title: String) -> String {
        let text = clean(title)
        let start = text.unicodeScalars.firstIndex { $0.properties.isAlphabetic || $0.properties.numericType != nil }
        guard let start else { return "" }
        return String(text[start...])
    }

    private func scheduleUpdate() {
        guard !updateScheduled else { return }
        updateScheduled = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.updateScheduled = false
                self.host?.sessionDidUpdate(self)
            }
        }
    }

    // MARK: ConnectionDelegate

    func connection(_ connection: Connection, didChange state: Connection.State) {
        if case .connected = state {
            host?.sessionDidConnect(self)
            if startupInput != nil, startupFallback == nil {
                let fallback = DispatchWorkItem { [weak self] in
                    MainActor.assumeIsolated { self?.flushStartupInput() }
                }
                startupFallback = fallback
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: fallback)
            }
        }
        scheduleUpdate()
    }

    func connection(_ connection: Connection, didReceive data: Data) {
        terminalView.feed(byteArray: [UInt8](data)[...])
        nativeReaderText = nil
        guard isVisible, readsScreen, !readerUpdateScheduled else { return }
        readerUpdateScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self else { return }
            self.readerUpdateScheduled = false
            self.nativeReaderText = nil
            if self.isVisible && self.readsScreen { self.scheduleUpdate() }
        }
    }

    func connectionShouldReset(_ connection: Connection) {
        // Úplný reset, smazat i historii nad obrazovkou; obsah pak přijde znovu ze serveru.
        terminalView.feed(text: "\u{1b}c\u{1b}[3J\u{1b}[H\u{1b}[2J")
    }

    func connection(_ connection: Connection, notice: String) {
        terminalView.feed(text: "\r\n\u{1b}[2m[\(notice)]\u{1b}[0m\r\n")
    }

    func connection(_ connection: Connection, sessionEndedWith code: Int) {
        shellReady = false
        runningCommand = nil
        commandStart = nil
        claudeState = nil
        terminalTitle = nil
        host?.sessionShellEnded(self, code: code)
    }

    func connection(_ connection: Connection, didChangeSessionID sessionID: String) {
        record.serverID = sessionID
        host?.sessionRecordChanged(self)
    }

    // MARK: TerminalViewDelegate

    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        connection.send(data)
    }

    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        connection.resize(cols: newCols, rows: newRows)
    }

    func setTerminalTitle(source: TerminalView, title: String) {
        let cleaned = TerminalSession.cleanTitle(title)
        guard cleaned != terminalTitle else { return }
        terminalTitle = cleaned.isEmpty ? nil : cleaned
        scheduleUpdate()
    }

    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {
        // OSC 7 (jiné shelly než zsh s integrací): file://host/cesta
        guard let directory, let url = URL(string: directory), url.isFileURL else { return }
        let path = url.path
        guard !path.isEmpty, path != record.cwd else { return }
        record.cwd = path
        host?.sessionRecordChanged(self)
        scheduleUpdate()
    }

    func scrolled(source: TerminalView, position: Double) {
        let up = position < 0.999 && source.canScroll
        guard up != isScrolledUp else { return }
        isScrolledUp = up
        host?.sessionScrollChanged(self)
    }

    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}

    func requestOpenLink(source: TerminalView, request: TerminalLinkRequest) {
        guard let url = URL(string: request.link), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else { return }
        UIApplication.shared.open(url)
    }

    func bell(source: TerminalView) {
        if isVisible && UIApplication.shared.applicationState == .active {
            Haptics.tap()
            return
        }
        guard Date().timeIntervalSince(lastBell) > 10 else { return }
        lastBell = Date()
        markAttention()
        host?.session(self, didEmit: .bell)
    }

    func clipboardCopy(source: TerminalView, content: Data) {
        UIPasteboard.general.string = String(decoding: content, as: UTF8.self)
        Haptics.success()
    }

    func notification(source: TerminalView, title: String, body: String) {
        host?.session(self, didEmit: .notification(title: TerminalSession.clean(title), body: TerminalSession.clean(body)))
    }

    func programStatusChanged(source: TerminalView, records: [TerminalProgramStatus]) {
        let status = records.first { $0.id.isEmpty } ?? records.last
        let old = claudeState
        let new = status?.state
        claudeState = new
        claudeMessage = (status?.message ?? status?.title).map(TerminalSession.clean)
        if let title = status?.title.map(TerminalSession.cleanTitle), !title.isEmpty, record.name == nil {
            terminalTitle = title
        }
        if new != old, let new {
            let message = claudeMessage ?? ""
            switch new {
            case .blocked:
                markAttention()
                host?.session(self, didEmit: .claudeNeedsInput(message: message))
            case .done:
                if old == .working || old == .blocked {
                    markAttention()
                    host?.session(self, didEmit: .claudeDone(message: message))
                }
            case .error:
                markAttention()
                host?.session(self, didEmit: .claudeFailed(message: message))
            default:
                break
            }
        }
        scheduleUpdate()
    }
}
