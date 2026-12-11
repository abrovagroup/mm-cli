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
    let sessionTitle: String
    @State var sessionTone: Tone
    var onToneChange: (Tone) -> Void
    var onHostsChange: ([String]) -> Void
    var onEditDeadZone: () -> Void
    var onGestures: () -> Void
    var onDone: () -> Void

    @State private var hostsText = ""
    @State private var notificationsDenied = false
    @Environment(\.openURL) private var openURL

    private var theme: TerminalTheme {
        _ = prefs.appearance
        return Theme.palette(for: sessionTone)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Vzhled", selection: $prefs.appearance) {
                        Text("Tmavý").tag("dark")
                        Text("Světlý").tag("light")
                        Text("Podle systému").tag("system")
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color(uiColor: theme.fill))
                } header: {
                    sectionHeader("Vzhled")
                } footer: {
                    Text("U světlého vzhledu přepni i Claude na světlý motiv příkazem /theme.")
                }

                Section {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 12) {
                        ForEach(Tone.all, id: \.id) { tone in
                            ToneSwatch(tone: tone, selected: tone == sessionTone)
                                .onTapGesture {
                                    sessionTone = tone
                                    onToneChange(tone)
                                    Haptics.select()
                                }
                        }
                    }
                    .padding(.vertical, 6)
                    .listRowBackground(Color(uiColor: theme.fill))
                } header: {
                    sectionHeader("Barva relace \(sessionTitle)")
                } footer: {
                    Text("Každá relace má vlastní barvu jako projekty v Mailu. Změníš ji i podržením spodní lišty.")
                }

                Section {
                    Toggle("Levý horní roh nechat prázdný", isOn: $prefs.deadZoneEnabled)
                    if prefs.deadZoneEnabled {
                        Button {
                            onEditDeadZone()
                        } label: {
                            HStack {
                                Label("Vyznačit rozbité místo", systemImage: "rectangle.dashed")
                                Spacer()
                                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                            }
                        }
                    }
                } header: {
                    sectionHeader("Rozbitý displej")
                } footer: {
                    Text("Do rohu se nic nevykreslí: titulek je vpravo, terminál začíná pod ním a okna zespodu nesahají výš.")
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
                    sectionHeader("Terminál")
                } footer: {
                    Text("Písmo jde měnit i přímo v terminálu, roztažením nebo stažením dvěma prsty.")
                }

                Section {
                    Toggle("Hmatová odezva", isOn: $prefs.haptics)
                    Toggle("Klávesnice hned po otevření", isOn: $prefs.keyboardOnLaunch)
                    Toggle("Zpráva z okna Napsat se i odešle", isOn: $prefs.composerSendsReturn)
                    Button {
                        onGestures()
                    } label: {
                        HStack {
                            Label("Všechna gesta", systemImage: "hand.draw")
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                    }
                } header: {
                    sectionHeader("Ovládání")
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
                    sectionHeader("Oznámení")
                } footer: {
                    Text("V jiné relaci se ukáže bublina dole, s aplikací na pozadí oznámení iOS. Po zamčení telefonu iOS aplikaci za chvíli uspí a oznámení přestanou chodit.")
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
                    sectionHeader("Připojení")
                } footer: {
                    Text("Adresy se zkouší všechny najednou, použije se první, která odpoví.")
                }

                Section {
                    LabeledContent("Verze", value: Self.version)
                }
            }
            .scrollContentBackground(.hidden)
            .background(SheetBackground())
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

    private func sectionHeader(_ text: String) -> some View {
        Text(text).font(.footnote.weight(.semibold)).textCase(nil)
    }

    static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(short) (\(build))"
    }
}

/// Vzorek tónu: dlaždice se světlem a název.
private struct ToneSwatch: View {
    let tone: Tone
    let selected: Bool

    var body: some View {
        VStack(spacing: 6) {
            TileView(item: SessionItem(id: tone.id, title: tone.name, subtitle: "", tone: tone, indicator: .idle,
                                       attention: false, closable: false, symbol: selected ? "checkmark" : nil), size: 46)
                .overlay(
                    RoundedRectangle(cornerRadius: 46 * 0.3 + 4, style: .continuous)
                        .strokeBorder(Color(uiColor: tone.accent(dark: Theme.isDark)), lineWidth: selected ? 2 : 0)
                        .padding(-4)
                )
            Text(tone.name)
                .font(.caption.weight(selected ? .semibold : .regular))
                .foregroundStyle(selected ? .primary : .secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Barva \(tone.name)")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// Ukázka plochy terminálu ve zvoleném vzhledu a velikosti písma (písmo terminálu jen tady).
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
        .background(Color(uiColor: theme.background), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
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

    private var theme: TerminalTheme { Theme.current }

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
                    Text("Klepnutím se příkaz spustí v aktuální relaci. Tahem doprava nebo podržením ho upravíš, tahem doleva smažeš.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(SheetBackground())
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
