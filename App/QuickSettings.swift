import IRichCore
import SwiftUI

/// Something that can be switched on or off with one tap at the top of More.
enum QuickSetting: String, CaseIterable, Identifiable {
    case hideAmounts, livePanel, computer, darkMode, animations, openToAdd, fillPlace, groupedIcons,
         showTime, showPlace, noteFirst, keepFilters, dailyReminder, cardReminder

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .hideAmounts: "Hide amounts"
        case .darkMode: "Dark mode"
        case .livePanel: "Live panel"
        case .computer: "Computer edit"
        case .animations: "Animations"
        case .openToAdd: "Open to add"
        case .fillPlace: "Fill in place"
        case .groupedIcons: "Grouped icons"
        case .showTime: "Show time"
        case .showPlace: "Show place"
        case .noteFirst: "Note first"
        case .keepFilters: "Keep filters"
        case .dailyReminder: "Daily reminder"
        case .cardReminder: "Card reminder"
        }
    }

    var icon: String {
        switch self {
        case .hideAmounts: "eye.slash.fill"
        case .darkMode: "moon.fill"
        case .livePanel: "rectangle.topthird.inset.filled"
        case .computer: "desktopcomputer"
        case .animations: "sparkles"
        case .openToAdd: "bolt.fill"
        case .fillPlace: "location.fill"
        case .groupedIcons: "square.grid.3x3.fill"
        case .showTime: "clock.fill"
        case .showPlace: "mappin.circle.fill"
        case .noteFirst: "text.quote"
        case .keepFilters: "line.3.horizontal.decrease.circle.fill"
        case .dailyReminder: "bell.fill"
        case .cardReminder: "creditcard.fill"
        }
    }

    /// Where the choice is kept, for those kept as a plain yes or no.
    fileprivate var key: String? {
        switch self {
        case .hideAmounts: "hideAmounts"
        case .openToAdd: "quickOpen"
        case .fillPlace: Locator.key
        case .showTime: "rowTime"
        case .showPlace: "rowPlace"
        case .noteFirst: "rowNoteFirst"
        case .keepFilters: "keepFilters"
        case .dailyReminder: Reminders.dailyKey
        case .cardReminder: Reminders.cardKey
        case .darkMode, .livePanel, .computer, .animations, .groupedIcons: nil
        }
    }
}

/// One square switch. It fills with the accent colour while on.
private struct QuickSquare: View {
    var setting: QuickSetting
    var isOn: Bool

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: setting.icon).font(.title3).frame(height: 24)
                .contentTransition(.symbolEffect(.replace))
            Text(setting.title).font(.caption2.weight(.medium)).multilineTextAlignment(.center)
                .lineLimit(2).minimumScaleFactor(0.8)
        }
        .padding(4)
        .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        .aspectRatio(1, contentMode: .fit)
        .foregroundStyle(isOn ? Color.white : Color.primary)
        .background(isOn ? Layout.shared.accentColor : Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 18))
    }
}

/// Reads and switches one setting, and hands the result to whatever draws it.
private struct QuickState<Content: View>: View {
    var setting: QuickSetting
    @ViewBuilder var content: (Bool, @escaping () -> Void) -> Content
    @Environment(Store.self) private var store
    @Environment(\.colorScheme) private var scheme
    @AppStorage private var flag: Bool
    @AppStorage("appearance") private var appearance = "system"

    init(_ setting: QuickSetting, @ViewBuilder content: @escaping (Bool, @escaping () -> Void) -> Content) {
        self.setting = setting
        self.content = content
        _flag = AppStorage(wrappedValue: setting == .showTime, setting.key ?? "quickSettingUnused")
    }

    private var isOn: Bool {
        switch setting {
        case .darkMode: scheme == .dark
        case .livePanel: TopPanel.shared.isOn
        case .computer: DeskServer.shared.isOn
        case .animations: Layout.shared.animates
        case .groupedIcons: Layout.shared.groupsCategories
        default: flag
        }
    }

    var body: some View { content(isOn) { flip() } }

    private func flip() {
        Layout.shared.animate {
            switch setting {
            case .darkMode: appearance = isOn ? "light" : "dark"
            case .livePanel: TopPanel.shared.isOn.toggle()
            case .computer: DeskServer.shared.turn(on: !isOn)
            case .animations: Layout.shared.animates.toggle()
            case .groupedIcons: Layout.shared.groupsCategories.toggle()
            default: flag.toggle()
            }
        }
        if setting == .dailyReminder || setting == .cardReminder { remind(flag) }
    }

    private func remind(_ on: Bool) {
        Task {
            if on, !(await Reminders.allow()) { store.notice = String(localized: "Notifications are off for iRich. Turn them on in the iPhone's Settings app.") }
            Reminders.schedule(store.db)
        }
    }
}

private let fourAcross = Array(repeating: GridItem(.flexible(), spacing: 8), count: 4)

/// The switches as they stand at the top of More.
struct QuickSettingsCard: View {
    /// Called after computer editing is switched on, so its address and code can be shown.
    var showComputer: () -> Void
    @State private var editing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardTitle("Quick settings") {
                Button("Edit quick settings", systemImage: "slider.horizontal.3") { editing = true }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
            }
            LazyVGrid(columns: fourAcross, spacing: 8) {
                ForEach(Layout.shared.quickSettings) { setting in
                    QuickState(setting) { isOn, flip in
                        Button {
                            flip()
                            if setting == .computer, !isOn { showComputer() }
                        } label: { QuickSquare(setting: setting, isOn: isOn) }
                            .buttonStyle(PressStyle())
                            .accessibilityLabel(setting.title)
                            .accessibilityAddTraits(isOn ? [.isToggle, .isSelected] : .isToggle)
                            .accessibilityValue(isOn ? "On" : "Off")
                            .accessibilityIdentifier("quick-\(setting.rawValue)")
                            .contextMenu {
                                Button("Remove", systemImage: "minus.circle") { Layout.shared.animate { Layout.shared.quickSettings.removeAll { $0 == setting } } }
                                Button("Edit quick settings", systemImage: "slider.horizontal.3") { editing = true }
                            }
                            .sensoryFeedback(.selection, trigger: isOn)
                    }
                }
            }
        }
        .padding(.vertical, 6)
        .sheet(isPresented: $editing) { QuickSettingsEditor() }
    }
}

/// Chooses which switches are on More and in what order, with the card itself as the preview.
private struct QuickSettingsEditor: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let chosen = Layout.shared.quickSettings
        NavigationStack {
            List { Group {
                Section {
                    if chosen.isEmpty { Text("Nothing chosen yet. Tap a switch below to add it.").foregroundStyle(.secondary) }
                    grid(chosen, isChosen: true)
                } header: { Text("On More") } footer: { Text("Tap one to remove it. Drag it to move it.") }
                let others = QuickSetting.allCases.filter { !chosen.contains($0) }
                if !others.isEmpty { Section("Add") { grid(others, isChosen: false) } }
            }.listRowBackground(Color.cardRow) }
            .listLook()
            .navigationTitle("Quick settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func grid(_ settings: [QuickSetting], isChosen: Bool) -> some View {
        LazyVGrid(columns: fourAcross, spacing: 12) {
            ForEach(settings) { setting in
                QuickState(setting) { isOn, _ in
                    let square = Button {
                        Layout.shared.animate {
                            if isChosen { Layout.shared.quickSettings.removeAll { $0 == setting } } else { Layout.shared.quickSettings.append(setting) }
                        }
                    } label: {
                        QuickSquare(setting: setting, isOn: isOn)
                            .overlay(alignment: .topTrailing) {
                                Image(systemName: isChosen ? "minus.circle.fill" : "plus.circle.fill").symbolRenderingMode(.palette)
                                    .foregroundStyle(.white, isChosen ? Color.red : Color.green).offset(x: 5, y: -5)
                            }
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityLabel(setting.title)
                    .accessibilityIdentifier("\(isChosen ? "remove" : "add")-\(setting.rawValue)")
                    if isChosen {
                        square.draggable(setting.rawValue).dropDestination(for: String.self) { items, _ in
                            guard let moved = items.first.flatMap({ QuickSetting(rawValue: $0) }) else { return false }
                            move(moved, to: setting)
                            return true
                        }
                    } else { square }
                }
            }
        }
        .padding(.vertical, 8)
    }

    private func move(_ setting: QuickSetting, to place: QuickSetting) {
        var list = Layout.shared.quickSettings
        guard setting != place, let from = list.firstIndex(of: setting), let to = list.firstIndex(of: place) else { return }
        list.move(fromOffsets: [from], toOffset: to > from ? to + 1 : to)
        Layout.shared.animate { Layout.shared.quickSettings = list }
    }
}
