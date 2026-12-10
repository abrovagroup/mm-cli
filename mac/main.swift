// MM CLI Server: zpřístupní shell tohoto Macu aplikaci MM CLI v iPhonu.
//
// Spojení je WebSocket přes TLS (vlastní certifikát, aplikace má otisk napevno). Dokud klient
// v první zprávě nepošle tajný klíč, server od něj nic jiného nepřijme a do 10 s ho odpojí. Každá relace je skutečný pseudoterminál
// s přihlašovacím shellem uživatele. Relace přežije odpojení telefonu: výstup se mezitím
// ukládá (posledních 512 kB) a po návratu se dopošle jen to, co aplikace ještě neviděla.
//
// Protokol: binární zprávy jsou surová data terminálu (oběma směry), textové zprávy JSON:
//   klient → server  {"type":"attach","token":t,"session":id,"offset":n,"cols":c,"rows":r}
//                    {"type":"resize","cols":c,"rows":r}
//                    {"type":"kill"}                         ukončí připojenou relaci
//                    {"type":"killSession","session":id}     ukončí jinou relaci (zavřená karta)
//                    {"type":"upload","id":x,"name":n,"data":base64}   soubor z telefonu na Mac
//   server → klient  {"type":"attached","mode":"new|resume|replay","offset":n}
//                    {"type":"exit","code":n}
//                    {"type":"detached"}           relaci převzalo jiné připojení
//                    {"type":"denied"}             špatný klíč
//                    {"type":"uploaded","id":x,"path":p} / {"type":"uploadFailed","id":x,"reason":r}
//
// Shell (zsh) v relaci hlásí aplikaci neviditelnými sekvencemi OSC 7722 složku a běžící příkaz,
// viz shellIntegration níže.

import Darwin
import Foundation
import Network
import Security

let queue = DispatchQueue(label: "mmcli.server")
let ringCapacity = 512 * 1024
let maxSessions = 12
let idleSessionLifetime: TimeInterval = 7 * 24 * 3600
let maxUploadBytes = 25 * 1024 * 1024
let uploadLifetime: TimeInterval = 7 * 24 * 3600

// MARK: - Záznam

let timeFormatter: DateFormatter = {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyy-MM-dd HH:mm:ss"
    return f
}()

func log(_ message: String) {
    print("[\(timeFormatter.string(from: Date()))] \(message)")
    fflush(stdout)
}

// MARK: - Nastavení

struct ServerConfig {
    let port: UInt16
    let token: [UInt8]
    let identity: SecIdentity
}

func supportDirectory() -> URL {
    if let custom = ProcessInfo.processInfo.environment["MMCLI_HOME"] {
        return URL(fileURLWithPath: custom, isDirectory: true)
    }
    return FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/MM CLI", isDirectory: true)
}

func loadConfig() -> ServerConfig {
    let dir = supportDirectory()
    let configURL = dir.appendingPathComponent("config.json")
    guard let data = try? Data(contentsOf: configURL),
          let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let token = json["token"] as? String, token.count >= 32,
          let p12Password = json["p12Password"] as? String
    else {
        log("Chybí nebo je poškozený \(configURL.path). Spusťte mac/install.sh.")
        exit(78)
    }
    let port = (json["port"] as? Int).flatMap { UInt16(exactly: $0) } ?? 7722

    let p12URL = dir.appendingPathComponent("identity.p12")
    guard let p12 = try? Data(contentsOf: p12URL) else {
        log("Chybí \(p12URL.path). Spusťte mac/install.sh.")
        exit(78)
    }
    var items: CFArray?
    let options: [String: Any] = [
        kSecImportExportPassphrase as String: p12Password,
        kSecImportToMemoryOnly as String: true,
    ]
    let status = SecPKCS12Import(p12 as CFData, options as CFDictionary, &items)
    guard status == errSecSuccess,
          let first = (items as? [[String: Any]])?.first,
          let identityRef = first[kSecImportItemIdentity as String]
    else {
        log("Certifikát se nepodařilo načíst (OSStatus \(status)).")
        exit(78)
    }
    let identity = identityRef as! SecIdentity
    return ServerConfig(port: port, token: Array(token.utf8), identity: identity)
}

func constantTimeEqual(_ a: [UInt8], _ b: [UInt8]) -> Bool {
    guard a.count == b.count else { return false }
    var diff: UInt8 = 0
    for i in 0..<a.count { diff |= a[i] ^ b[i] }
    return diff == 0
}

// MARK: - Integrace shellu

/// Načte se místo ~/.zshenv (server nastaví ZDOTDIR na svou složku), hned vrátí původní ZDOTDIR
/// a načte vlastní ~/.zshenv, takže se dál načítá běžné nastavení zsh beze změny. K tomu přidá dva
/// háčky, které aplikaci hlásí neviditelnými sekvencemi OSC 7722 složku a běžící příkaz.
let shellIntegration = #"""
# MM CLI: integrace shellu pro aplikaci v iPhonu. Načítá ji jen MM CLI Server (přes ZDOTDIR).
if [[ -n "${MMCLI_ZDOTDIR+x}" ]]; then
  ZDOTDIR=$MMCLI_ZDOTDIR
else
  unset ZDOTDIR
fi
unset MMCLI_ZDOTDIR
if [[ -r "${ZDOTDIR:-$HOME}/.zshenv" ]]; then
  builtin source "${ZDOTDIR:-$HOME}/.zshenv"
fi

if [[ -o interactive ]]; then
  typeset -g _mmcli_running=''
  _mmcli_precmd() {
    local ret=$?
    if [[ -n $_mmcli_running ]]; then
      builtin printf '\e]7722;done;%s\a' "$ret"
      _mmcli_running=''
    fi
    builtin printf '\e]7722;cwd;%s\a' "${PWD//[[:cntrl:]]/}"
  }
  _mmcli_preexec() {
    _mmcli_running=1
    local cmd=${1//[[:cntrl:]]/ }
    builtin printf '\e]7722;cmd;%s\a' "${cmd[1,300]}"
  }
  autoload -Uz add-zsh-hook
  add-zsh-hook precmd _mmcli_precmd
  add-zsh-hook preexec _mmcli_preexec
fi
"""#

func shellIntegrationDirectory() -> URL {
    supportDirectory().appendingPathComponent("zsh", isDirectory: true)
}

func installShellIntegration() {
    let dir = shellIntegrationDirectory()
    let file = dir.appendingPathComponent(".zshenv")
    do {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if (try? String(contentsOf: file, encoding: .utf8)) != shellIntegration {
            try shellIntegration.write(to: file, atomically: true, encoding: .utf8)
        }
    } catch {
        log("Integraci shellu nejde uložit: \(error)")
    }
}

// MARK: - Soubory z telefonu

func uploadsDirectory() -> URL {
    FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Caches/MMCLI/uploads", isDirectory: true)
}

/// Uloží soubor z telefonu (fotku pro Clauda apod.) a vrátí jeho cestu na Macu.
func saveUpload(name: String, data: Data) throws -> String {
    let dir = uploadsDirectory()
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let ext = (name as NSString).pathExtension.lowercased()
    let safeExt = ext.count <= 5 && !ext.isEmpty && ext.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) ? ext : "bin"
    let stem = ((name as NSString).deletingPathExtension as NSString).lastPathComponent
    let safeStem = String(stem.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }.prefix(24))
    let stamp = DateFormatter()
    stamp.locale = Locale(identifier: "en_US_POSIX")
    stamp.dateFormat = "yyyyMMdd-HHmmss"
    let random = String(UInt32.random(in: 0..<0xFFFF), radix: 16)
    let file = dir.appendingPathComponent("\(safeStem.isEmpty ? "soubor" : safeStem)-\(stamp.string(from: Date()))-\(random).\(safeExt)")
    try data.write(to: file, options: [.atomic])
    return file.path
}

func removeOldUploads() {
    let dir = uploadsDirectory()
    let limit = Date().addingTimeInterval(-uploadLifetime)
    guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
    for file in files {
        let date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date()
        if date < limit { try? FileManager.default.removeItem(at: file) }
    }
}

// MARK: - Pseudoterminál

/// Spustí přihlašovací shell uživatele v novém pseudoterminálu. Vrací pid a řídicí konec.
func spawnShell(sessionID: String, cols: UInt16, rows: UInt16) -> (pid: pid_t, master: Int32)? {
    guard let pw = getpwuid(getuid()) else { return nil }
    let shell = String(cString: pw.pointee.pw_shell)
    let home = String(cString: pw.pointee.pw_dir)
    let user = String(cString: pw.pointee.pw_name)

    var env = ProcessInfo.processInfo.environment
    for key in ["MMCLI_HOME", "MMCLI_ZDOTDIR", "XPC_SERVICE_NAME", "XPC_FLAGS", "__CFBundleIdentifier", "OLDPWD", "PWD"] {
        env.removeValue(forKey: key)
    }
    env["HOME"] = home
    env["USER"] = user
    env["LOGNAME"] = user
    env["SHELL"] = shell
    env["TERM"] = "xterm-256color"
    env["COLORTERM"] = "truecolor"
    env["TERM_PROGRAM"] = "MM-CLI"
    env["MMCLI_SESSION"] = sessionID
    env["LANG"] = env["LANG"] ?? "cs_CZ.UTF-8"
    env["LC_CTYPE"] = env["LC_CTYPE"] ?? "UTF-8"
    // Přihlašovací shell si PATH doplní sám (path_helper v /etc/zprofile a ~/.zprofile).
    env["PATH"] = "/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
    // zsh načte nejdřív integraci MM CLI, ta vrátí původní ZDOTDIR (viz shellIntegration).
    if (shell as NSString).lastPathComponent == "zsh" {
        if let original = env["ZDOTDIR"] { env["MMCLI_ZDOTDIR"] = original }
        env["ZDOTDIR"] = shellIntegrationDirectory().path
    }

    // Všechno, co potomek po fork() potřebuje, se připraví předem: mezi fork a exec
    // smí běžet jen systémová volání.
    let argv0 = "-" + (shell as NSString).lastPathComponent
    var cArgs: [UnsafeMutablePointer<CChar>?] = [strdup(argv0), nil]
    var cEnv: [UnsafeMutablePointer<CChar>?] = env.map { strdup("\($0.key)=\($0.value)") } + [nil]
    let cShell = strdup(shell)
    let cHome = strdup(home)
    let fdLimit = min(Int32(getdtablesize()), 10_000)
    defer {
        cArgs.forEach { free($0) }
        cEnv.forEach { free($0) }
        free(cShell)
        free(cHome)
    }

    var size = winsize(ws_row: rows, ws_col: cols, ws_xpixel: 0, ws_ypixel: 0)
    var master: Int32 = -1
    let pid = cArgs.withUnsafeMutableBufferPointer { argp in
        cEnv.withUnsafeMutableBufferPointer { envp in
            let pid = forkpty(&master, nil, nil, &size)
            if pid == 0 {
                // Potomek: vrátit výchozí obsluhu signálů, zavřít zděděné deskriptory, spustit shell.
                signal(SIGPIPE, SIG_DFL)
                signal(SIGCHLD, SIG_DFL)
                signal(SIGHUP, SIG_DFL)
                var fd: Int32 = 3
                while fd < fdLimit { close(fd); fd += 1 }
                _ = chdir(cHome)
                execve(cShell, argp.baseAddress, envp.baseAddress)
                _exit(127)
            }
            return pid
        }
    }
    guard pid > 0 else {
        log("forkpty selhal: \(String(cString: strerror(errno)))")
        return nil
    }
    _ = fcntl(master, F_SETFD, FD_CLOEXEC)
    _ = fcntl(master, F_SETFL, fcntl(master, F_GETFL) | O_NONBLOCK)
    return (pid, master)
}

// MARK: - Relace

final class Session {
    let id: String
    let pid: pid_t
    private let master: Int32
    private var readSource: DispatchSourceRead?
    private var writeSource: DispatchSourceWrite?
    private var processSource: DispatchSourceProcess?
    private var readPaused = false
    private var writeArmed = false
    private var pendingInput = Data()
    private var readBuffer = [UInt8](repeating: 0, count: 64 * 1024)

    /// Posledních `ringCapacity` bajtů výstupu; `total` je počet všech bajtů od začátku relace.
    private(set) var history = Data()
    private(set) var total: UInt64 = 0
    var historyStart: UInt64 { total - UInt64(history.count) }

    weak var client: Client?
    var lastSeen = Date()
    private(set) var finished = false
    var onFinish: ((Session) -> Void)?

    init?(id: String, cols: UInt16, rows: UInt16) {
        guard let spawned = spawnShell(sessionID: id, cols: max(cols, 2), rows: max(rows, 2)) else { return nil }
        self.id = id
        self.pid = spawned.pid
        self.master = spawned.master

        let read = DispatchSource.makeReadSource(fileDescriptor: master, queue: queue)
        read.setEventHandler { [weak self] in self?.readAvailable() }
        read.resume()
        readSource = read

        let write = DispatchSource.makeWriteSource(fileDescriptor: master, queue: queue)
        write.setEventHandler { [weak self] in self?.flushInput() }
        writeSource = write // spuštěný jen když vstup nejde zapsat najednou

        let proc = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: queue)
        proc.setEventHandler { [weak self] in self?.processExited() }
        proc.resume()
        processSource = proc
        log("Relace \(id.prefix(8)) spuštěna (pid \(pid), \(cols)×\(rows))")
    }

    // Výstup shellu

    private func readAvailable() {
        while true {
            let n = readBuffer.withUnsafeMutableBytes { read(master, $0.baseAddress, $0.count) }
            if n > 0 {
                record(Data(readBuffer[0..<n]))
                if n < readBuffer.count { return }
                if readPaused { return }
                continue
            }
            if n < 0 && (errno == EAGAIN || errno == EINTR) { return }
            // EOF / EIO: shell zavřel terminál. Ukončí se, až skončí proces.
            readSource?.cancel()
            readSource = nil
            return
        }
    }

    private func record(_ chunk: Data) {
        history.append(chunk)
        total += UInt64(chunk.count)
        if history.count > ringCapacity + 64 * 1024 {
            history.removeFirst(history.count - ringCapacity)
            history = Data(history) // nová kompaktní kopie, ať nerostou indexy
        }
        if let client {
            client.sendOutput(chunk)
            if client.pendingBytes > 1_000_000 { pauseReading() }
        }
    }

    /// Telefon nestíhá přijímat: přestat číst, shell se pozastaví na plném terminálu.
    private func pauseReading() {
        guard !readPaused, let readSource else { return }
        readPaused = true
        readSource.suspend()
    }

    func resumeReading() {
        guard readPaused else { return }
        readPaused = false
        readSource?.resume()
    }

    // Vstup z telefonu

    func write(_ data: Data) {
        guard !finished else { return }
        pendingInput.append(data)
        flushInput()
    }

    private func flushInput() {
        while !pendingInput.isEmpty {
            let n = pendingInput.withUnsafeBytes { Darwin.write(master, $0.baseAddress, $0.count) }
            if n > 0 {
                pendingInput.removeFirst(n)
                continue
            }
            if n < 0 && errno == EINTR { continue }
            if n < 0 && errno == EAGAIN {
                if !writeArmed { writeArmed = true; writeSource?.resume() }
                return
            }
            pendingInput.removeAll()
            break
        }
        pendingInput = Data()
        if writeArmed { writeArmed = false; writeSource?.suspend() }
    }

    func resize(cols: UInt16, rows: UInt16) {
        guard !finished, cols > 1, rows > 1 else { return }
        var size = winsize(ws_row: rows, ws_col: cols, ws_xpixel: 0, ws_ypixel: 0)
        _ = ioctl(master, TIOCSWINSZ, &size)
    }

    // Konec relace

    func terminate() {
        guard !finished else { return }
        log("Relace \(id.prefix(8)) ukončována")
        kill(-pid, SIGHUP)
        kill(pid, SIGHUP)
        let pid = self.pid
        queue.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, !self.finished else { return }
            kill(-pid, SIGKILL)
            kill(pid, SIGKILL)
        }
    }

    private func processExited() {
        var status: Int32 = 0
        waitpid(pid, &status, 0) // proces už skončil, nečeká se
        let code = (status & 0x7f) == 0 ? Int((status >> 8) & 0xff) : 128 + Int(status & 0x7f)
        // Dočíst, co shell stihl vypsat před koncem.
        if readSource != nil {
            if readPaused { readPaused = false; readSource?.resume() }
            readAvailable()
        }
        finish(code: code)
    }

    private func finish(code: Int) {
        guard !finished else { return }
        finished = true
        readSource?.cancel()
        readSource = nil
        // Pozastavený zdroj se nesmí uvolnit, nejdřív ho spustit, pak zrušit.
        if !writeArmed { writeSource?.resume() }
        writeArmed = false
        writeSource?.cancel()
        writeSource = nil
        processSource?.cancel()
        processSource = nil
        close(master)
        kill(-pid, SIGHUP) // procesy na pozadí, které by jinak zůstaly viset
        log("Relace \(id.prefix(8)) skončila (kód \(code))")
        client?.sessionEnded(self, code: code)
        onFinish?(self)
    }
}

// MARK: - Připojený telefon

final class Client {
    private static var nextNumber = 1
    let number: Int
    let connection: NWConnection
    private(set) var session: Session?
    private(set) var pendingBytes = 0
    private var closed = false
    private var desktopID: String?
    private var snapshotPending = false
    private var inputPending = false
    private var desktopInput = Data()
    private var authenticated = false
    var onClose: ((Client) -> Void)?

    init(connection: NWConnection) {
        self.connection = connection
        self.number = Client.nextNumber
        Client.nextNumber += 1
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                log("Klient #\(self.number) připojen z \(self.connection.endpoint)")
                self.receive()
                queue.asyncAfter(deadline: .now() + 10) { [weak self] in
                    guard let self, !self.authenticated else { return }
                    self.close(reason: "bez přihlášení")
                }
            case .failed(let error):
                self.close(reason: "chyba: \(error)")
            case .cancelled:
                self.close(reason: "zavřeno")
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    private func receive() {
        connection.receiveMessage { [weak self] data, context, _, error in
            guard let self, !self.closed else { return }
            if let error {
                self.close(reason: "\(error)")
                return
            }
            let meta = context?.protocolMetadata(definition: NWProtocolWebSocket.definition)
                as? NWProtocolWebSocket.Metadata
            switch meta?.opcode {
            case .binary?:
                guard self.authenticated else { self.close(reason: "data před přihlášením"); return }
                if let data, !data.isEmpty {
                    if let id = self.desktopID {
                        guard self.desktopInput.count + data.count <= 256 * 1024 else {
                            self.close(reason: "příliš mnoho vstupu")
                            return
                        }
                        self.desktopInput.append(data)
                        self.flushDesktopInput(id: id)
                    } else {
                        self.session?.write(data)
                    }
                }
            case .text?:
                if let data { self.handleControl(data) }
            case .close?:
                self.close(reason: "klient zavřel spojení")
                return
            default:
                if data == nil && meta == nil {
                    self.close(reason: "konec spojení")
                    return
                }
            }
            self.receive()
        }
    }

    private func handleControl(_ data: Data) {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = json["type"] as? String else { return }
        guard authenticated || type == "attach" || type == "desktopAttach" else {
            close(reason: "zpráva před přihlášením")
            return
        }
        func dimension(_ key: String, _ fallback: UInt16) -> UInt16 {
            guard let n = json[key] as? Int, n > 0 else { return fallback }
            return UInt16(clamping: n)
        }
        switch type {
        case "attach", "desktopAttach":
            let token = json["token"] as? String ?? ""
            guard constantTimeEqual(Array(token.utf8), config.token) else {
                log("Klient #\(number) z \(connection.endpoint): špatný klíč")
                sendJSON(["type": "denied"]) { [weak self] in self?.close(reason: "špatný klíč") }
                return
            }
            authenticated = true
            guard let id = json["session"] as? String, !id.isEmpty, id.count <= 64 else { return }
            if type == "desktopAttach" {
                guard session == nil, id.hasPrefix("iterm:"),
                      UUID(uuidString: String(id.dropFirst(6))) != nil,
                      desktopID == nil else { close(reason: "neplatná relace iTerm2"); return }
                desktopID = String(id.dropFirst(6))
                sendJSON(["type": "attached", "mode": "mirror"])
                return
            }
            guard desktopID == nil, !id.hasPrefix("iterm:") else { close(reason: "neplatná relace"); return }
            let offset = (json["offset"] as? NSNumber)?.uint64Value ?? 0
            attach(sessionID: id, offset: offset, cols: dimension("cols", 80), rows: dimension("rows", 25))
        case "desktopSync":
            guard !snapshotPending else { return }
            snapshotPending = true
            let id = desktopID
            DispatchQueue.main.async {
                let result = Result { try Desktop.snapshot(id: id) }
                queue.async {
                    self.snapshotPending = false
                    switch result {
                    case .success(let snapshot): self.sendJSON(snapshot)
                    case .failure(let error): self.desktopError(error, operation: "sync")
                    }
                }
            }
        case "resize":
            session?.resize(cols: dimension("cols", 80), rows: dimension("rows", 25))
        case "kill":
            session?.terminate()
        case "killSession":
            guard let id = json["session"] as? String, let target = Registry.shared.sessions[id] else { return }
            if let owner = target.client, owner !== self { return } // používá ji jiné připojení
            target.terminate()
        case "upload":
            let requestID = json["id"] as? String ?? ""
            guard let encoded = json["data"] as? String,
                  let data = Data(base64Encoded: encoded), !data.isEmpty, data.count <= maxUploadBytes else {
                sendJSON(["type": "uploadFailed", "id": requestID, "reason": "Soubor je poškozený nebo moc velký"])
                return
            }
            do {
                let path = try saveUpload(name: json["name"] as? String ?? "soubor", data: data)
                log("Klient #\(number) nahrál \(data.count) B do \(path)")
                sendJSON(["type": "uploaded", "id": requestID, "path": path])
            } catch {
                sendJSON(["type": "uploadFailed", "id": requestID, "reason": "Na Mac nejde zapisovat"])
            }
        default:
            break
        }
    }

    private func desktopError(_ error: Error, operation: String) {
        let reason = (error as NSError).code == -1743
            ? "Na Macu povol MM CLI Serveru ovládat iTerm2 v Soukromí a zabezpečení → Automatizace."
            : "iTerm2 neodpověděl nebo byla relace zavřena."
        sendJSON(["type": "desktopError", "operation": operation, "reason": reason])
    }

    private func flushDesktopInput(id: String) {
        guard !inputPending, !desktopInput.isEmpty, !closed else { return }
        let text = String(decoding: desktopInput, as: UTF8.self)
        desktopInput.removeAll()
        inputPending = true
        DispatchQueue.main.async {
            let result = Result { try Desktop.write(text, to: id) }
            queue.async {
                self.inputPending = false
                if case .failure(let error) = result { self.desktopError(error, operation: "input") }
                self.flushDesktopInput(id: id)
            }
        }
    }

    private func attach(sessionID: String, offset: UInt64, cols: UInt16, rows: UInt16) {
        if let current = session, current.id != sessionID {
            current.client = nil
            current.lastSeen = Date()
            current.resumeReading()
            session = nil
        }
        var mode = "resume"
        var target = Registry.shared.sessions[sessionID]
        if target == nil || target!.finished {
            guard let created = Registry.shared.create(id: sessionID, cols: cols, rows: rows) else {
                sendJSON(["type": "exit", "code": 127])
                return
            }
            target = created
            mode = "new"
        }
        let s = target!
        if let previous = s.client, previous !== self {
            previous.takenOver()
        }
        s.client = self
        session = s
        s.resize(cols: cols, rows: rows)

        var base: UInt64 = 0
        var payload = Data()
        if mode == "new" {
            payload = s.history
        } else if offset >= s.historyStart && offset <= s.total {
            base = offset
            payload = s.history.subdata(in: Int(offset - s.historyStart)..<s.history.count)
        } else {
            // Aplikace začíná načisto (nebo jí chybí víc, než se uchovává): poslat celou historii,
            // u zkrácené od začátku řádku, ať se nezačíná uprostřed řídicí sekvence.
            mode = "replay"
            payload = s.history
            if s.historyStart > 0, let newline = payload.firstIndex(of: 0x0A) {
                payload = payload.subdata(in: payload.index(after: newline)..<payload.endIndex)
            }
            base = s.total - UInt64(payload.count)
        }
        sendJSON(["type": "attached", "mode": mode, "offset": base])
        var index = payload.startIndex
        while index < payload.endIndex {
            let end = payload.index(index, offsetBy: 64 * 1024, limitedBy: payload.endIndex) ?? payload.endIndex
            sendOutput(payload.subdata(in: index..<end))
            index = end
        }
        log("Klient #\(number) → relace \(sessionID.prefix(8)) (\(mode), \(payload.count) B)")
    }

    func sendOutput(_ data: Data) {
        guard !closed else { return }
        pendingBytes += data.count
        let meta = NWProtocolWebSocket.Metadata(opcode: .binary)
        let context = NWConnection.ContentContext(identifier: "out", metadata: [meta])
        let count = data.count
        connection.send(content: data, contentContext: context, isComplete: true,
                        completion: .contentProcessed { [weak self] _ in
            guard let self else { return }
            self.pendingBytes -= count
            if self.pendingBytes < 256 * 1024 { self.session?.resumeReading() }
        })
    }

    func sendJSON(_ object: [String: Any], then: (() -> Void)? = nil) {
        guard !closed, let data = try? JSONSerialization.data(withJSONObject: object) else { return }
        let meta = NWProtocolWebSocket.Metadata(opcode: .text)
        let context = NWConnection.ContentContext(identifier: "ctl", metadata: [meta])
        connection.send(content: data, contentContext: context, isComplete: true,
                        completion: .contentProcessed { _ in then?() })
    }

    func sessionEnded(_ ended: Session, code: Int) {
        guard session === ended else { return }
        session = nil
        sendJSON(["type": "exit", "code": code])
    }

    /// Relaci si vzalo jiné připojení (typicky tentýž telefon po výpadku sítě).
    func takenOver() {
        session = nil
        // Zavřít až po odeslání zprávy, jinak by aplikace brala odpojení jako výpadek a vrátila se.
        sendJSON(["type": "detached"]) { [weak self] in self?.connection.cancel() }
    }

    func close(reason: String) {
        guard !closed else { return }
        closed = true
        if let session, session.client === self {
            session.client = nil
            session.lastSeen = Date()
            session.resumeReading()
        }
        session = nil
        connection.cancel()
        log("Klient #\(number) odpojen (\(reason))")
        onClose?(self)
    }
}

// MARK: - Evidence relací a klientů

final class Registry {
    static let shared = Registry()
    var sessions: [String: Session] = [:]
    var clients: [ObjectIdentifier: Client] = [:]

    func create(id: String, cols: UInt16, rows: UInt16) -> Session? {
        // Příliš mnoho relací: ukončit nejdéle nepoužívanou odpojenou.
        if sessions.count >= maxSessions,
           let oldest = sessions.values.filter({ $0.client == nil }).min(by: { $0.lastSeen < $1.lastSeen }) {
            oldest.terminate() // z evidence ji vyřadí onFinish, až proces opravdu skončí
        }
        guard let session = Session(id: id, cols: cols, rows: rows) else { return nil }
        session.onFinish = { [weak self] s in
            if self?.sessions[s.id] === s { self?.sessions.removeValue(forKey: s.id) }
        }
        sessions[id] = session
        return session
    }

    func add(_ client: Client) {
        clients[ObjectIdentifier(client)] = client
        client.onClose = { [weak self] c in self?.clients.removeValue(forKey: ObjectIdentifier(c)) }
    }

    func collectIdle() {
        let limit = Date().addingTimeInterval(-idleSessionLifetime)
        for s in sessions.values where s.client == nil && s.lastSeen < limit {
            log("Relace \(s.id.prefix(8)) dlouho nepoužitá")
            s.terminate()
        }
    }
}

// MARK: - Start

setvbuf(stdout, nil, _IOLBF, 0)
signal(SIGPIPE, SIG_IGN)

let config = loadConfig()
installShellIntegration()
removeOldUploads()

let tls = NWProtocolTLS.Options()
guard let secIdentity = sec_identity_create(config.identity) else {
    log("Certifikát nejde použít pro TLS.")
    exit(78)
}
sec_protocol_options_set_local_identity(tls.securityProtocolOptions, secIdentity)
sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)

let tcp = NWProtocolTCP.Options()
tcp.noDelay = true
tcp.enableKeepalive = true
tcp.keepaliveIdle = 20
tcp.keepaliveInterval = 10
tcp.keepaliveCount = 3

let parameters = NWParameters(tls: tls, tcp: tcp)
parameters.allowLocalEndpointReuse = true

let webSocket = NWProtocolWebSocket.Options()
webSocket.autoReplyPing = true
webSocket.maximumMessageSize = 36 * 1024 * 1024 // fotka v base64
parameters.defaultProtocolStack.applicationProtocols.insert(webSocket, at: 0)

let listener: NWListener
do {
    listener = try NWListener(using: parameters, on: NWEndpoint.Port(rawValue: config.port)!)
} catch {
    log("Nejde naslouchat na portu \(config.port): \(error)")
    exit(1)
}
listener.newConnectionHandler = { connection in
    let client = Client(connection: connection)
    Registry.shared.add(client)
    client.start()
}
listener.stateUpdateHandler = { state in
    switch state {
    case .ready:
        log("MM CLI Server naslouchá na portu \(config.port)")
    case .failed(let error):
        log("Naslouchání selhalo: \(error)")
        exit(1)
    default:
        break
    }
}
listener.start(queue: queue)

let idleTimer = DispatchSource.makeTimerSource(queue: queue)
idleTimer.schedule(deadline: .now() + 3600, repeating: 3600)
idleTimer.setEventHandler {
    Registry.shared.collectIdle()
    removeOldUploads()
}
idleTimer.resume()

let termSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: queue)
signal(SIGTERM, SIG_IGN)
termSource.setEventHandler {
    log("Ukončuji server, relace končí")
    for s in Registry.shared.sessions.values { kill(-s.pid, SIGHUP); kill(s.pid, SIGHUP) }
    exit(0)
}
termSource.resume()

RunLoop.main.run()
