import SwiftUI
import UIKit
import UserNotifications

// MARK: - Nastavení

struct SettingsView: View {
    @ObservedObject var prefs = Preferences.shared
    let macName: String
    let route: String
    let defaultHosts: [String]
    let currentHosts: [String]
    var onHostsChange: ([String]) -> Void
    var onDone: () -> Void

    @State private var hostsText = ""
    @State private var notificationsDenied = false
    @Environment(\.openURL) private var openURL

    private var theme: TerminalTheme { Theme.all.first { $0.id == prefs.themeID } ?? Theme.graphite }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 10) {
                        ForEach(Theme.all, id: \.id) { option in
                            ThemeCard(theme: option, selected: option.id == prefs.themeID)
                                .onTapGesture {
                                    prefs.themeID = option.id
                                }
                                .accessibilityAddTraits(option.id == prefs.themeID ? [.isButton, .isSelected] : .isButton)
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
                } header: {
                    Text("Motiv")
                } footer: {
                    Text("U světlého motivu přepni i Claude na světlý vzhled příkazem /theme.")
                }

                Section {
                    TerminalPreview(theme: theme, size: prefs.fontSize)
                        .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Velikost písma")
                            Spacer()
                            Text("\(prefs.fontSize, specifier: "%.1f") b")
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Slider(value: $prefs.fontSize, in: Preferences.minFont...Preferences.maxFont, step: 0.5)
                    }
                    Picker("Kurzor", selection: $prefs.cursorShape) {
                        Text("Čára").tag("bar")
                        Text("Blok").tag("block")
                        Text("Podtržítko").tag("underline")
                    }
                    .pickerStyle(.segmented)
                    Toggle("Blikající kurzor", isOn: $prefs.cursorBlinks)
                } header: {
                    Text("Terminál")
                } footer: {
                    Text("Písmo jde měnit i přímo v terminálu, roztažením nebo stažením dvěma prsty.")
                }

                Section {
                    Toggle("Hmatová odezva", isOn: $prefs.haptics)
                    Toggle("Klávesnice hned po otevření", isOn: $prefs.keyboardOnLaunch)
                    Toggle("Zpráva z okna Napsat se i odešle", isOn: $prefs.composerSendsReturn)
                } header: {
                    Text("Ovládání")
                }

                Section {
                    Toggle("Claude dokončil nebo čeká na odpověď", isOn: $prefs.notifyClaude)
                    Toggle("Doběhl dlouhý příkaz", isOn: $prefs.notifyCommands)
                    if prefs.notifyCommands {
                        Stepper(value: $prefs.commandThreshold, in: 5...600, step: 5) {
                            HStack {
                                Text("Dlouhý příkaz")
                                Spacer()
                                Text("od \(prefs.commandThreshold) s").foregroundStyle(.secondary).monospacedDigit()
                            }
                        }
                    }
                    if notificationsDenied {
                        Button("Povolit oznámení v Nastavení iOS") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        }
                    }
                } header: {
                    Text("Oznámení")
                } footer: {
                    Text("V jiné kartě se ukáže bublina, s aplikací na pozadí oznámení iOS. Po zamčení telefonu iOS aplikaci za chvíli uspí a oznámení přestanou chodit.")
                }

                Section {
                    LabeledContent("Mac", value: macName)
                    LabeledContent("Spojení", value: route)
                    TextField("Adresy Macu", text: $hostsText, axis: .vertical)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .lineLimit(2...6)
                    Button("Uložit adresy") {
                        let list = hostsText.split(whereSeparator: { $0 == "," || $0 == " " || $0 == "\n" }).map(String.init)
                        onHostsChange(list)
                    }
                    Button("Obnovit výchozí") {
                        hostsText = defaultHosts.joined(separator: "\n")
                        onHostsChange([])
                    }
                } header: {
                    Text("Připojení")
                } footer: {
                    Text("Adresy se zkouší všechny najednou, použije se první, která odpoví.")
                }

                Section {
                    GestureRow(symbol: "hand.tap", text: "Klepnutí na terminál: klávesnice")
                    GestureRow(symbol: "keyboard.chevron.compact.down", text: "Dvěma prsty dolů: schovat klávesnici")
                    GestureRow(symbol: "arrow.left.arrow.right", text: "Dvěma prsty do strany: další nebo předchozí karta")
                    GestureRow(symbol: "hand.pinch", text: "Dvěma prsty roztáhnout nebo stáhnout: velikost písma")
                    GestureRow(symbol: "text.cursor", text: "Podržení textu: výběr a kopírování")
                    GestureRow(symbol: "hand.point.up.left", text: "Podržení karty: přejmenovat, restartovat, zavřít")
                    GestureRow(symbol: "plus.circle", text: "Podržení +: karta s Claudem nebo v naposledy použité složce")
                    GestureRow(symbol: "arrow.up.arrow.down", text: "Podržení šipky na liště: opakuje se")
                } header: {
                    Text("Gesta")
                }

                Section {
                    LabeledContent("Verze", value: Self.version)
                }
            }
            .navigationTitle("Nastavení")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Hotovo", action: onDone)
                }
            }
        }
        .tint(Color(uiColor: theme.accent))
        .preferredColorScheme(theme.isDark ? .dark : .light)
        .onAppear { hostsText = currentHosts.joined(separator: "\n") }
        .task {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            notificationsDenied = settings.authorizationStatus == .denied
        }
    }

    static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(short) (\(build))"
    }
}

private struct GestureRow: View {
    let symbol: String
    let text: String

    var body: some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: symbol).foregroundStyle(.tint)
        }
    }
}

/// Náhled motivu: kousek terminálu (písmo terminálu) a název motivu (systémové písmo).
private struct ThemeCard: View {
    let theme: TerminalTheme
    let selected: Bool

    var body: some View {
        VStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Circle().fill(Color(uiColor: Theme.online)).frame(width: 5, height: 5)
                    Capsule().fill(Color(uiColor: theme.foreground).opacity(0.5)).frame(width: 26, height: 4)
                }
                Capsule().fill(Color(uiColor: UIColor(hex: theme.ansiHex[2]))).frame(width: 40, height: 4)
                Capsule().fill(Color(uiColor: UIColor(hex: theme.ansiHex[4]))).frame(width: 30, height: 4)
                Capsule().fill(Color(uiColor: theme.foreground).opacity(0.8)).frame(width: 46, height: 4)
                HStack(spacing: 3) {
                    Capsule().fill(Color(uiColor: theme.foreground).opacity(0.6)).frame(width: 14, height: 4)
                    RoundedRectangle(cornerRadius: 1).fill(Color(uiColor: theme.caret)).frame(width: 2, height: 8)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .topLeading)
            .background(Color(uiColor: theme.background), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(selected ? Color(uiColor: theme.accent) : Color.primary.opacity(0.12), lineWidth: selected ? 2 : 1)
            )
            Text(theme.name)
                .font(.footnote.weight(selected ? .semibold : .regular))
                .foregroundStyle(selected ? .primary : .secondary)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Motiv \(theme.name)")
    }
}

/// Ukázka plochy terminálu ve zvoleném motivu a velikosti písma.
private struct TerminalPreview: View {
    let theme: TerminalTheme
    let size: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            (Text("~/Desktop ").foregroundColor(Color(uiColor: UIColor(hex: theme.ansiHex[4])))
                + Text("% ").foregroundColor(Color(uiColor: theme.foreground))
                + Text("claude").foregroundColor(Color(uiColor: theme.foreground)))
            (Text("✳ ").foregroundColor(Color(uiColor: theme.accent))
                + Text("Hotovo, testy prošly.").foregroundColor(Color(uiColor: theme.foreground)))
            Text("  12 souborů změněno").foregroundColor(Color(uiColor: UIColor(hex: theme.ansiHex[2])))
        }
        .font(.system(size: size, design: .monospaced))
        .lineLimit(1)
        .minimumScaleFactor(0.5)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: theme.background), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityHidden(true)
    }
}

// MARK: - Příkazy

struct SnippetsView: View {
    @ObservedObject var prefs = Preferences.shared
    /// Příkaz a jestli ho i spustit.
    var onRun: (String, Bool) -> Void
    var onDone: () -> Void

    @State private var editing: Snippet?

    private var theme: TerminalTheme { Theme.all.first { $0.id == prefs.themeID } ?? Theme.graphite }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    builtin("Spustit Claude", "claude", symbol: "asterisk")
                    builtin("Pokračovat v poslední konverzaci", "claude --continue", symbol: "arrow.uturn.forward")
                    builtin("Vybrat starší konverzaci", "claude --resume", symbol: "clock.arrow.circlepath")
                } header: {
                    Text("Claude")
                }

                Section {
                    ForEach(prefs.snippets) { snippet in
                        Button {
                            onRun(snippet.command, snippet.run)
                        } label: {
                            SnippetLabel(title: snippet.title.isEmpty ? snippet.command : snippet.title,
                                         command: snippet.command, symbol: snippet.run ? "play.fill" : "text.insert")
                        }
                        .swipeActions(edge: .leading) {
                            Button("Upravit") { editing = snippet }.tint(.indigo)
                        }
                        .contextMenu {
                            Button("Upravit", systemImage: "pencil") { editing = snippet }
                            Button("Smazat", systemImage: "trash", role: .destructive) {
                                prefs.snippets.removeAll { $0.id == snippet.id }
                            }
                        }
                    }
                    .onDelete { prefs.snippets.remove(atOffsets: $0) }
                    .onMove { prefs.snippets.move(fromOffsets: $0, toOffset: $1) }

                    Button {
                        editing = Snippet(title: "", command: "")
                    } label: {
                        Label("Přidat příkaz", systemImage: "plus")
                    }
                } header: {
                    Text("Moje příkazy")
                } footer: {
                    Text("Klepnutím se příkaz spustí v aktuální kartě. Podržením nebo tažením doprava ho upravíš.")
                }
            }
            .navigationTitle("Příkazy")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { EditButton() }
                ToolbarItem(placement: .confirmationAction) { Button("Hotovo", action: onDone) }
            }
            .sheet(item: $editing) { snippet in
                SnippetEditor(snippet: snippet) { saved in
                    if let index = prefs.snippets.firstIndex(where: { $0.id == saved.id }) {
                        prefs.snippets[index] = saved
                    } else {
                        prefs.snippets.append(saved)
                    }
                }
            }
        }
        .tint(Color(uiColor: theme.accent))
        .preferredColorScheme(theme.isDark ? .dark : .light)
    }

    private func builtin(_ title: String, _ command: String, symbol: String) -> some View {
        Button {
            onRun(command, true)
        } label: {
            SnippetLabel(title: title, command: command, symbol: symbol)
        }
    }
}

private struct SnippetLabel: View {
    let title: String
    let command: String
    let symbol: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.footnote.weight(.bold))
                .foregroundStyle(.tint)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(.primary)
                if title != command {
                    Text(command).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
    }
}

private struct SnippetEditor: View {
    @State var snippet: Snippet
    var onSave: (Snippet) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Název (nepovinné)", text: $snippet.title)
                    TextField("Příkaz", text: $snippet.command, axis: .vertical)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .lineLimit(1...5)
                } footer: {
                    Text("Například: cd ~/Desktop/Appky && claude")
                }
                Section {
                    Toggle("Hned spustit (Enter)", isOn: $snippet.run)
                } footer: {
                    Text("Vypnuté: příkaz se jen napíše a můžeš ho před spuštěním upravit.")
                }
            }
            .navigationTitle(snippet.command.isEmpty ? "Nový příkaz" : "Upravit příkaz")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Zrušit") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Uložit") {
                        onSave(snippet)
                        dismiss()
                    }
                    .disabled(snippet.command.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
