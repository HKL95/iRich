import IRichCore
import SwiftUI

/// A part of the Records page that can be moved or hidden.
enum HomeCard: String, Codable, CaseIterable, Identifiable {
    case summary, budget, trend, calendar, quickAdd, accounts, categories

    var id: String { rawValue }
    var title: LocalizedStringKey {
        switch self {
        case .summary: "Month summary"
        case .budget: "Budget"
        case .trend: "Daily spending"
        case .calendar: "Calendar"
        case .quickAdd: "Templates"
        case .accounts: "Account balances"
        case .categories: "Top categories"
        }
    }
    var icon: String {
        switch self {
        case .summary: "dollarsign.circle"
        case .budget: "gauge.with.needle"
        case .trend: "chart.bar"
        case .calendar: "calendar"
        case .quickAdd: "bolt"
        case .accounts: "creditcard"
        case .categories: "square.grid.2x2"
        }
    }
}

/// How this device shows the app. Kept apart from the records, so each device can look different.
@MainActor @Observable
final class Layout {
    static let shared = Layout()

    enum Density: String, Codable, CaseIterable {
        case compact, regular, roomy
        var title: LocalizedStringKey { self == .compact ? "Compact" : self == .regular ? "Regular" : "Roomy" }
        var badge: CGFloat { self == .compact ? 28 : self == .regular ? 36 : 42 }
        /// Space above and below a record.
        var inset: CGFloat { self == .compact ? 5 : self == .regular ? 9 : 12 }
        var padding: CGFloat { self == .roomy ? 5 : 0 }
        var rowHeight: CGFloat { self == .compact ? 34 : 44 }
        var spacing: ListSectionSpacing { self == .compact ? .custom(8) : self == .regular ? .custom(14) : .default }
    }
    enum Icons: String, Codable, CaseIterable {
        case soft, solid, round, plain
        var title: LocalizedStringKey {
            switch self {
            case .soft: "Soft"
            case .solid: "Solid"
            case .round: "Round"
            case .plain: "Plain"
            }
        }
    }
    enum Lettering: String, Codable, CaseIterable {
        case standard, rounded, serif
        var title: LocalizedStringKey { self == .standard ? "Standard" : self == .rounded ? "Rounded" : "Serif" }
        var design: Font.Design? { self == .standard ? nil : self == .rounded ? .rounded : .serif }
    }
    enum Backdrop: String, Codable, CaseIterable {
        case standard, tinted, gradient, effect, picture
        var title: LocalizedStringKey {
            switch self {
            case .standard: "Standard"
            case .tinted: "Tinted"
            case .gradient: "Gradient"
            case .effect: "Moving effect"
            case .picture: "Your own"
            }
        }
    }

    private struct Saved: Codable {
        var cards = HomeCard.allCases
        var hidden: Set<HomeCard> = [.calendar, .quickAdd, .accounts, .categories]
        var tabs = Tab.allCases
        var startTab = Tab.home
        var density = Density.regular
        var icons = Icons.soft
        var font = Lettering.standard
        var backdrop = Backdrop.standard
        var wallpaper = Wallpaper()
        var accent = "standard"
        var animates = true
        /// Pages kept at the top of More.
        var pins: [String] = []

        init() {}
        /// Reads each choice by itself, so one that is missing or unknown doesn't lose the others.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            func read<T: Decodable>(_ key: CodingKeys, _ standard: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? standard }
            let names: [String] = read(.cards, []), off: [String] = read(.hidden, []), order: [String] = read(.tabs, [])
            let known = names.compactMap(HomeCard.init)
            let added = HomeCard.allCases.filter { !known.contains($0) }
            hidden = names.isEmpty ? hidden : Set(off.compactMap(HomeCard.init) + added.filter(hidden.contains))
            cards = known + added
            let first = order.compactMap(Tab.init)
            tabs = first + Tab.allCases.filter { !first.contains($0) }
            startTab = read(.startTab, startTab)
            density = read(.density, density)
            icons = read(.icons, icons)
            font = read(.font, font)
            backdrop = read(.backdrop, backdrop)
            wallpaper = read(.wallpaper, wallpaper)
            accent = read(.accent, accent)
            animates = read(.animates, animates)
            pins = read(.pins, pins)
        }
    }

    private static let key = "layout"
    private var saved: Saved {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(saved), forKey: Self.key) }
    }

    private init() {
        saved = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } ?? Saved()
    }

    var cards: [HomeCard] { get { saved.cards } set { saved.cards = newValue } }
    var tabs: [Tab] { get { saved.tabs } set { saved.tabs = newValue } }
    var startTab: Tab { get { saved.startTab } set { saved.startTab = newValue } }
    var density: Density { get { saved.density } set { saved.density = newValue } }
    var icons: Icons { get { saved.icons } set { saved.icons = newValue } }
    var font: Lettering { get { saved.font } set { saved.font = newValue } }
    var backdrop: Backdrop { get { saved.backdrop } set { saved.backdrop = newValue } }
    var wallpaper: Wallpaper { get { saved.wallpaper } set { saved.wallpaper = newValue } }
    var accent: String { get { saved.accent } set { saved.accent = newValue } }
    var animates: Bool { get { saved.animates } set { saved.animates = newValue } }

    var pins: [MorePage] { get { saved.pins.compactMap(MorePage.init) } set { saved.pins = newValue.map(\.rawValue) } }

    var visibleCards: [HomeCard] { saved.cards.filter { !saved.hidden.contains($0) } }

    func shows(_ card: HomeCard) -> Bool { !saved.hidden.contains(card) }
    func show(_ card: HomeCard, _ on: Bool) {
        if on { saved.hidden.remove(card) } else { saved.hidden.insert(card) }
    }

    func reset() { saved = Saved() }

    // MARK: Colour

    /// Only colours that white text stays readable on.
    static let accents = ["standard", "teal", "green", "orange", "red", "pink", "purple", "indigo", "brown"]
    static func color(_ accent: String) -> Color {
        if let mine = Readability.parts(hex: accent) { return Color(red: mine[0], green: mine[1], blue: mine[2]) }
        return accent == "standard" ? .income : .named(accent)
    }
    var accentColor: Color { Self.color(saved.accent) }

    /// How solid the cards are. They let a wallpaper through a little.
    var cardOpacity: Double { saved.backdrop == .effect || saved.backdrop == .picture ? saved.wallpaper.cards : 1 }

    /// "system", "light" or "dark". A dark picture turns the app dark, unless the user chose one of the two.
    func appearance(_ chosen: String) -> String {
        guard chosen == "system", let picture = WallpaperLibrary.shared.current else { return chosen }
        return picture.mean < 0.42 ? "dark" : chosen
    }

    // MARK: Motion

    /// nil when the user turned animations off here or in the iPhone's own settings.
    var motion: Animation? {
        saved.animates && !UIAccessibility.isReduceMotionEnabled ? .snappy(duration: 0.3) : nil
    }
    func animate(_ change: () -> Void) { withAnimation(motion, change) }
}

/// Buttons give a little when pressed.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.6 : 1)
            .scaleEffect(configuration.isPressed && Layout.shared.motion != nil ? 0.93 : 1)
            .animation(.snappy(duration: configuration.isPressed ? 0.08 : 0.2), value: configuration.isPressed)
    }
}

extension View {
    /// Applies the user's spacing and background to a list.
    func listLook() -> some View { modifier(ListLook()) }
}

private struct ListLook: ViewModifier {
    func body(content: Content) -> some View {
        let layout = Layout.shared
        content
            .environment(\.defaultMinListRowHeight, layout.density.rowHeight)
            .listSectionSpacing(layout.density.spacing)
            .contentMargins(.top, 6, for: .scrollContent)
            .scrollContentBackground(layout.backdrop == .standard ? .automatic : .hidden)
            .background { if layout.backdrop != .standard { WallpaperBackground() } }
    }
}

extension Color {
    /// Behind a card that draws its own background.
    @MainActor static var cardFill: Color { Color(.secondarySystemGroupedBackground).opacity(Layout.shared.cardOpacity) }
    /// Behind the rows of a list. nil is the system's own, which also shows when a row is pressed.
    @MainActor static var cardRow: Color? { Layout.shared.cardOpacity < 1 ? cardFill : nil }
}

// MARK: Settings page

struct LayoutView: View {
    @Environment(Store.self) private var store
    @State private var resetting = false

    var body: some View {
        @Bindable var layout = Layout.shared
        List {
            if let sample = store.db.transactions.max(by: { $0.date < $1.date }) {
                Section("Preview") { TransactionRow(t: sample) }.listRowBackground(Color.cardRow)
            }
            Section("Icon and colour") {
                AccentRow(selection: $layout.accent)
                Picker("Row size", selection: $layout.density) { ForEach(Layout.Density.allCases, id: \.self) { Text($0.title).tag($0) } }
                Picker("Icons", selection: $layout.icons) { ForEach(Layout.Icons.allCases, id: \.self) { Text($0.title).tag($0) } }
                Picker("Lettering", selection: $layout.font) { ForEach(Layout.Lettering.allCases, id: \.self) { Text($0.title).tag($0) } }
                NavigationLink { WallpaperView().navigationBarTitleDisplayMode(.inline) } label: { LabeledContent("Wallpaper") { Text(layout.backdrop.title) } }
                    .accessibilityIdentifier("wallpaper")
                Toggle("Animations", isOn: $layout.animates)
            }
            .listRowBackground(Color.cardRow)
            Section {
                ForEach(layout.cards) { card in
                    Toggle(isOn: Binding(get: { layout.shows(card) }, set: { on in layout.animate { layout.show(card, on) } })) {
                        Label(card.title, systemImage: card.icon)
                    }
                }
                .onMove { layout.cards.move(fromOffsets: $0, toOffset: $1) }
            } header: { Text("Records page") } footer: { Text("Touch and hold a row, then drag it to change the order.") }
                .listRowBackground(Color.cardRow)
            Section {
                ForEach(layout.tabs, id: \.self) { Label($0.title, systemImage: $0.icon) }
                    .onMove { layout.tabs.move(fromOffsets: $0, toOffset: $1) }
                Picker("Open iRich on", selection: $layout.startTab) { ForEach(layout.tabs, id: \.self) { Text($0.title).tag($0) } }
            } header: { Text("Tab bar") } footer: { Text("Touch and hold a row, then drag it to change the order.") }
                .listRowBackground(Color.cardRow)
            Section { Button("Back to the standard layout", role: .destructive) { resetting = true } }.listRowBackground(Color.cardRow)
        }
        .listLook()
        .navigationTitle("Layout and look")
        .confirmationDialog("Go back to the standard layout?", isPresented: $resetting, titleVisibility: .visible) {
            Button("Reset", role: .destructive) { layout.animate { layout.reset() } }
        }
    }
}

private struct AccentRow: View {
    @Binding var selection: String
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ColorPicker("Your own colour", selection: mine, supportsOpacity: false).labelsHidden().frame(width: 30, height: 30)
                    .accessibilityIdentifier("own-colour")
                ForEach(Layout.accents, id: \.self) { name in
                    Button { selection = name } label: {
                        Circle().fill(Layout.color(name)).frame(width: 30, height: 30)
                            .overlay { if selection == name { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white) } }
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityLabel(name)
                    .accessibilityAddTraits(selection == name ? .isSelected : [])
                }
            }
            .padding(.vertical, 4)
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

// MARK: Cards on the Records page

extension Database {
    /// The current ledger's budget for everything in a month, when there is one.
    func monthBudget(_ month: DateInterval) -> BudgetStatus? {
        budgets.first { $0.ledgerID == settings.defaultLedgerID && $0.categoryID == nil && $0.period == .month }.map { budgetStatus($0, on: month.start) }
    }
}

struct BudgetCard: View {
    @Environment(Store.self) private var store
    var month: DateInterval

    var body: some View {
        if let status = store.db.monthBudget(month) {
            VStack(alignment: .leading, spacing: 10) {
                CardTitle("Budget")
                BudgetBar(status: status, currency: store.db.settings.baseCurrency)
            }
            .padding(.vertical, 4)
        }
    }
}

/// One bar for each day of the month. Tapping a bar shows that day's records.
struct DailyCard: View {
    @Environment(Store.self) private var store
    var month: DateInterval
    @Binding var chosen: Date?

    var body: some View {
        let db = store.db, c = db.periods.calendar, base = db.settings.baseCurrency
        let points = db.trend(db.entries(ledgerID: db.settings.defaultLedgerID, in: month), in: month, by: .day)
        // One very large day, such as rent, would flatten all the others. It is cut off, and drawn with a gap to show that.
        let sizes = points.map(\.expense.double).filter { $0 > 0 }.sorted()
        let usual = sizes.isEmpty ? 0 : sizes[sizes.count / 2]
        let top = max(min(sizes.last ?? 0, usual * 5), 1)
        let picked = points.first { p in chosen.map { c.isDate($0, inSameDayAs: p.date) } ?? false }
        VStack(alignment: .leading, spacing: 10) {
            CardTitle("Daily spending") {
                if let picked {
                    Button { Layout.shared.animate { chosen = nil } } label: {
                        HStack(spacing: 5) {
                            Text(picked.date.formatted(.dateTime.day().month()))
                            MoneyText(picked.expense, base)
                            Image(systemName: "xmark.circle.fill")
                        }
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Show the whole month")
                }
            }
            GeometryReader { space in
                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(points) { point in
                        let share = min(1, max(0, point.expense.double) / top), isCut = point.expense.double > top
                        RoundedRectangle(cornerRadius: 3)
                            .fill(point.expense > 0 ? Color.expense.opacity(picked == nil || picked?.id == point.id ? 1 : 0.35) : Color(.tertiarySystemFill))
                            .frame(height: point.expense > 0 ? max(4, share * space.size.height) : 3)
                            .overlay(alignment: .top) { if isCut { Rectangle().fill(Color(.secondarySystemGroupedBackground)).frame(height: 2).padding(.top, 7) } }
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { spot in
                    guard !points.isEmpty else { return }
                    let day = points[min(points.count - 1, max(0, Int(spot.x / space.size.width * CGFloat(points.count))))].date
                    Layout.shared.animate { chosen = picked?.date == day ? nil : day }
                }
            }
            .frame(height: 48)
            .accessibilityElement()
            .accessibilityLabel("Daily spending")
            .accessibilityIdentifier("daily-bars")
            HStack {
                if let first = points.first, let last = points.last {
                    Text(first.date.formatted(.dateTime.day().month()))
                    Spacer()
                    Text(last.date.formatted(.dateTime.day().month()))
                }
            }
            .font(.caption2).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
        .sensoryFeedback(.selection, trigger: chosen)
    }
}

struct QuickAddCard: View {
    @Environment(Store.self) private var store

    var body: some View {
        let templates = store.db.templates.sorted { $0.order < $1.order }
        CardTitle("Templates").listRowSeparator(.hidden)
        if templates.isEmpty {
            Text("Save a template and it appears here, ready to record with one tap.").font(.footnote).foregroundStyle(.secondary)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(templates) { template in
                        Button { store.use(template) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(template.name).font(.subheadline.weight(.medium))
                                if template.transaction.amount > 0 { MoneyText(template.transaction.net, template.transaction.currency).font(.caption).foregroundStyle(.secondary) } else { Text("Any amount").font(.caption).foregroundStyle(.secondary) }
                            }
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(PressStyle())
                    }
                }
            }
        }
    }
}

struct AccountsCard: View {
    @Environment(Store.self) private var store
    var open: (UUID) -> Void

    var body: some View {
        let db = store.db, balances = db.balances()
        CardTitle("Account balances").listRowSeparator(.hidden)
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(db.accounts.filter { !$0.archived && !$0.hidden }.sorted { $0.order < $1.order }) { account in
                    Button { open(account.id) } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            IconBadge(icon: account.icon, color: account.color, size: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(account.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                MoneyText(balances[account.id] ?? 0, account.currency).font(.subheadline.weight(.semibold)).lineLimit(1)
                            }
                        }
                        .frame(minWidth: 96, alignment: .leading)
                        .padding(12)
                        .background(Color.named(account.color).opacity(0.10), in: RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(PressStyle())
                }
            }
        }
    }
}

struct TopCategoriesCard: View {
    @Environment(Store.self) private var store
    var month: DateInterval

    var body: some View {
        let db = store.db
        let top = db.slices(db.entries(ledgerID: db.settings.defaultLedgerID, in: month), income: false, by: .category).filter { $0.amount > 0 }.prefix(4)
        VStack(alignment: .leading, spacing: 10) {
            CardTitle("Top categories")
            if top.isEmpty { Text("Nothing spent this month.").font(.footnote).foregroundStyle(.secondary) }
            ForEach(top) { slice in
                let category = db.category(slice.categoryID)
                HStack(spacing: 10) {
                    IconBadge(icon: category?.icon ?? "questionmark", color: category?.color ?? "gray", size: 28)
                    Text(slice.name).lineLimit(1)
                    Spacer()
                    Text(slice.share.formatted(.percent.precision(.fractionLength(0)))).font(.caption).foregroundStyle(.secondary)
                    MoneyText(slice.amount, db.settings.baseCurrency)
                }
                .font(.subheadline)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.vertical, 4)
    }
}
