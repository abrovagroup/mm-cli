import Combine
import Foundation
import SwiftTerm

/// Vlastní příkaz z panelu Příkazy.
struct Snippet: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var command: String
    /// Po vložení i odeslat (Enter).
    var run: Bool = true
}

/// Nastavení aplikace (UserDefaults). Každá změna pošle `Preferences.changed`.
final class Preferences: ObservableObject {
    static let shared = Preferences()
    static let changed = Notification.Name("MMCLI.preferencesChanged")

    private let defaults = UserDefaults.standard

    /// "dark", "light" nebo "system"
    @Published var appearance: String { didSet { store(appearance, "appearance") } }
    @Published var fontSize: Double { didSet { store(fontSize, "fontSize") } }
    /// "bar", "block" nebo "underline"
    @Published var cursorShape: String { didSet { store(cursorShape, "cursorShape") } }
    @Published var cursorBlinks: Bool { didSet { store(cursorBlinks, "cursorBlinks") } }
    @Published var haptics: Bool { didSet { store(haptics, "haptics") } }
    @Published var keyboardOnLaunch: Bool { didSet { store(keyboardOnLaunch, "keyboardOnLaunch") } }
    @Published var notifyClaude: Bool { didSet { store(notifyClaude, "notifyClaude") } }
    @Published var notifyCommands: Bool { didSet { store(notifyCommands, "notifyCommands") } }
    /// Oznámit konec příkazu, který běžel aspoň tolik sekund.
    @Published var commandThreshold: Int { didSet { store(commandThreshold, "commandThreshold") } }
    @Published var composerSendsReturn: Bool { didSet { store(composerSendsReturn, "composerSendsReturn") } }
    @Published var snippets: [Snippet] { didSet { storeCodable(snippets, "snippets") } }
    /// Rozbitý roh displeje: levý horní roh (na výšku) zůstane prázdný.
    @Published var deadZoneEnabled: Bool { didSet { store(deadZoneEnabled, "deadZoneEnabled") } }
    /// Šířka prázdného rohu v podílu šířky displeje na výšku.
    @Published var deadZoneWidth: Double { didSet { store(deadZoneWidth, "deadZoneWidth") } }
    /// Výška prázdného rohu v bodech od horního okraje displeje na výšku (0: výchozí).
    @Published var deadZoneHeight: Double { didSet { store(deadZoneHeight, "deadZoneHeight") } }
    /// Kolikrát se už ukázal tip s gesty.
    var tipsShown: Int {
        get { defaults.integer(forKey: "tipsShown") }
        set { defaults.set(newValue, forKey: "tipsShown") }
    }

    /// Poslední odeslané zprávy z okna Napsat (nejnovější první).
    private(set) var composerHistory: [String]
    /// Naposledy navštívené složky na Macu (nejnovější první).
    private(set) var recentDirectories: [String]

    static let minFont: Double = 8
    static let maxFont: Double = 26

    private init() {
        let d = UserDefaults.standard
        // Dřívější motivy: Papír byl světlý, Grafit a Půlnoc tmavé.
        appearance = d.string(forKey: "appearance") ?? (d.string(forKey: "themeID") == "papir" ? "light" : "dark")
        let savedFont = d.double(forKey: "fontSize")
        fontSize = savedFont > 0 ? savedFont : 13
        cursorShape = d.string(forKey: "cursorShape") ?? "bar"
        cursorBlinks = d.object(forKey: "cursorBlinks") as? Bool ?? true
        haptics = d.object(forKey: "haptics") as? Bool ?? true
        keyboardOnLaunch = d.object(forKey: "keyboardOnLaunch") as? Bool ?? true
        notifyClaude = d.object(forKey: "notifyClaude") as? Bool ?? true
        notifyCommands = d.object(forKey: "notifyCommands") as? Bool ?? true
        let threshold = d.integer(forKey: "commandThreshold")
        commandThreshold = threshold > 0 ? threshold : 20
        composerSendsReturn = d.object(forKey: "composerSendsReturn") as? Bool ?? true
        if let data = d.data(forKey: "snippets"), let list = try? JSONDecoder().decode([Snippet].self, from: data) {
            snippets = list
        } else {
            snippets = Preferences.defaultSnippets
        }
        deadZoneEnabled = d.object(forKey: "deadZoneEnabled") as? Bool ?? true
        let zoneWidth = d.double(forKey: "deadZoneWidth")
        deadZoneWidth = zoneWidth > 0 ? zoneWidth : DeadZone.defaultWidth
        deadZoneHeight = d.double(forKey: "deadZoneHeight")
        composerHistory = d.stringArray(forKey: "composerHistory") ?? []
        recentDirectories = d.stringArray(forKey: "recentDirectories") ?? []
    }

    static let defaultSnippets: [Snippet] = [
        Snippet(title: "Git stav", command: "git status -sb"),
        Snippet(title: "Poslední commity", command: "git log --oneline -15"),
        Snippet(title: "Obsah složky", command: "ls -la"),
        Snippet(title: "Na plochu", command: "cd ~/Desktop && ls"),
        Snippet(title: "Volné místo", command: "df -h /"),
    ]

    var cursorStyle: CursorStyle {
        switch (cursorShape, cursorBlinks) {
        case ("block", true): return .blinkBlock
        case ("block", false): return .steadyBlock
        case ("underline", true): return .blinkUnderline
        case ("underline", false): return .steadyUnderline
        case (_, true): return .blinkBar
        default: return .steadyBar
        }
    }

    func remember(message: String) {
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        composerHistory.removeAll { $0 == text }
        composerHistory.insert(text, at: 0)
        if composerHistory.count > 30 { composerHistory.removeLast(composerHistory.count - 30) }
        defaults.set(composerHistory, forKey: "composerHistory")
    }

    func clearHistory() {
        composerHistory = []
        defaults.removeObject(forKey: "composerHistory")
    }

    func remember(directory: String) {
        guard !directory.isEmpty else { return }
        recentDirectories.removeAll { $0 == directory }
        recentDirectories.insert(directory, at: 0)
        if recentDirectories.count > 12 { recentDirectories.removeLast(recentDirectories.count - 12) }
        defaults.set(recentDirectories, forKey: "recentDirectories")
    }

    private func store(_ value: Any, _ key: String) {
        defaults.set(value, forKey: key)
        NotificationCenter.default.post(name: Preferences.changed, object: self)
    }

    private func storeCodable<T: Encodable>(_ value: T, _ key: String) {
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
        NotificationCenter.default.post(name: Preferences.changed, object: self)
    }
}

/// Karty (relace) uložené mezi spuštěními.
struct SessionRecord: Codable, Equatable {
    var serverID: String
    var name: String?
    var lastTitle: String?
    var cwd: String?
    var prefersReading: Bool?
    /// Tón relace (Tone.id), barva dlaždice, tlačítek a atmosféry.
    var tone: String?
}

enum SessionStore {
    private static let recordsKey = "sessions.v2"
    private static let selectedKey = "sessions.selected"
    private static let pendingKillsKey = "sessions.pendingKills"

    static func load() -> (records: [SessionRecord], selected: Int) {
        let d = UserDefaults.standard
        var records: [SessionRecord] = []
        if let data = d.data(forKey: recordsKey), let list = try? JSONDecoder().decode([SessionRecord].self, from: data) {
            records = list
        } else if let old = d.string(forKey: "sessionID") {
            records = [SessionRecord(serverID: old)] // relace z první verze aplikace
        }
        if records.isEmpty { records = [SessionRecord(serverID: Connection.makeSessionID())] }
        let selected = min(max(d.integer(forKey: selectedKey), 0), records.count - 1)
        return (records, selected)
    }

    static func save(_ records: [SessionRecord], selected: Int) {
        let d = UserDefaults.standard
        if let data = try? JSONEncoder().encode(records) { d.set(data, forKey: recordsKey) }
        d.set(selected, forKey: selectedKey)
    }

    /// Relace zavřených karet, které na Macu ještě běží (karta se zavřela bez spojení).
    static var pendingKills: [String] {
        get { UserDefaults.standard.stringArray(forKey: pendingKillsKey) ?? [] }
        set { UserDefaults.standard.set(Array(newValue.suffix(20)), forKey: pendingKillsKey) }
    }
}
