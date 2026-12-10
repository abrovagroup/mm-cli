// Zkouška spojení aplikace se serverem, běží na Macu (Connection.swift nepotřebuje UIKit):
//   ios/Tests/run.sh   (spustí server na zkušebním portu a tenhle program proti němu)
import Foundation

final class Probe: ConnectionDelegate {
    var output = ""
    var states: [Connection.State] = []
    var resets = 0
    var notices: [String] = []

    func connection(_ connection: Connection, didChange state: Connection.State) { states.append(state) }
    func connection(_ connection: Connection, didReceive data: Data) {
        output += String(decoding: data, as: UTF8.self)
    }
    func connectionShouldReset(_ connection: Connection) { resets += 1; output = "" }
    func connection(_ connection: Connection, notice: String) { notices.append(notice) }
}

let env = ProcessInfo.processInfo.environment
let port = Int(env["MM_PORT"] ?? "7799")!
let token = env["MM_TOKEN"]!
let pin = env["MM_PIN"]!
UserDefaults.standard.removeObject(forKey: "sessionID")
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

func isConnected(_ c: Connection) -> Bool { if case .connected = c.state { return true }; return false }
func type(_ c: Connection, _ text: String) { c.send(ArraySlice(Array(text.utf8))) }

print("1) připojení přes závod adres a příkazy v shellu")
let probe = Probe()
let conn = Connection(config: config())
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
check(probe.output.components(separatedBy: "MMTEST-42").count == 2 && probe.output.components(separatedBy: "PO-NAVRATU").count == 3, "nic se neposlalo dvakrát")

print("3) studený start aplikace: celá historie relace")
let probe2 = Probe()
let conn2 = Connection(config: config())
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
let bad = Connection(config: config(pin: String(repeating: "0", count: 64), hosts: ["127.0.0.1"]))
bad.delegate = probe3
bad.resume()
check(wait { bad.state == .waiting(reason: "Certifikát Macu nesouhlasí") }, "stav: \(bad.state)")
bad.suspend()

print("7) špatný klíč se odmítne")
let probe4 = Probe()
let wrong = Connection(config: config(token: String(repeating: "a", count: 64), hosts: ["127.0.0.1"]))
wrong.delegate = probe4
wrong.resume()
check(wait(2) { wrong.state == .paused(reason: "Mac odmítl klíč aplikace") }, "stav: \(wrong.state)")
check(probe4.output.isEmpty, "žádný výstup shellu")
wrong.suspend()

print("8) velký výstup (1,3 MB) a obnova zkrácené historie")
let probe5 = Probe()
let big = Connection(config: config(hosts: ["127.0.0.1"]))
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
UserDefaults.standard.set(big.sessionID, forKey: "sessionID")
let cold = Connection(config: config(hosts: ["127.0.0.1"]))
cold.delegate = probe6
cold.resume()
check(wait { isConnected(cold) }, "studený start ke stejné relaci")
check(wait { probe6.output.hasPrefix("") && probe6.output.contains("KONEC-SEQ") }, "konec historie dorazil")
check(probe6.resets == 1, "zkrácená historie: terminál se vyčistil a obsah se přehrál")
check(probe6.output.utf8.count <= 576 * 1024 + 4096, "poslalo se nejvýš 576 kB (\(probe6.output.utf8.count) B)")
check(!probe6.output.hasPrefix("\n"), "začíná celým řádkem")
cold.suspend()

print(failures == 0 ? "\nVšechno prošlo." : "\nChyb: \(failures)")
exit(failures == 0 ? 0 : 1)
