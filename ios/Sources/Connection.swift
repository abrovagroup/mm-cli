import CryptoKit
import Foundation
import Network

protocol ConnectionDelegate: AnyObject {
    func connection(_ connection: Connection, didChange state: Connection.State)
    func connection(_ connection: Connection, didReceive data: Data)
    /// Terminál se má vyčistit, server pošle celý obsah znovu.
    func connectionShouldReset(_ connection: Connection)
    func connection(_ connection: Connection, notice: String)
}

/// Spojení s MM CLI Serverem na Macu.
///
/// Zkouší všechny známé adresy Macu najednou (místní síť, Bonjour jméno, Tailscale) a použije
/// první, která odpoví. Certifikát serveru musí mít přesně otisk z nastavení, klíč jde v první
/// zprávě (attach).
/// Relace na Macu běží dál i bez telefonu; po návratu se dopošle jen výstup, který aplikace ještě
/// nemá (`offset` = počet bajtů relace, které už terminál zobrazil).
///
/// Všechno běží na hlavním vlákně.
final class Connection: NSObject, URLSessionWebSocketDelegate {
    enum State: Equatable {
        case idle
        case connecting
        case connected(host: String)
        /// Bez spojení, samo to zkouší znovu.
        case waiting(reason: String)
        /// Bez spojení, znovu až na pokyn (terminál převzalo jiné připojení, Mac odmítl klíč).
        case paused(reason: String)
    }

    weak var delegate: ConnectionDelegate?
    private(set) var config: AppConfig
    private(set) var state: State = .idle {
        didSet { if state != oldValue { delegate?.connection(self, didChange: state) } }
    }

    private var urlSession: URLSession!
    private var attempts: [(task: URLSessionWebSocketTask, host: String)] = []
    private var socket: URLSessionWebSocketTask?
    private var socketHost = ""
    private var attached = false
    private var active = false
    private var retryDelay: TimeInterval = 0.3
    private var retryItem: DispatchWorkItem?
    private var attemptTimeout: DispatchWorkItem?
    private var pingTimer: Timer?
    private var pingOutstanding = false
    private var lastError: (text: String, rank: Int)?
    private var pinMismatch = false
    private let pathMonitor = NWPathMonitor()
    private var pathSatisfied = true

    private(set) var sessionID: String
    private var offset: UInt64 = 0
    private var hasContent = false
    private var restartRequested = false
    private var expectingNewSession = false
    private var pendingInput = Data()
    private var cols = 80
    private var rows = 25

    private static let sessionKey = "sessionID"

    init(config: AppConfig) {
        self.config = config
        self.sessionID = UserDefaults.standard.string(forKey: Connection.sessionKey) ?? Connection.makeSessionID()
        super.init()
        UserDefaults.standard.set(sessionID, forKey: Connection.sessionKey)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForRequest = 3600
        urlSession = URLSession(configuration: configuration, delegate: self, delegateQueue: .main)

        pathMonitor.pathUpdateHandler = { [weak self] path in
            DispatchQueue.main.async { self?.pathChanged(path) }
        }
        pathMonitor.start(queue: DispatchQueue(label: "mmcli.path"))
    }

    // MARK: Ovládání

    /// Aplikace je na obrazovce: připojit a držet spojení.
    func resume() {
        active = true
        retryDelay = 0.3
        guard socket == nil, attempts.isEmpty else { return }
        if case .waiting = state {} else { state = .connecting }
        connect()
    }

    /// Aplikace jde na pozadí: spojení zavřít, relace na Macu běží dál.
    func suspend() {
        active = false
        teardown()
        state = .idle
    }

    func reconnectNow() {
        teardown()
        active = true
        retryDelay = 0.3
        state = .connecting
        connect()
    }

    func updateHosts(_ hosts: [String]) {
        config.setHosts(hosts)
        reconnectNow()
    }

    /// Ukončí shell na Macu a otevře nový v čistém terminálu.
    func restartSession() {
        restartRequested = true
        if attached {
            sendJSON(["type": "kill"])
        } else {
            startNewSession()
            delegate?.connectionShouldReset(self)
            restartRequested = false
        }
    }

    func send(_ bytes: ArraySlice<UInt8>) {
        let data = Data(bytes)
        guard let socket, attached else {
            if pendingInput.count + data.count <= 4096 { pendingInput.append(data) }
            return
        }
        socket.send(.data(data)) { [weak self] error in
            guard let error else { return }
            DispatchQueue.main.async {
                guard let self, socket === self.socket else { return }
                self.socketLost(self.describe(error).text)
            }
        }
    }

    func resize(cols: Int, rows: Int) {
        guard cols > 0, rows > 0, cols != self.cols || rows != self.rows else { return }
        self.cols = cols
        self.rows = rows
        if attached { sendJSON(["type": "resize", "cols": cols, "rows": rows]) }
    }

    // MARK: Navázání spojení

    private func connect() {
        guard active, socket == nil, attempts.isEmpty else { return }
        retryItem?.cancel()
        retryItem = nil
        lastError = nil
        pinMismatch = false
        for host in config.hosts {
            let urlHost = host.contains(":") ? "[\(host)]" : host
            guard let url = URL(string: "wss://\(urlHost):\(config.port)/") else { continue }
            let task = urlSession.webSocketTask(with: URLRequest(url: url))
            task.maximumMessageSize = 8 * 1024 * 1024
            attempts.append((task, host))
            task.resume()
        }
        guard !attempts.isEmpty else {
            state = .waiting(reason: "Chybí adresa Macu")
            return
        }
        let timeout = DispatchWorkItem { [weak self] in self?.attemptsTimedOut() }
        attemptTimeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: timeout)
    }

    private func attemptsTimedOut() {
        guard socket == nil, !attempts.isEmpty else { return }
        let pending = attempts
        attempts.removeAll()
        pending.forEach { $0.task.cancel(with: .goingAway, reason: nil) }
        note(error: ("Mac neodpovídá", 1))
        attemptsFailed()
    }

    private func attemptsFailed() {
        attemptTimeout?.cancel()
        state = .waiting(reason: lastError?.text ?? "Mac je nedostupný")
        scheduleRetry()
    }

    private func scheduleRetry() {
        guard active else { return }
        retryItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.retryItem = nil
            self?.connect()
        }
        retryItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + retryDelay, execute: item)
        retryDelay = min(retryDelay * 2, 5)
    }

    private func teardown() {
        retryItem?.cancel()
        retryItem = nil
        attemptTimeout?.cancel()
        stopPing()
        let pending = attempts
        attempts.removeAll()
        pending.forEach { $0.task.cancel(with: .goingAway, reason: nil) }
        if let socket {
            self.socket = nil
            socket.cancel(with: .goingAway, reason: nil)
        }
        attached = false
    }

    private func socketLost(_ reason: String?) {
        guard let lost = socket else { return }
        socket = nil
        attached = false
        stopPing()
        lost.cancel(with: .goingAway, reason: nil)
        state = .waiting(reason: reason ?? "Spojení přerušeno")
        retryDelay = 0.3
        scheduleRetry()
    }

    private func pathChanged(_ path: NWPath) {
        pathSatisfied = path.status == .satisfied
        guard active, pathSatisfied else { return }
        if socket != nil {
            ping() // jiná síť: ověřit, že staré spojení ještě žije
        } else if case .waiting = state, attempts.isEmpty {
            retryDelay = 0.3
            connect()
        }
    }

    // MARK: URLSession

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust
        else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        if Connection.leafFingerprint(trust) == config.pin {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            pinMismatch = true
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }

    static func leafFingerprint(_ trust: SecTrust) -> String? {
        guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let leaf = chain.first else {
            return nil
        }
        let der = SecCertificateCopyData(leaf) as Data
        return SHA256.hash(data: der).map { String(format: "%02x", $0) }.joined()
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask,
                    didOpenWithProtocol protocol: String?) {
        guard let index = attempts.firstIndex(where: { $0.task === webSocketTask }), socket == nil else {
            webSocketTask.cancel(with: .goingAway, reason: nil)
            return
        }
        let host = attempts[index].host
        attempts.remove(at: index)
        let losers = attempts
        attempts.removeAll()
        losers.forEach { $0.task.cancel(with: .goingAway, reason: nil) }
        attemptTimeout?.cancel()

        socket = webSocketTask
        socketHost = host
        attached = false
        retryDelay = 0.3
        receive(webSocketTask)
        sendAttach()
        startPing()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let index = attempts.firstIndex(where: { $0.task === task }) {
            attempts.remove(at: index)
            note(error: error.map(describe) ?? ("Mac je nedostupný", 1))
            if attempts.isEmpty && socket == nil { attemptsFailed() }
        } else if task === socket {
            socketLost(error.map { describe($0).text })
        }
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask,
                    didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        if webSocketTask === socket { socketLost(nil) }
    }

    private func note(error: (text: String, rank: Int)) {
        if lastError == nil || error.rank > lastError!.rank { lastError = error }
    }

    private func describe(_ error: Error) -> (text: String, rank: Int) {
        if pinMismatch { return ("Certifikát Macu nesouhlasí", 4) }
        switch (error as NSError).code {
        case NSURLErrorBadServerResponse, NSURLErrorUserAuthenticationRequired:
            return ("Mac odmítl klíč aplikace", 3)
        case NSURLErrorNotConnectedToInternet:
            return pathSatisfied
                ? ("Povolte MM CLI místní síť v Nastavení", 2)
                : ("Telefon je bez připojení", 2)
        case NSURLErrorTimedOut:
            return ("Mac neodpovídá", 1)
        case NSURLErrorNetworkConnectionLost:
            return ("Spojení přerušeno", 1)
        default:
            return ("Mac je nedostupný", 1)
        }
    }

    // MARK: Zprávy

    private func receive(_ task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            DispatchQueue.main.async {
                guard let self, task === self.socket else { return }
                switch result {
                case .failure(let error):
                    self.socketLost(self.describe(error).text)
                case .success(let message):
                    switch message {
                    case .data(let data):
                        self.handleOutput(data)
                    case .string(let text):
                        self.handleControl(Data(text.utf8))
                    @unknown default:
                        break
                    }
                    if task === self.socket { self.receive(task) }
                }
            }
        }
    }

    private func handleOutput(_ data: Data) {
        offset += UInt64(data.count)
        if !data.isEmpty { hasContent = true }
        delegate?.connection(self, didReceive: data)
    }

    private func handleControl(_ data: Data) {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = json["type"] as? String else { return }
        switch type {
        case "attached":
            let mode = json["mode"] as? String ?? "new"
            let base = (json["offset"] as? NSNumber)?.uint64Value ?? 0
            switch mode {
            case "replay":
                delegate?.connectionShouldReset(self)
            case "new":
                if restartRequested {
                    delegate?.connectionShouldReset(self)
                } else if hasContent && !expectingNewSession {
                    delegate?.connection(self, notice: "nová relace")
                }
            default:
                break
            }
            restartRequested = false
            expectingNewSession = false
            offset = base
            attached = true
            state = .connected(host: socketHost)
            flushPendingInput()
        case "exit":
            if !restartRequested { delegate?.connection(self, notice: "relace skončila") }
            startNewSession()
            expectingNewSession = true
            sendAttach()
        case "detached":
            guard let taken = socket else { return }
            socket = nil
            attached = false
            stopPing()
            taken.cancel(with: .goingAway, reason: nil)
            state = .paused(reason: "Terminál převzalo jiné připojení")
        case "denied":
            guard let refused = socket else { return }
            socket = nil
            attached = false
            stopPing()
            refused.cancel(with: .goingAway, reason: nil)
            state = .paused(reason: "Mac odmítl klíč aplikace")
        default:
            break
        }
    }

    private func startNewSession() {
        sessionID = Connection.makeSessionID()
        UserDefaults.standard.set(sessionID, forKey: Connection.sessionKey)
        offset = 0
        attached = false
    }

    private func sendAttach() {
        sendJSON(["type": "attach", "token": config.token, "session": sessionID,
                  "offset": NSNumber(value: offset), "cols": cols, "rows": rows])
    }

    private func flushPendingInput() {
        guard !pendingInput.isEmpty else { return }
        let data = pendingInput
        pendingInput = Data()
        send(ArraySlice(data))
    }

    private func sendJSON(_ object: [String: Any]) {
        guard let socket, let data = try? JSONSerialization.data(withJSONObject: object),
              let text = String(data: data, encoding: .utf8) else { return }
        socket.send(.string(text)) { _ in }
    }

    private func startPing() {
        stopPing()
        let timer = Timer(timeInterval: 10, repeats: true) { [weak self] _ in self?.ping() }
        RunLoop.main.add(timer, forMode: .common)
        pingTimer = timer
    }

    private func stopPing() {
        pingTimer?.invalidate()
        pingTimer = nil
        pingOutstanding = false
    }

    private func ping() {
        guard let socket else { return }
        if pingOutstanding {
            socketLost("Mac přestal odpovídat")
            return
        }
        pingOutstanding = true
        socket.sendPing { [weak self] error in
            DispatchQueue.main.async {
                guard let self, socket === self.socket else { return }
                self.pingOutstanding = false
                if let error { self.socketLost(self.describe(error).text) }
            }
        }
    }

    private static func makeSessionID() -> String {
        UUID().uuidString.lowercased()
    }
}
