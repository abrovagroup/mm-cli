// Zkouška spojení aplikace se serverem, běží na Macu (Connection.swift nepotřebuje UIKit):
//   ios/Tests/run.sh   (spustí server na zkušebním portu a tenhle program proti němu)
import Foundation

final class Probe: ConnectionDelegate {
    var output = ""
    var states: [Connection.State] = []
    var resets = 0
    var notices: [String] = []
    var ended: [Int] = []
    var restartOnExit = true

    func connection(_ connection: Connection, didChange state: Connection.State) { states.append(state) }
    func connection(_ connection: Connection, didReceive data: Data) {
        output += String(decoding: data, as: UTF8.self)
    }
    func connectionShouldReset(_ connection: Connection) { resets += 1; output = "" }
    func connection(_ connection: Connection, notice: String) { notices.append(notice) }
    func connection(_ connection: Connection, sessionEndedWith code: Int) {
        ended.append(code)
        notices.append("relace skončila")
        if restartOnExit { connection.continueWithNewSession() }
    }
    func connection(_ connection: Connection, didChangeSessionID sessionID: String) {}
}

let env = ProcessInfo.processInfo.environment
let port = Int(env["MM_PORT"] ?? "7799")!
let token = env["MM_TOKEN"]!
let pin = env["MM_PIN"]!
UserDefaults.standard.removeObject(forKey: "hostsOverride")

func config(token: String = token, pin: String = pin, hosts: [String] = ["10.255.255.1", "127.0.0.1"]) -> AppConfig {
    AppConfig(hosts: hosts, defaultHosts: hosts, port: port, token: token, pin: pin, name: "test")
}

var failures = 0
func check(_ ok: Bool, _ what: String) {
    print(ok ? "  ok    \(what)" : "  CHYBA \(what)")
    if !ok { failures += 1 }
}

/// Čeká (a přitom točí hlavní smyčku), dokud podmínka neplatí, nejdéle `timeout` sekund.
@discardableResult
func wait(_ timeout: TimeInterval = 5, until condition: () -> Bool) -> Bool {
    let end = Date().addingTimeInterval(timeout)
    while !condition() && Date() < end {
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
    }
    return condition()
}

/// Výstup bez neviditelných hlášení shellu (OSC 7722).
func plain(_ text: String) -> String {
    text.replacingOccurrences(of: "\u{1b}\\]7722;[^\u{7}]*\u{7}", with: "", options: .regularExpression)
}

func isConnected(_ c: Connection) -> Bool { if case .connected = c.state { return true }; return false }
func type(_ c: Connection, _ text: String) { c.send(ArraySlice(Array(text.utf8))) }

let rule = String(repeating: "─", count: 255)
let padding = String(repeating: " ", count: 255)
let conversation = "❯ Dotaz\n\(padding)\n⏺ První řádek\n  pokračuje.\n  ⎿ Test 1\n  ⎿ Test 2\n\(rule)\n❯ \n\(rule)\nmodel"
let blocks = AgentScreen.blocks(conversation)
check(blocks == [.init(style: .question, text: "Dotaz"), .init(style: .answer, text: "První řádek pokračuje."),
                 .init(style: .tool, text: "Test 1\nTest 2")], "čtení konverzace s 255 sloupci a výpisem nástroje")
check(AgentScreen.identify(title: nil, screen: "› Dotaz\n• Odpověď") == .codex &&
      AgentScreen.identify(title: nil, screen: conversation) == .claude, "rozpoznání obou agentů z obrazovky")
check(AgentScreen.blocks("```swift\n    let x = 1\n\(rule)\n```\n1. Povolit\n2. Zrušit").map(\.text) ==
      ["    let x = 1\n" + rule, "1. Povolit", "2. Zrušit"], "odsazení kódu a volby potvrzení zůstanou čitelné")

print("1) připojení přes závod adres a příkazy v shellu")
let probe = Probe()
let sharedID = Connection.makeSessionID()
let conn = Connection(config: config(), sessionID: sharedID)
conn.delegate = probe
conn.resize(cols: 100, rows: 30)
conn.resume()
check(wait { isConnected(conn) }, "připojeno přes 127.0.0.1, i když první adresa nežije")
check(conn.state == .connected(host: "127.0.0.1"), "vítězná adresa je 127.0.0.1")
type(conn, "echo MMTEST-$((40+2)); cd Desktop; pwd; stty size\r")
check(wait { probe.output.contains("MMTEST-42") }, "shell odpovídá")
check(wait { probe.output.contains("/Users/\(NSUserName())/Desktop") }, "cd Desktop funguje")
check(wait { probe.output.contains("30 100") }, "velikost terminálu 100×30 dorazila do shellu")

print("2) odpojení a návrat: relace běží dál, dopošle se jen chybějící výstup")
type(conn, "sleep 1; echo PO-NAVRATU\r")
wait(0.3) { false }
conn.suspend()
check(conn.state == .idle, "odpojeno")
let before = probe.output
wait(1.8) { false }
conn.resume()
check(wait { isConnected(conn) }, "znovu připojeno")
check(wait { probe.output.contains("PO-NAVRATU") }, "výstup z doby bez spojení dorazil")
check(probe.resets == 0, "terminál se nemazal (navázáno na offset)")
check(probe.output.hasPrefix(before), "starý obsah zůstal, nic se neopakovalo")
check(plain(probe.output).components(separatedBy: "MMTEST-42").count == 2 && plain(probe.output).components(separatedBy: "PO-NAVRATU").count == 3, "nic se neposlalo dvakrát")

print("3) studený start aplikace: celá historie relace")
let probe2 = Probe()
let conn2 = Connection(config: config(), sessionID: sharedID)
conn2.delegate = probe2
conn2.resume()
check(wait { isConnected(conn2) }, "druhé připojení ke stejné relaci")
check(wait { probe2.output.contains("PO-NAVRATU") && probe2.output.contains("MMTEST-42") }, "dostalo celou historii")
check(wait { conn.state == .paused(reason: "Terminál převzalo jiné připojení") }, "první připojení se vzdalo relace")
conn.suspend()

print("4) exit: nová relace naváže sama")
type(conn2, "exit\r")
check(wait { probe2.notices.contains("relace skončila") }, "oznámení o konci relace")
check(wait { isConnected(conn2) }, "připojeno k nové relaci")
type(conn2, "echo NOVY-SHELL\r")
check(wait { probe2.output.contains("NOVY-SHELL") }, "nový shell odpovídá")

print("5) Nová relace z nabídky: čistý terminál")
let resetsBefore = probe2.resets
conn2.restartSession()
check(wait { probe2.resets == resetsBefore + 1 }, "terminál vymazán")
type(conn2, "echo PO-RESTARTU\r")
check(wait { probe2.output.contains("PO-RESTARTU") && !probe2.output.contains("NOVY-SHELL") }, "nový shell bez starého obsahu")
conn2.suspend()

print("6) cizí certifikát se odmítne")
let probe3 = Probe()
let bad = Connection(config: config(pin: String(repeating: "0", count: 64), hosts: ["127.0.0.1"]), sessionID: Connection.makeSessionID())
bad.delegate = probe3
bad.resume()
check(wait { bad.state == .waiting(reason: "Certifikát Macu nesouhlasí") }, "stav: \(bad.state)")
bad.suspend()

print("7) špatný klíč se odmítne")
let probe4 = Probe()
let wrong = Connection(config: config(token: String(repeating: "a", count: 64), hosts: ["127.0.0.1"]), sessionID: Connection.makeSessionID())
wrong.delegate = probe4
wrong.resume()
check(wait(2) { wrong.state == .paused(reason: "Mac odmítl klíč aplikace") }, "stav: \(wrong.state)")
check(probe4.output.isEmpty, "žádný výstup shellu")
wrong.suspend()

print("8) velký výstup (1,3 MB) a obnova zkrácené historie")
let probe5 = Probe()
let big = Connection(config: config(hosts: ["127.0.0.1"]), sessionID: Connection.makeSessionID())
big.delegate = probe5
big.resume()
check(wait { isConnected(big) }, "připojeno")
type(big, "seq 1 200000; echo KONEC-SEQ\r")
check(wait(20) { probe5.output.contains("199999\r\n200000\r\nKONEC-SEQ") }, "celý výstup dorazil v pořadí")
let lines = probe5.output.components(separatedBy: "\r\n")
if let first = lines.firstIndex(of: "1") {
    let numbers = lines[first...].prefix(200000).compactMap { Int($0) }
    check(numbers == Array(1...200000), "žádný řádek nechybí ani se neopakuje")
}
big.suspend()
let probe6 = Probe()
let cold = Connection(config: config(hosts: ["127.0.0.1"]), sessionID: big.sessionID)
cold.delegate = probe6
cold.resume()
check(wait { isConnected(cold) }, "studený start ke stejné relaci")
check(wait { probe6.output.hasPrefix("") && probe6.output.contains("KONEC-SEQ") }, "konec historie dorazil")
check(probe6.resets == 1, "zkrácená historie: terminál se vyčistil a obsah se přehrál")
check(probe6.output.utf8.count <= 576 * 1024 + 4096, "poslalo se nejvýš 576 kB (\(probe6.output.utf8.count) B)")
check(!probe6.output.hasPrefix("\n"), "začíná celým řádkem")
cold.suspend()

print("9) integrace shellu: složka, příkaz a jeho konec (OSC 7722)")
let probe7 = Probe()
let shell = Connection(config: config(hosts: ["127.0.0.1"]), sessionID: Connection.makeSessionID())
shell.delegate = probe7
shell.resume()
check(wait { isConnected(shell) }, "připojeno")
check(wait(8) { probe7.output.contains("\u{1b}]7722;cwd;/Users/\(NSUserName())\u{7}") }, "hlásí domovskou složku")
type(shell, "cd /tmp; sh -c 'exit 3'\r")
check(wait { probe7.output.contains("\u{1b}]7722;cmd;cd /tmp; sh -c 'exit 3'\u{7}") }, "hlásí spuštěný příkaz")
check(wait { probe7.output.contains("\u{1b}]7722;done;3\u{7}") }, "hlásí konec příkazu s kódem 3")
check(wait { probe7.output.contains("\u{1b}]7722;cwd;/private/tmp\u{7}") || probe7.output.contains("\u{1b}]7722;cwd;/tmp\u{7}") }, "hlásí novou složku")
type(shell, "echo \"ZD=(${ZDOTDIR-nic}) MZ=(${MMCLI_ZDOTDIR-nic}) S=(${MMCLI_SESSION:0:8})\"\r")
let zdExpected = "ZD=(nic) MZ=(nic) S=(\(shell.sessionID.prefix(8)))"
check(wait { probe7.output.contains(zdExpected) }, "ZDOTDIR je vrácený, MMCLI_SESSION nastavené")
if !probe7.output.contains(zdExpected) { print(plain(probe7.output).suffix(400).debugDescription) }

print("10) fotka z telefonu se uloží na Mac")
var uploaded: Result<String, Error>?
let photo = Data((0..<300_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
shell.upload(photo, name: "Fotka 1.JPG") { uploaded = $0 }
check(wait { uploaded != nil }, "server odpověděl")
if case .success(let path)? = uploaded {
    check(path.contains("/Library/Caches/MMCLI/uploads/fotka1-") && path.hasSuffix(".jpg"), "cesta \(path)")
    check((try? Data(contentsOf: URL(fileURLWithPath: path))) == photo, "obsah souboru sedí")
    try? FileManager.default.removeItem(atPath: path)
} else {
    check(false, "nahrání: \(String(describing: uploaded))")
}

print("11) zavření karty ukončí shell, osiřelou relaci ukončí jiné spojení")
let orphanID = Connection.makeSessionID()
let probe8 = Probe()
let orphan = Connection(config: config(hosts: ["127.0.0.1"]), sessionID: orphanID)
orphan.delegate = probe8
orphan.resume()
check(wait { isConnected(orphan) }, "osiřelá relace běží")
orphan.suspend()
shell.killRemoteSessions([orphanID])
wait(1) { false }
let probe9 = Probe()
probe9.restartOnExit = false
let back = Connection(config: config(hosts: ["127.0.0.1"]), sessionID: orphanID)
back.delegate = probe9
back.resume()
check(wait { isConnected(back) }, "znovu připojeno ke stejnému ID")
check(wait { probe9.output.contains("7722;cwd;") }, "běží nový shell")
check(probe9.output.utf8.count < 4000, "stará relace byla ukončená (nová začíná načisto)")
check(back.close(), "close() ukončil shell přes spojení")
shell.close()

// Volitelné ověření proti skutečně otevřeným panelům iTerm2, pouze čtení.
if env["MM_TEST_ITERM"] == "1" {
    print("12) živý seznam a obsah existující relace iTerm2")
    let discovery = Connection(config: config(), sessionID: Connection.makeSessionID())
    var ids = [String]()
    discovery.onDesktopSnapshot = { entries, _ in ids = entries.compactMap { $0["id"] } }
    discovery.watchesDesktop = true
    discovery.resume()
    check(wait { !ids.isEmpty }, "server objevil otevřené relace iTerm2")
    check(Set(ids).count == ids.count, "každý panel má vlastní identifikátor")
    if let id = ids.first {
        let mirror = Connection(config: config(), sessionID: id)
        var frames = 0
        mirror.onDesktopSnapshot = { entries, screen in
            if screen != nil && entries.contains(where: { $0["id"] == id }) { frames += 1 }
        }
        mirror.watchesDesktop = true
        mirror.resume()
        check(wait { frames >= 2 }, "obrazovka vybraného panelu se průběžně obnovuje")
        mirror.suspend()
        mirror.resume()
        check(wait { frames >= 3 }, "po návratu se znovu načte stejný panel")
        mirror.close()
    }
    discovery.close()
}

print(failures == 0 ? "\nVšechno prošlo." : "\nChyb: \(failures)")
exit(failures == 0 ? 0 : 1)
