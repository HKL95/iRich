import IRichCore
import SwiftUI

// MARK: Parts

/// A group of settings drawn as one card: a title, then pictures to tap.
private struct SettingCard<Content: View>: View {
    var title: LocalizedStringKey
    var footer: LocalizedStringKey?
    @ViewBuilder var content: Content

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 14) {
                CardTitle(title)
                content
            }
            .padding(.vertical, 6)
        } footer: { if let footer { Text(footer) } }
        .listRowBackground(Color.cardRow)
    }
}

/// One choice shown as a small picture with its name under it. The chosen one has a ring.
private struct ChoiceTile<Art: View>: View {
    var title: LocalizedStringKey
    var isChosen: Bool
    var height: CGFloat = 64
    var choose: () -> Void
    @ViewBuilder var art: Art

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14), accent = Layout.shared.accentColor
        Button { Layout.shared.animate(choose) } label: {
            VStack(spacing: 6) {
                art
                    .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
                    .background(Color.tileFill)
                    .clipShape(shape)
                    .overlay { shape.strokeBorder(isChosen ? accent : .clear, lineWidth: 3) }
                Text(title).font(.caption.weight(isChosen ? .semibold : .regular)).foregroundStyle(isChosen ? accent : .primary)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(title)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// Something that is on or off, as a tile that lights up.
private struct SwitchTile: View {
    var title: LocalizedStringKey
    var icon: String
    @Binding var isOn: Bool

    var body: some View {
        let accent = Layout.shared.accentColor
        Button { Layout.shared.animate { isOn.toggle() } } label: {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.title2).frame(height: 30)
                Text(title).font(.caption).multilineTextAlignment(.center).lineLimit(3, reservesSpace: true).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .padding(.horizontal, 4)
            .foregroundStyle(isOn ? .white : .primary)
            .background(isOn ? accent : Color.tileFill, in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(title)
        .accessibilityAddTraits(isOn ? [.isToggle, .isSelected] : .isToggle)
    }
}

/// A few choices side by side.
private struct Chips<Value: Hashable>: View {
    var choices: [(value: Value, title: LocalizedStringKey)]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 8) {
            ForEach(choices, id: \.value) { choice in
                let isOn = selection == choice.value
                Button { Layout.shared.animate { selection = choice.value } } label: {
                    Text(choice.title).font(.subheadline).lineLimit(1).minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .padding(.horizontal, 4)
                        .foregroundStyle(isOn ? .white : .primary)
                        .background(isOn ? Layout.shared.accentColor : Color.tileFill, in: Capsule())
                }
                .buttonStyle(PressStyle())
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }
}

/// A grey bar standing for a line of text in a drawing.
private struct Line: View {
    var width: CGFloat
    var body: some View { Capsule().fill(Color.secondary.opacity(0.45)).frame(width: width, height: 5) }
}

// MARK: Layout and look

/// A small picture of the app that follows every choice on the page.
private struct PhonePreview: View {
    @Environment(Store.self) private var store

    var body: some View {
        let layout = Layout.shared, density = layout.density
        let badge = density.badge * 0.7
        let samples = Array(store.db.topCategories(.expense).prefix(2))
        VStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                Text("This month").font(.caption2)
                Text(verbatim: "1,234.56").font(.headline)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(layout.accentColor.gradient, in: RoundedRectangle(cornerRadius: 12))
            VStack(spacing: 0) {
                ForEach(samples) { category in
                    HStack(spacing: 8) {
                        IconBadge(icon: category.icon, color: category.color, size: badge)
                        Text(category.name).font(.caption).lineLimit(1)
                        Spacer()
                        Text(verbatim: "-12.50").font(.caption.monospacedDigit())
                    }
                    .padding(.vertical, density.inset * 0.5)
                }
            }
            .padding(.horizontal, 10)
            .background(Color.cardFill, in: RoundedRectangle(cornerRadius: 12))
            HStack {
                ForEach(layout.tabs, id: \.self) { tab in
                    Image(systemName: tab.icon).font(.caption)
                        .foregroundStyle(tab == layout.startTab ? layout.accentColor : .secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical, 6)
            .background(.regularMaterial, in: Capsule())
        }
        .padding(8)
        .frame(width: 230)
        .background {
            if layout.backdrop == .standard { Color(.systemGroupedBackground) }
            else { WallpaperArt(backdrop: layout.backdrop, look: layout.wallpaper, isTile: true) }
        }
        .clipShape(RoundedRectangle(cornerRadius: 22))
        .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(Color(.separator), lineWidth: 1) }
        .fontDesign(layout.font.design)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview")
    }
}

struct LayoutView: View {
    /// Where a tile leads. Links side by side in one row would all open at once, so tiles are buttons.
    private enum Place: String, Hashable { case wallpaper, records, accounts, statistics }

    @State private var opened: Place?
    @State private var resetting = false

    var body: some View {
        @Bindable var layout = Layout.shared
        List { Group {
            SettingCard(title: "Colour") { AccentRow(selection: $layout.accent) }
            SettingCard(title: "Icons") {
                HStack(spacing: 8) {
                    ForEach(Layout.Icons.allCases, id: \.self) { style in
                        ChoiceTile(title: style.title, isChosen: layout.icons == style) { layout.icons = style } art: {
                            IconBadge(icon: "fork.knife", color: "orange", size: 38, style: style)
                        }
                    }
                }
            }
            SettingCard(title: "Row size") {
                HStack(spacing: 8) {
                    ForEach(Layout.Density.allCases, id: \.self) { density in
                        ChoiceTile(title: density.title, isChosen: layout.density == density, height: 76) { layout.density = density } art: {
                            VStack(spacing: density.inset * 0.8) {
                                ForEach(0..<(density == .compact ? 4 : density == .regular ? 3 : 2), id: \.self) { _ in
                                    HStack(spacing: 6) {
                                        Circle().fill(layout.accentColor.opacity(0.6)).frame(width: density.badge * 0.35, height: density.badge * 0.35)
                                        Line(width: 40)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            SettingCard(title: "Lettering") {
                HStack(spacing: 8) {
                    ForEach(Layout.Lettering.allCases, id: \.self) { font in
                        ChoiceTile(title: font.title, isChosen: layout.font == font) { layout.font = font } art: {
                            Text(verbatim: "Aa 12").font(.title2.weight(.semibold)).fontDesign(font.design ?? .default)
                        }
                    }
                }
            }
            SettingCard(title: "Background and motion") {
                HStack(spacing: 10) {
                    Button { opened = .wallpaper } label: {
                        HStack(spacing: 10) {
                            WallpaperArt(backdrop: layout.backdrop, look: layout.wallpaper, isTile: true)
                                .frame(width: 48, height: 64).clipShape(RoundedRectangle(cornerRadius: 10))
                                .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Color(.separator)) }
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Wallpaper").font(.subheadline.weight(.semibold))
                                Text(layout.backdrop.title).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityIdentifier("wallpaper")
                    SwitchTile(title: "Animations", icon: "sparkles", isOn: $layout.animates).frame(width: 100)
                }
            }
            SettingCard(title: "New record") {
                HStack(spacing: 8) {
                    ChoiceTile(title: "All in groups", isChosen: layout.groupsCategories, height: 84) { layout.groupsCategories = true } art: {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(["orange", "blue"], id: \.self) { colour in
                                HStack(spacing: 6) { ForEach(0..<4, id: \.self) { _ in RoundedRectangle(cornerRadius: 5).fill(Color.named(colour).opacity(0.7)).frame(width: 17, height: 17) } }
                                Line(width: 46)
                            }
                        }
                    }
                    ChoiceTile(title: "Main categories first", isChosen: !layout.groupsCategories, height: 84) { layout.groupsCategories = false } art: {
                        VStack(spacing: 8) {
                            HStack(spacing: 6) { ForEach(["orange", "blue", "pink", "brown"], id: \.self) { RoundedRectangle(cornerRadius: 5).fill(Color.named($0).opacity(0.7)).frame(width: 17, height: 17) } }
                            Line(width: 86)
                            HStack(spacing: 6) { ForEach(0..<3, id: \.self) { _ in Capsule().fill(Color.named("orange").opacity(0.4)).frame(width: 26, height: 12) } }
                        }
                    }
                }
            }
            SettingCard(title: "Cards on each page", footer: "Or press and hold any card on a page. Then drag cards to move them, and pull a bottom corner to resize one.") {
                HStack(spacing: 8) {
                    board(.records, "Records", "list.bullet.rectangle")
                    board(.accounts, "Accounts", "creditcard")
                    board(.statistics, "Statistics", "chart.pie")
                }
            }
            SettingCard(title: "Tab bar", footer: "Tap a tab to open iRich on it. Drag a tab to move it.") { TabArranger() }
            Section { Button("Back to the standard layout", role: .destructive) { resetting = true }.frame(maxWidth: .infinity) }.listRowBackground(Color.cardRow)
        }.listRowBackground(Color.cardRow) }
        .listLook()
        .safeAreaInset(edge: .top, spacing: 0) {
            PhonePreview().padding(.vertical, 8).frame(maxWidth: .infinity)
                .background(layout.backdrop == .standard ? AnyShapeStyle(.bar) : AnyShapeStyle(.ultraThinMaterial))
        }
        .navigationTitle("Layout and look")
        .navigationDestination(item: $opened) { place in
            switch place {
            case .wallpaper: WallpaperView().navigationBarTitleDisplayMode(.inline)
            case .records: CardArranger(board: .records)
            case .accounts: CardArranger(board: .accounts)
            case .statistics: CardArranger(board: .statistics)
            }
        }
        .sensoryFeedback(.selection, trigger: layout.icons)
        .sensoryFeedback(.selection, trigger: layout.density)
        .sensoryFeedback(.selection, trigger: layout.font)
        .confirmationDialog("Go back to the standard layout?", isPresented: $resetting, titleVisibility: .visible) {
            Button("Reset", role: .destructive) { layout.animate { layout.reset() }; CardBoard.records.reset() }
        }
    }

    private func board(_ place: Place, _ title: LocalizedStringKey, _ icon: String) -> some View {
        Button { opened = place } label: {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.title2).foregroundStyle(Layout.shared.accentColor).frame(height: 30)
                Text(title).font(.caption).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, minHeight: 64)
            .background(Color.tileFill, in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(title)
    }
}

/// The tab bar as it is, to rearrange in place.
private struct TabArranger: View {
    var body: some View {
        let layout = Layout.shared
        HStack(spacing: 4) {
            ForEach(layout.tabs, id: \.self) { tab in cell(tab) }
        }
        .padding(4)
        .background(Color.tileFill, in: RoundedRectangle(cornerRadius: 22))
        .sensoryFeedback(.selection, trigger: layout.tabs)
        .sensoryFeedback(.selection, trigger: layout.startTab)
    }

    private func cell(_ tab: Tab) -> some View {
        let layout = Layout.shared, isStart: Bool = tab == layout.startTab
        let tint: Color = isStart ? layout.accentColor : Color.primary
        let fill: Color = isStart ? layout.accentColor.opacity(0.15) : Color.clear
        let traits: AccessibilityTraits = isStart ? [.isButton, .isSelected] : .isButton
        let picture = VStack(spacing: 4) {
            Image(systemName: tab.icon).font(.title3).frame(height: 24)
            Text(tab.title).font(.caption2).lineLimit(1).minimumScaleFactor(0.7)
            Image(systemName: "house.fill").font(.caption2).opacity(isStart ? 1 : 0)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .foregroundStyle(tint)
        .background(fill, in: RoundedRectangle(cornerRadius: 18))
        .contentShape(Rectangle())
        let movable = picture
            .onTapGesture { layout.animate { layout.startTab = tab } }
            .draggable(tab.rawValue)
            .dropDestination(for: String.self) { (items: [String], _: CGPoint) -> Bool in
                guard let name = items.first, let moved = Tab(rawValue: name) else { return false }
                move(moved, to: tab)
                return true
            }
        return movable
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("tab-\(tab.rawValue)")
            .accessibilityAddTraits(traits)
            .accessibilityAction { layout.startTab = tab }
            .accessibilityAction(named: Text("Move left")) { step(tab, -1) }
            .accessibilityAction(named: Text("Move right")) { step(tab, 1) }
    }

    private func move(_ tab: Tab, to place: Tab) {
        let layout = Layout.shared
        guard tab != place, let from = layout.tabs.firstIndex(of: tab), let to = layout.tabs.firstIndex(of: place) else { return }
        layout.animate { layout.tabs.move(fromOffsets: [from], toOffset: to > from ? to + 1 : to) }
    }

    private func step(_ tab: Tab, _ by: Int) {
        let tabs = Layout.shared.tabs
        guard let i = tabs.firstIndex(of: tab), tabs.indices.contains(i + by) else { return }
        move(tab, to: tabs[i + by])
    }
}

private struct AccentRow: View {
    @Binding var selection: String
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 5), spacing: 12) {
            ForEach(Layout.accents, id: \.self) { name in
                Button { Layout.shared.animate { selection = name } } label: {
                    Circle().fill(Layout.color(name)).frame(width: 40, height: 40)
                        .overlay { if selection == name { Image(systemName: "checkmark").font(.subheadline.bold()).foregroundStyle(.white) } }
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel(name)
                .accessibilityAddTraits(selection == name ? .isSelected : [])
            }
            ColorPicker("Your own colour", selection: mine, supportsOpacity: false).labelsHidden().frame(width: 40, height: 40)
                .accessibilityIdentifier("own-colour")
        }
    }

    /// Any colour, darkened as far as the white text on it needs.
    private var mine: Binding<Color> {
        Binding(get: { Layout.color(selection) }, set: { new in
            let c = new.resolve(in: EnvironmentValues())
            selection = Readability.hex(Readability.behindWhite([c.red, c.green, c.blue].map(Double.init)))
        })
    }
}

// MARK: Preferences

struct PreferencesView: View {
    @Environment(Store.self) private var store
    @AppStorage("appearance") private var appearance = "system"
    @AppStorage("quickOpen") private var quickOpen = false
    @AppStorage(Locator.key) private var findsPlace = false
    @AppStorage("rowTime") private var showsTime = true
    @AppStorage("rowPlace") private var showsPlace = false
    @AppStorage("rowNoteFirst") private var noteFirst = false
    @AppStorage("keepFilters") private var keepsFilters = false
    @State private var deleting = false

    var body: some View {
        List { Group {
            SettingCard(title: "Appearance") {
                HStack(spacing: 8) {
                    phone("Same as iPhone", "system", [.white, .black])
                    phone("Light", "light", [.white])
                    phone("Dark", "dark", [.black])
                }
            }
            SettingCard(title: "New record") {
                HStack(alignment: .top, spacing: 8) {
                    SwitchTile(title: "Open straight to a new record", icon: "bolt.fill", isOn: $quickOpen)
                    SwitchTile(title: "Fill in the place by itself", icon: "location.fill", isOn: $findsPlace)
                    SwitchTile(title: "Keep search filters", icon: "line.3.horizontal.decrease.circle.fill", isOn: $keepsFilters)
                }
                if findsPlace { Text("iRich looks up where you are when you start a new record. Apple Maps turns the position into a name.").font(.caption).foregroundStyle(.secondary) }
                Text("Default account").font(.subheadline)
                accounts
            }
            SettingCard(title: "In the list of records") {
                record
                HStack(alignment: .top, spacing: 8) {
                    SwitchTile(title: "Show the time", icon: "clock.fill", isOn: $showsTime)
                    SwitchTile(title: "Show the place", icon: "mappin.circle.fill", isOn: $showsPlace)
                    SwitchTile(title: "Show the note before the category", icon: "text.quote", isOn: $noteFirst)
                }
            }
            SettingCard(title: "Month starts on day", footer: "Set the month to start on payday to budget from one salary to the next.") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 4) {
                    ForEach(1..<29, id: \.self) { day in
                        let isOn = store.db.settings.monthStartDay == day
                        Button { store.change { $0.settings.monthStartDay = day } } label: {
                            Text(verbatim: "\(day)").font(.subheadline.monospacedDigit())
                                .frame(maxWidth: .infinity, minHeight: 34)
                                .foregroundStyle(isOn ? .white : .primary)
                                .background(isOn ? Layout.shared.accentColor : Color.tileFill, in: RoundedRectangle(cornerRadius: 9))
                        }
                        .buttonStyle(PressStyle())
                        .accessibilityIdentifier("month-day-\(day)")
                        .accessibilityAddTraits(isOn ? .isSelected : [])
                    }
                }
            }
            SettingCard(title: "Week starts on") {
                Chips(choices: [(1, "Sunday"), (2, "Monday"), (7, "Saturday")], selection: setting(\.weekStart))
            }
            Section {
                Button("Delete all records", systemImage: "trash", role: .destructive) { deleting = true }.disabled(store.db.transactions.isEmpty).frame(maxWidth: .infinity)
            } footer: { Text("Accounts, categories and budgets stay. You can also run Delete All Records in the Shortcuts app.") }
            .listRowBackground(Color.cardRow)
        }.listRowBackground(Color.cardRow) }
        .listLook()
        .navigationTitle("Preferences")
        .confirmationDialog("Delete all \(store.db.transactions.count) records in iRich?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete all records", role: .destructive) {
                do { try store.deleteAllRecords() } catch { store.notice = error.localizedDescription }
            }
        } message: {
            Text("A copy is kept on this iPhone under Backups.") + Text(verbatim: SyncFolder.url == nil ? "" : " " + String(localized: "Devices that sync with this one will change too."))
        }
    }

    /// A small screen in the colours the choice gives.
    private func phone(_ title: LocalizedStringKey, _ value: String, _ halves: [Color]) -> some View {
        ChoiceTile(title: title, isChosen: appearance == value, height: 76) { appearance = value } art: {
            HStack(spacing: 0) {
                ForEach(halves.indices, id: \.self) { halves[$0] }
            }
            .overlay {
                VStack(spacing: 6) {
                    Capsule().fill(Layout.shared.accentColor).frame(width: 46, height: 18)
                    Line(width: 46)
                    Line(width: 34)
                }
            }
        }
    }

    /// A record drawn the way the switches under it say.
    private var record: some View {
        HStack(spacing: 10) {
            IconBadge(icon: "fork.knife", color: "orange", size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(noteFirst ? "Lunch with friends" : "Food").font(.subheadline.weight(.medium))
                Text(verbatim: recordDetail)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Text(verbatim: "-12.50").font(.subheadline.monospacedDigit())
        }
        .padding(10)
        .background(Color.tileFill, in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("sample-record")
    }

    private var recordDetail: String {
        var parts: [String] = [noteFirst ? String(localized: "Food") : String(localized: "Lunch with friends")]
        if showsTime { parts.append("12:30") }
        if showsPlace { parts.append(String(localized: "Coffee shop")) }
        return parts.joined(separator: " · ")
    }

    private var accounts: some View {
        let chosen = store.db.settings.defaultAccountID
        let list = store.db.accounts.filter { !$0.archived || $0.id == chosen }.sorted { $0.order < $1.order }
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(nil, "None", chosen == nil)
                ForEach(list) { account in chip(account, "None", chosen == account.id) }
            }
        }
    }

    private func chip(_ account: Account?, _ title: LocalizedStringKey, _ isOn: Bool) -> some View {
        Button { store.change { $0.settings.defaultAccountID = account?.id } } label: {
            HStack(spacing: 6) {
                if let account {
                    IconBadge(icon: account.icon, color: account.color, size: 24)
                    Text(verbatim: account.name)
                } else { Text(title) }
            }
            .font(.subheadline).lineLimit(1)
            .padding(.horizontal, 12)
            .frame(minHeight: 38)
            .background(isOn ? Layout.shared.accentColor.opacity(0.18) : Color.tileFill, in: Capsule())
            .overlay { if isOn { Capsule().strokeBorder(Layout.shared.accentColor, lineWidth: 2) } }
        }
        .buttonStyle(PressStyle())
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func setting<T>(_ path: WritableKeyPath<Settings, T>) -> Binding<T> {
        Binding(get: { store.db.settings[keyPath: path] }, set: { v in store.change { $0.settings[keyPath: path] = v } })
    }
}

// MARK: Passcode

/// A big picture at the top of a page that shows at a glance whether something is on.
private struct StatusArt: View {
    var icon: String
    var title: LocalizedStringKey
    var isOn: Bool

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 40))
                .foregroundStyle(.white)
                .frame(width: 84, height: 84)
                .background(isOn ? Layout.shared.accentColor : Color.gray, in: Circle())
                .contentTransition(.symbolEffect(.replace))
            Text(title).font(.subheadline.weight(.semibold))
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

struct SecurityView: View {
    @AppStorage("lockDelay") private var delay = 0
    @AppStorage("useBiometrics") private var biometrics = true
    @State private var isOn = Passcode.isSet
    @State private var setting = false
    @State private var code = ""
    @State private var first: String?
    @State private var message: LocalizedStringKey = "Choose a 6-digit passcode"

    var body: some View {
        List { Group {
            Section {
                StatusArt(icon: isOn ? "lock.fill" : "lock.open.fill", title: isOn ? "iRich is locked with your passcode" : "Anyone holding this iPhone can open iRich", isOn: isOn)
                    .listRowBackground(Color.clear)
            }
            // A section of its own, so the switch has a whole card and no half one under the picture.
            Section {
                Toggle("Passcode", isOn: Binding(get: { isOn }, set: { on in
                    if on { start() } else { _ = Passcode.set(nil); isOn = false }
                }))
                .listRowBackground(Color.cardRow)
            } footer: { Text("If you forget the passcode, the only way back in is to reinstall iRich and restore a backup.") }
            if isOn {
                SettingCard(title: "Unlock") {
                    Toggle(isOn: $biometrics) { Label("Face ID or Touch ID", systemImage: "faceid") }
                    Text("Ask for passcode").font(.subheadline)
                    Chips(choices: [(0, "Right away"), (60, "1 min"), (300, "5 min"), (900, "15 min")], selection: $delay)
                    Button("Change passcode", systemImage: "key.fill") { start() }.buttonStyle(.bordered).frame(maxWidth: .infinity)
                }
            }
        }.listRowBackground(Color.cardRow) }
        .listLook()
        .navigationTitle("Passcode")
        .sheet(isPresented: $setting) {
            VStack(spacing: 28) { Text(message).font(.headline); PinPad(code: $code) { next() } }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func start() { code = ""; first = nil; message = "Choose a 6-digit passcode"; setting = true }

    private func next() {
        defer { code = "" }
        guard let chosen = first else { first = code; message = "Enter it again"; return }
        guard chosen == code else { first = nil; message = "Those didn't match. Choose a passcode"; return }
        if Passcode.set(code) { isOn = true; setting = false } else { first = nil; message = "The passcode could not be saved" }
    }
}

// MARK: Reminders

struct RemindersView: View {
    @Environment(Store.self) private var store
    @AppStorage(Reminders.dailyKey) private var daily = false
    @AppStorage(Reminders.timeKey) private var minutes = 21 * 60
    @AppStorage(Reminders.cardKey) private var card = false
    @State private var denied = false

    var body: some View {
        List { Group {
            SettingCard(title: "Add records") {
                banner("square.and.pencil", "Remind me every day to add records", isOn: daily)
                Toggle("Every day", isOn: $daily).accessibilityIdentifier("remind-daily")
                if daily {
                    DatePicker("Time", selection: Binding(
                        get: { Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date())! },
                        set: { let c = Calendar.current.dateComponents([.hour, .minute], from: $0); minutes = c.hour! * 60 + c.minute! }), displayedComponents: .hourAndMinute)
                }
            }
            SettingCard(title: "Card payments") {
                banner("creditcard.fill", "Remind me 2 days before a card is due", isOn: card)
                Toggle("Before a card is due", isOn: $card).accessibilityIdentifier("remind-card")
            }
            if denied { Section { Text("Notifications are off for iRich. Turn them on in the iPhone's Settings app.").font(.footnote) } }
        }.listRowBackground(Color.cardRow) }
        .listLook()
        .navigationTitle("Reminders")
        .onChange(of: daily) { _, on in apply(on) }
        .onChange(of: card) { _, on in apply(on) }
        .onChange(of: minutes) { _, _ in Reminders.schedule(store.db) }
    }

    /// What the notification looks like, greyed out while it is off.
    private func banner(_ icon: String, _ text: LocalizedStringKey, isOn: Bool) -> some View {
        HStack(spacing: 10) {
            IconBadge(icon: icon, color: isOn ? "green" : "gray", size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "iRich").font(.caption.weight(.semibold))
                Text(text).font(.caption)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(Color.tileFill, in: RoundedRectangle(cornerRadius: 16))
        .opacity(isOn ? 1 : 0.55)
    }

    private func apply(_ on: Bool) {
        Task {
            if on { denied = !(await Reminders.allow()) }
            Reminders.schedule(store.db)
        }
    }
}
