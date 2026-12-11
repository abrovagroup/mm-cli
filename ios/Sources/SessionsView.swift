import SwiftUI
import UIKit

/// Data přehledu relací, hlavní obrazovka je průběžně obnovuje (stav Clauda, složka, spojení).
@MainActor
final class SessionsModel: ObservableObject {
    struct Actions {
        var select: (String) -> Void = { _ in }
        var close: (String) -> Void = { _ in }
        var rename: (String, String?) -> Void = { _, _ in }
        var setTone: (String, Tone) -> Void = { _, _ in }
        var duplicate: (String) -> Void = { _ in }
        var restart: (String) -> Void = { _ in }
        var move: (IndexSet, Int) -> Void = { _, _ in }
        var newSession: (_ directory: String?, _ command: String?) -> Void = { _, _ in }
        var snippets: () -> Void = {}
        var settings: () -> Void = {}
        var gestures: () -> Void = {}
        var reconnect: () -> Void = {}
    }

    @Published var items: [SessionItem] = []
    @Published var currentID = ""
    @Published var macLine = ""
    @Published var recentDirectories: [String] = []
    @Published var canDuplicate: Set<String> = []
    @Published var names: [String: String] = [:]
    var actions = Actions()
}

/// Přehled relací jako seznam pošty v Mailu: velký titulek, dlaždice, tah doleva zavře,
/// tah doprava přejmenuje, podržení nabídne další. Dole rychlé spuštění nové relace.
struct SessionsView: View {
    @ObservedObject var model: SessionsModel
    @ObservedObject private var prefs = Preferences.shared
    @State private var renaming: SessionItem?
    @State private var newName = ""

    private var theme: TerminalTheme { Theme.current }
    private var accent: Color { Color(uiColor: theme.accent) }

    var body: some View {
        List {
            Section {
                ForEach(model.items, id: \.id) { item in
                    row(item)
                }
                .onMove { model.actions.move($0, $1) }
            } header: {
                header
            }

            Section {
                HStack(spacing: 10) {
                    QuickStart(title: "Terminál", symbol: "terminal", tone: .graphite) {
                        model.actions.newSession(nil, nil)
                    }
                    QuickStart(title: "Claude", symbol: "asterisk", tone: .ruby) {
                        model.actions.newSession(nil, "claude")
                    }
                    QuickStart(title: "Pokračovat", symbol: "arrow.uturn.forward", tone: .amber) {
                        model.actions.newSession(nil, "claude --continue")
                    }
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                .listRowBackground(Color.clear)
            } header: {
                sectionTitle("Nová relace")
            }

            if !model.recentDirectories.isEmpty {
                Section {
                    ForEach(model.recentDirectories.prefix(5), id: \.self) { directory in
                        folderRow(directory)
                    }
                } header: {
                    sectionTitle("Nedávné složky")
                }
            }

            Section {
                HStack(spacing: 10) {
                    FooterButton(title: "Příkazy", symbol: "bolt") { model.actions.snippets() }
                    FooterButton(title: "Gesta", symbol: "hand.draw") { model.actions.gestures() }
                    FooterButton(title: "Nastavení", symbol: "gearshape") { model.actions.settings() }
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 16, trailing: 0))
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(SheetBackground())
        .tint(accent)
        .environment(\.colorScheme, theme.isDark ? .dark : .light)
        .alert("Název relace", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField(renaming?.title ?? "", text: $newName)
            Button("Zrušit", role: .cancel) { renaming = nil }
            Button("Uložit") {
                if let item = renaming { model.actions.rename(item.id, newName) }
                renaming = nil
            }
        } message: {
            Text("Prázdný název: automaticky podle složky a příkazu.")
        }
    }

    private var header: some View {
        HStack(alignment: .lastTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Relace")
                    .font(.system(size: 32, weight: .bold))
                    .foregroundStyle(Color(uiColor: theme.foreground))
                Text(model.macLine)
                    .font(.subheadline)
                    .foregroundStyle(Color(uiColor: theme.secondaryText))
            }
            Spacer()
            EditButton()
                .font(.body.weight(.semibold))
        }
        .textCase(nil)
        .padding(.top, 18)
        .padding(.bottom, 8)
        .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Color(uiColor: theme.tertiaryText))
            .textCase(nil)
    }

    private func row(_ item: SessionItem) -> some View {
        let current = item.id == model.currentID
        return Button {
            model.actions.select(item.id)
        } label: {
            HStack(spacing: 12) {
                TileView(item: item, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color(uiColor: theme.foreground))
                        .lineLimit(1)
                    if !item.subtitle.isEmpty {
                        Text(item.subtitle)
                            .font(.footnote)
                            .foregroundStyle(Color(uiColor: theme.secondaryText))
                            .lineLimit(1)
                            .truncationMode(.head)
                    }
                }
                Spacer(minLength: 8)
                if current {
                    Image(systemName: "checkmark")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(Color(uiColor: item.tone.accent(dark: theme.isDark)))
                }
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .listRowBackground(current ? Color(uiColor: theme.strongFill) : Color(uiColor: theme.fill))
        .accessibilityAddTraits(current ? .isSelected : [])
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            if item.closable {
                Button(role: .destructive) { model.actions.close(item.id) } label: {
                    Label("Zavřít", systemImage: "xmark")
                }
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button { startRename(item) } label: {
                Label("Přejmenovat", systemImage: "pencil")
            }
            .tint(Color(uiColor: item.tone.fill(dark: theme.isDark)))
        }
        .contextMenu {
            Button { startRename(item) } label: { Label("Přejmenovat", systemImage: "pencil") }
            Menu {
                ForEach(Tone.all, id: \.id) { tone in
                    Button {
                        model.actions.setTone(item.id, tone)
                    } label: {
                        if tone == item.tone { Label(tone.name, systemImage: "checkmark") } else { Text(tone.name) }
                    }
                }
            } label: {
                Label("Barva", systemImage: "paintpalette")
            }
            if item.closable {
                if model.canDuplicate.contains(item.id) {
                    Button { model.actions.duplicate(item.id) } label: {
                        Label("Nová relace ve stejné složce", systemImage: "plus.square.on.square")
                    }
                }
                Button { model.actions.restart(item.id) } label: {
                    Label("Restartovat shell", systemImage: "arrow.counterclockwise")
                }
                Button(role: .destructive) { model.actions.close(item.id) } label: {
                    Label("Zavřít relaci", systemImage: "xmark")
                }
            }
        }
    }

    private func folderRow(_ directory: String) -> some View {
        Menu {
            Button { model.actions.newSession(directory, "claude") } label: {
                Label("Claude v této složce", systemImage: "asterisk")
            }
            Button { model.actions.newSession(directory, "claude --continue") } label: {
                Label("Claude: pokračovat", systemImage: "arrow.uturn.forward")
            }
            Button { model.actions.newSession(directory, nil) } label: {
                Label("Terminál v této složce", systemImage: "terminal")
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "folder.fill")
                    .font(.body)
                    .foregroundStyle(accent)
                    .frame(width: 40)
                VStack(alignment: .leading, spacing: 1) {
                    Text(TerminalSession.folderName(directory))
                        .font(.body.weight(.medium))
                        .foregroundStyle(Color(uiColor: theme.foreground))
                    if TerminalSession.displayPath(directory) != TerminalSession.folderName(directory) {
                        Text(TerminalSession.displayPath(directory))
                            .font(.footnote)
                            .foregroundStyle(Color(uiColor: theme.secondaryText))
                            .lineLimit(1)
                            .truncationMode(.head)
                    }
                }
                Spacer()
                Image(systemName: "plus")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(Color(uiColor: theme.tertiaryText))
            }
            .contentShape(Rectangle())
        }
        .listRowBackground(Color(uiColor: theme.fill))
    }

    private func startRename(_ item: SessionItem) {
        newName = model.names[item.id] ?? ""
        renaming = item
    }
}

/// Dlaždice relace (SwiftUI): stejná jako ve spodní liště.
struct TileView: View {
    let item: SessionItem
    var size: CGFloat = 40

    var body: some View {
        let (a, b, c) = item.tone.tile
        let shape = RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
        ZStack(alignment: .topTrailing) {
            shape
                .fill(RadialGradient(stops: [
                    .init(color: Color(uiColor: UIColor(hex: a)), location: 0),
                    .init(color: Color(uiColor: UIColor(hex: b)), location: 0.48),
                    .init(color: Color(uiColor: UIColor(hex: c)), location: 1),
                ], center: UnitPoint(x: 0.22, y: 0.08), startRadius: 0, endRadius: size * 1.4))
                .overlay(shape.strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
                .overlay {
                    if let symbol = item.symbol {
                        Image(systemName: symbol).font(.system(size: size * 0.42, weight: .bold)).foregroundStyle(.white)
                    } else {
                        Text(item.monogram).font(.system(size: size * 0.46, weight: .semibold)).foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.25), radius: 1, y: 1)
                    }
                }
                .shadow(color: .black.opacity(0.3), radius: 6, y: 4)
            let (color, _) = SessionTileView.badge(for: item)
            if let color {
                Circle()
                    .fill(Color(uiColor: color))
                    .frame(width: 11, height: 11)
                    .overlay(Circle().strokeBorder(Color(uiColor: Theme.current.background), lineWidth: 2))
                    .offset(x: 3, y: -3)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Velká skleněná karta rychlého spuštění.
private struct QuickStart: View {
    let title: String
    let symbol: String
    let tone: Tone
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                TileView(item: SessionItem(id: title, title: title, subtitle: "", tone: tone, indicator: .idle,
                                           attention: false, closable: false, symbol: symbol), size: 36)
                Text(title)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color(uiColor: Theme.current.foreground))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(Color(uiColor: Theme.current.fill), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel("Nová relace: \(title)")
    }
}

private struct FooterButton: View {
    let title: String
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: symbol).font(.body.weight(.semibold))
                Text(title).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(Color(uiColor: Theme.current.foreground))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 11)
            .background(Color(uiColor: Theme.current.fill), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(PressableStyle())
    }
}

/// Stisk lehce zmenší (jako tlačítka v Mailu).
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// Pozadí listu: na iOS 26 nechá prosvítat systémové sklo, dřív matný materiál.
struct SheetBackground: View {
    var body: some View {
        if #available(iOS 26.0, *) {
            Color.clear
        } else {
            Rectangle().fill(.ultraThinMaterial)
        }
    }
}

// MARK: - Gesta

struct GesturesView: View {
    var onDone: () -> Void
    private var theme: TerminalTheme { Theme.current }

    private struct Item: Identifiable {
        let symbol: String
        let title: String
        let detail: String
        var id: String { title }
    }

    private let groups: [(String, [Item])] = [
        ("Relace", [
            Item(symbol: "arrow.left.and.right", title: "Tah do strany po spodní liště",
                 detail: "Další nebo předchozí relace, obrazovka jede s prstem."),
            Item(symbol: "rectangle.lefthalf.inset.filled.arrow.left", title: "Tah od okraje displeje",
                 detail: "Od pravého okraje další relace, od levého předchozí."),
            Item(symbol: "arrow.up", title: "Tah nahoru po spodní liště", detail: "Přehled všech relací."),
            Item(symbol: "hand.tap", title: "Podržení spodní lišty nebo titulku", detail: "Přejmenovat, barva, restartovat, zavřít."),
            Item(symbol: "arrow.left", title: "V přehledu tah doleva", detail: "Zavřít relaci."),
            Item(symbol: "arrow.right", title: "V přehledu tah doprava", detail: "Přejmenovat relaci."),
        ]),
        ("Terminál", [
            Item(symbol: "hand.point.up.left", title: "Klepnutí", detail: "Klávesnice."),
            Item(symbol: "chevron.down", title: "Dvěma prsty dolů nebo tah dolů po liště kláves", detail: "Schovat klávesnici."),
            Item(symbol: "chevron.up", title: "Dvěma prsty nahoru", detail: "Klávesnice, u konverzace okno Napsat."),
            Item(symbol: "arrow.left.arrow.right", title: "Dvěma prsty do strany", detail: "Další nebo předchozí relace."),
            Item(symbol: "hand.pinch", title: "Roztažení a stažení", detail: "Velikost písma."),
            Item(symbol: "text.cursor", title: "Podržení textu", detail: "Výběr a kopírování."),
        ]),
        ("Ovládání", [
            Item(symbol: "square.and.pencil", title: "Podržení Napsat", detail: "Akce: fotka, příkazy, Claude."),
            Item(symbol: "keyboard", title: "Tah po přepínači Čtení a Terminál", detail: "Přepne zobrazení konverzace."),
            Item(symbol: "arrow.up.arrow.down", title: "Podržení šipky na liště kláves", detail: "Opakuje se."),
            Item(symbol: "bell", title: "Bublina dole", detail: "Klepnutím do relace, tahem dolů pryč."),
        ]),
    ]

    var body: some View {
        NavigationStack {
            List {
                ForEach(groups, id: \.0) { group in
                    Section {
                        ForEach(group.1) { item in
                            HStack(alignment: .top, spacing: 14) {
                                Image(systemName: item.symbol)
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(Color(uiColor: theme.accent))
                                    .frame(width: 28)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title).font(.body.weight(.semibold))
                                    Text(item.detail).font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 2)
                            .listRowBackground(Color(uiColor: theme.fill))
                        }
                    } header: {
                        Text(group.0).font(.footnote.weight(.semibold)).textCase(nil)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(SheetBackground())
            .navigationTitle("Gesta")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Hotovo", action: onDone) }
            }
        }
        .tint(Color(uiColor: theme.accent))
        .preferredColorScheme(theme.isDark ? .dark : .light)
    }
}
