import Charts
import IRichCore
import SwiftUI

/// One of the cards above the account list.
struct AccountWidget: Codable, Identifiable, Hashable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case worth, parts, history, balance, changes, cards, debts, account
        var id: String { rawValue }

        var title: LocalizedStringKey {
            switch self {
            case .worth: "Net worth"
            case .parts: "What you own"
            case .history: "Growth by group"
            case .balance: "Assets and debts"
            case .changes: "What moved"
            case .cards: "Cards to pay"
            case .debts: "Lent and borrowed"
            case .account: "One account"
            }
        }
        var summary: LocalizedStringKey {
            switch self {
            case .worth: "Everything you own minus what you owe, and how it grew"
            case .parts: "How your money is divided, by group, currency or account"
            case .history: "How each part of your money grew, month by month"
            case .balance: "What you own against what you owe, month by month"
            case .changes: "The accounts that rose or fell the most"
            case .cards: "What each credit card needs, and by when"
            case .debts: "What others owe you, and what you owe them"
            case .account: "The balance of an account you choose, over time"
            }
        }
        var icon: String {
            switch self {
            case .worth: "chart.line.uptrend.xyaxis"
            case .parts: "chart.pie"
            case .history: "chart.bar.xaxis"
            case .balance: "scalemass"
            case .changes: "arrow.up.arrow.down"
            case .cards: "creditcard"
            case .debts: "person.2"
            case .account: "building.columns"
            }
        }
        var ranges: [Int] {
            switch self {
            case .worth, .history, .balance, .account: [6, 12, 36]
            case .changes: [1, 3, 12]
            case .parts, .cards, .debts: []
            }
        }
        var isGrouped: Bool { self == .parts || self == .history }
    }

    var id = UUID()
    var kind: Kind
    var isSmall = false
    var months: Int
    var grouping = AssetGrouping.heading
    var account: UUID?

    init(_ kind: Kind, isSmall: Bool = false) {
        self.kind = kind; self.isSmall = isSmall
        months = kind == .changes ? 1 : 12
    }

    static let standard = [AccountWidget(.worth), AccountWidget(.parts, isSmall: true), AccountWidget(.changes, isSmall: true)]
}

func rangeTitle(_ months: Int) -> LocalizedStringKey {
    switch months {
    case 1: "1 month"
    case 3: "3 months"
    case 6: "6 months"
    case 12: "1 year"
    default: "3 years"
    }
}

extension AssetGrouping {
    var title: LocalizedStringKey { self == .heading ? "Group" : self == .currency ? "Currency" : "Account" }
}

/// Which widgets this device shows, and how it lists the accounts.
@MainActor @Observable
final class AccountsLayout {
    static let shared = AccountsLayout()

    private struct Saved: Codable {
        var widgets = AccountWidget.standard
        var tiles = false

        init() {}
        /// A widget this version doesn't know is left out, without losing the others.
        init(from decoder: Decoder) throws {
            struct Maybe: Decodable { var widget: AccountWidget?; init(from decoder: Decoder) throws { widget = try? AccountWidget(from: decoder) } }
            let c = try decoder.container(keyedBy: CodingKeys.self)
            widgets = try c.decode([Maybe].self, forKey: .widgets).compactMap(\.widget)
            tiles = (try? c.decode(Bool.self, forKey: .tiles)) ?? false
        }
    }
    private static let key = "accountsCards"
    private var saved: Saved { didSet { UserDefaults.standard.set(try? JSONEncoder().encode(saved), forKey: Self.key) } }

    private init() { saved = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } ?? Saved() }

    var widgets: [AccountWidget] { get { saved.widgets } set { saved.widgets = newValue } }
    var tiles: Bool { get { saved.tiles } set { saved.tiles = newValue } }

    func reset() { saved = Saved() }
    func remove(_ widget: AccountWidget) { saved.widgets.removeAll { $0.id == widget.id } }
    func move(_ widget: AccountWidget, by step: Int) {
        guard let i = saved.widgets.firstIndex(where: { $0.id == widget.id }), saved.widgets.indices.contains(i + step) else { return }
        saved.widgets.swapAt(i, i + step)
    }

    /// The widgets in rows. Two small ones that follow each other share a row.
    var rows: [[AccountWidget]] {
        saved.widgets.reduce(into: []) { rows, widget in
            if widget.isSmall, let last = rows.last, last.count == 1, last[0].isSmall { rows[rows.count - 1].append(widget) } else { rows.append([widget]) }
        }
    }
}

/// The pages behind the widgets.
enum AccountsPage: Hashable { case account(UUID), widget(AccountWidget), sort }

// MARK: Colours

extension Color {
    /// Eight colours whose neighbours stay apart with colour-blind vision, in light and dark.
    static let series: [Color] = [
        Color(light: 0x257DE0, dark: 0x338CED), Color(light: 0xF47230, dark: 0xE76624), Color(light: 0x00B894, dark: 0x00A888), Color(light: 0xF2A600, dark: 0xD28E05),
        Color(light: 0xEE7FAC, dark: 0xE24D8B), Color(light: 0x008A17, dark: 0x0AAC23), Color(light: 0x6A4CE2, dark: 0x9887EF), Color(light: 0xEC4647, dark: 0xEB6263),
    ]
}

/// Gives each part a colour that stays the same when its size or place changes.
struct PartColors {
    private var slots: [String: Int] = [:]

    init(_ parts: [AssetPart], in db: Database, by grouping: AssetGrouping) {
        let accounts = db.accounts.filter { !$0.archived }.sorted { $0.order < $1.order }
        var used: Set<Int> = []
        func give(_ id: String, _ wanted: Int?) {
            guard slots[id] == nil, let slot = wanted.flatMap({ used.contains($0) ? nil : $0 }) ?? Color.series.indices.first(where: { !used.contains($0) }) else { return }
            slots[id] = slot
            used.insert(slot)
        }
        for account in accounts {
            switch grouping {
            case .heading:
                let usual: Int? = switch account.type {
                case .bank: 0
                case .investment: 1
                case .savings: 2
                case .prepaid: 3
                case .receivable: 4
                case .cash: 5
                case .eWallet: 6
                default: nil
                }
                give(account.heading, account.group.isEmpty ? usual : nil)
            case .currency: give(account.currency, nil)
            case .account: give(account.id.uuidString, nil)
            }
        }
        // With more than eight, those on show take over the colours of those that aren't.
        used = Set(parts.compactMap { slots[$0.id] })
        for part in parts where !part.isRest { give(part.id, nil) }
    }

    func color(_ part: AssetPart) -> Color { part.isRest ? .gray : slots[part.id].map { Color.series[$0] } ?? .gray }
}

// MARK: Cards on the page

/// A widget's title and menu, over its figures. Tapping the figures opens the full page.
struct WidgetCard: View {
    @Environment(Store.self) private var store
    var widget: AccountWidget
    var open: (AccountsPage) -> Void

    private var isHero: Bool { widget.kind == .worth }
    private var account: Account? { store.db.account(widget.account) ?? store.db.openAccounts().first }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Group { if widget.kind == .account, let account { Text(verbatim: account.name) } else { Text(widget.kind.title) } }
                    .font(isHero ? .subheadline : widget.isSmall ? .subheadline.weight(.semibold) : .headline)
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                WidgetMenu(widget: widget)
            }
            Button { open(widget.kind == .account ? account.map { .account($0.id) } ?? .widget(widget) : .widget(widget)) } label: {
                content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .accessibilityIdentifier("widget-\(widget.kind.rawValue)")
        }
        .foregroundStyle(isHero ? Color.white : Color.primary)
    }

    @ViewBuilder private var content: some View {
        switch widget.kind {
        case .worth: WorthWidget(months: widget.months, isSmall: widget.isSmall)
        case .parts: PartsWidget(grouping: widget.grouping, isSmall: widget.isSmall)
        case .history: HistoryWidget(grouping: widget.grouping, months: widget.months, isSmall: widget.isSmall)
        case .balance: BalanceWidget(months: widget.months, isSmall: widget.isSmall)
        case .changes: ChangesWidget(months: widget.months, isSmall: widget.isSmall)
        case .cards: CardsWidget(isSmall: widget.isSmall)
        case .debts: DebtsWidget(isSmall: widget.isSmall)
        case .account: if let account { OneAccountWidget(account: account, months: widget.months, isSmall: widget.isSmall) } else { WidgetNote("Add an account first.") }
        }
    }
}

private struct WidgetMenu: View {
    @Environment(Store.self) private var store
    var widget: AccountWidget

    private func setting<Value>(_ path: WritableKeyPath<AccountWidget, Value>) -> Binding<Value> {
        Binding(get: { (AccountsLayout.shared.widgets.first { $0.id == widget.id } ?? widget)[keyPath: path] }, set: { new in
            Layout.shared.animate {
                if let i = AccountsLayout.shared.widgets.firstIndex(where: { $0.id == widget.id }) { AccountsLayout.shared.widgets[i][keyPath: path] = new }
            }
        })
    }

    var body: some View {
        let layout = AccountsLayout.shared, place = layout.widgets.firstIndex { $0.id == widget.id }
        Menu {
            if widget.kind == .account {
                Picker("Account", selection: setting(\.account)) { ForEach(store.db.openAccounts()) { IconLabel($0.name, $0.icon).tag(Optional($0.id)) } }.pickerStyle(.menu)
            }
            if widget.kind.isGrouped {
                Picker("Divide by", selection: setting(\.grouping)) { ForEach(AssetGrouping.allCases, id: \.self) { Text($0.title).tag($0) } }.pickerStyle(.menu)
            }
            if !widget.kind.ranges.isEmpty {
                Picker("Range", selection: setting(\.months)) { ForEach(widget.kind.ranges, id: \.self) { Text(rangeTitle($0)).tag($0) } }.pickerStyle(.menu)
            }
            Picker("Size", selection: setting(\.isSmall)) { Text("Full width").tag(false); Text("Half width").tag(true) }.pickerStyle(.menu)
            Divider()
            Button("Move up", systemImage: "arrow.up") { Layout.shared.animate { layout.move(widget, by: -1) } }.disabled(place == 0)
            Button("Move down", systemImage: "arrow.down") { Layout.shared.animate { layout.move(widget, by: 1) } }.disabled(place == layout.widgets.count - 1)
            Button("Remove", systemImage: "minus.circle", role: .destructive) { Layout.shared.animate { layout.remove(widget) } }
        } label: {
            Label("Widget options", systemImage: "ellipsis").labelStyle(.iconOnly).frame(width: 32, height: 24).contentShape(Rectangle())
        }
        .foregroundStyle(widget.kind == .worth ? Color.white : Color.secondary)
        .accessibilityIdentifier("menu-\(widget.kind.rawValue)")
    }
}

private struct WidgetNote: View {
    var text: LocalizedStringKey
    init(_ text: LocalizedStringKey) { self.text = text }
    var body: some View { Text(text).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.leading) }
}

/// An amount with an arrow, so a rise and a fall differ by more than their colour.
struct ChangeText: View {
    var amount: Decimal
    var currency: String
    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: amount > 0 ? "arrow.up.right" : amount < 0 ? "arrow.down.right" : "equal").font(.caption2.bold())
            MoneyText(abs(amount), currency)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel((amount < 0 ? "-" : "+") + MoneyValue.text(abs(amount), currency))
    }
}

/// A line without axes, for a quick look.
private struct Sparkline: View {
    var points: [WorthPoint]
    var color: Color

    var body: some View {
        let values = points.map(\.value.double), low = values.min() ?? 0, high = values.max() ?? 1
        let room = max((high - low) * 0.12, 1)
        Chart(points) { point in
            AreaMark(x: .value("Month", point.date), yStart: .value("Lowest", low - room), yEnd: .value("Balance", point.value.double))
                .foregroundStyle(LinearGradient(colors: [color.opacity(0.35), color.opacity(0)], startPoint: .top, endPoint: .bottom))
                .interpolationMethod(.monotone)
            LineMark(x: .value("Month", point.date), y: .value("Balance", point.value.double))
                .foregroundStyle(color).lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round)).interpolationMethod(.monotone)
            if point.date == points.last?.date { PointMark(x: .value("Month", point.date), y: .value("Balance", point.value.double)).foregroundStyle(color).symbolSize(45) }
        }
        .chartXAxis(.hidden).chartYAxis(.hidden).chartLegend(.hidden)
        .chartYScale(domain: (low - room)...(high + room))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct WorthWidget: View {
    @Environment(Store.self) private var store
    var months: Int
    var isSmall: Bool

    var body: some View {
        let db = store.db, base = db.settings.baseCurrency, history = db.worthHistory(months: months), now = db.netWorth()
        let points = history.map { WorthPoint(date: $0.date, value: $0.worth.total) }
        let before = history.dropLast().last?.worth.total
        VStack(alignment: .leading, spacing: 10) {
            MoneyText(now.total, base).font(.system(isSmall ? .title3 : .largeTitle, design: .rounded).weight(.bold)).lineLimit(1).minimumScaleFactor(0.5)
            if let before {
                HStack(spacing: 5) {
                    ChangeText(amount: now.total - before, currency: base)
                    if !isSmall { Text("so far this month").opacity(0.8) }
                }
                .font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7)
            }
            Sparkline(points: points, color: .white).frame(height: isSmall ? 44 : 72)
            if !isSmall {
                HStack(spacing: 28) { Figure("Assets", now.assets, base); Figure("Debts", now.debts, base) }
            }
        }
    }
}

/// The parts of a whole as one bar.
struct PartsBar: View {
    var parts: [AssetPart]
    var colors: PartColors
    var height: CGFloat = 14

    var body: some View {
        GeometryReader { space in
            let gaps = CGFloat(max(parts.count - 1, 0)) * 2
            HStack(spacing: 2) {
                ForEach(parts) { part in Rectangle().fill(colors.color(part)).frame(width: max((space.size.width - gaps) * part.share, 1)) }
            }
            .frame(width: space.size.width, alignment: .leading)
        }
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .accessibilityHidden(true)
    }
}

private extension AssetPart {
    /// "0%" would say there is nothing.
    var shareText: String { share > 0 && share < 0.005 ? "<1%" : share.formatted(.percent.precision(.fractionLength(0))) }
}

private struct PartName: View {
    var part: AssetPart
    var color: Color
    var body: some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 10, height: 10)
            Text(verbatim: part.name).lineLimit(1)
            Spacer(minLength: 4)
            Text(part.shareText).monospacedDigit().foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct PartsRing: View {
    var parts: [AssetPart]
    var colors: PartColors
    var picked: String?

    var body: some View {
        Chart(parts) { part in
            SectorMark(angle: .value("Amount", part.amount.double), innerRadius: .ratio(0.68), angularInset: 1.5)
                .cornerRadius(3)
                .foregroundStyle(colors.color(part))
                .opacity(picked == nil || picked == part.id ? 1 : 0.35)
                .accessibilityLabel(part.name)
                .accessibilityValue(part.share.formatted(.percent.precision(.fractionLength(0))))
        }
        .chartLegend(.hidden)
    }
}

private struct PartsWidget: View {
    @Environment(Store.self) private var store
    var grouping: AssetGrouping
    var isSmall: Bool

    var body: some View {
        let db = store.db, base = db.settings.baseCurrency
        let parts = db.assetParts(by: grouping, limit: isSmall ? 4 : 6), colors = PartColors(parts, in: db, by: grouping)
        if parts.isEmpty { WidgetNote("Nothing to show yet.") } else if isSmall {
            VStack(alignment: .leading, spacing: 10) {
                PartsBar(parts: parts, colors: colors)
                ForEach(parts) { PartName(part: $0, color: colors.color($0)) }.font(.caption)
            }
        } else {
            HStack(spacing: 18) {
                ZStack {
                    PartsRing(parts: parts, colors: colors).allowsHitTesting(false)
                    VStack(spacing: 1) {
                        Text("Assets").font(.caption2).foregroundStyle(.secondary)
                        MoneyText(parts.reduce(0) { $0 + $1.amount }, base).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.5)
                    }
                    .padding(24)
                }
                .frame(width: 128, height: 128)
                VStack(spacing: 7) { ForEach(parts) { PartName(part: $0, color: colors.color($0)) } }.font(.footnote)
            }
        }
    }
}

/// The parts of a stacked chart by name, in as many columns as fit.
private struct PartsKey: View {
    var parts: [AssetPart]
    var colors: PartColors
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), alignment: .leading)], alignment: .leading, spacing: 4) {
            ForEach(parts) { part in
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 3).fill(colors.color(part)).frame(width: 9, height: 9)
                    Text(verbatim: part.name).lineLimit(1)
                }
            }
        }
        .font(.caption).foregroundStyle(.secondary)
        .accessibilityHidden(true)
    }
}

private struct HistoryChart: View {
    var history: AssetHistory
    var colors: PartColors
    var picked: Date?

    private struct Mark: Identifiable { var id: String; var date: Date; var part: AssetPart; var amount: Double }

    var body: some View {
        // Largest at the bottom, where a change is easiest to read.
        let marks = history.parts.enumerated().flatMap { i, part in
            history.points.map { Mark(id: "\(part.id)|\($0.date.timeIntervalSince1970)", date: $0.date, part: part, amount: $0.amounts[i].double) }
        }
        Chart(marks) { mark in
            BarMark(x: .value("Month", mark.date, unit: .month), y: .value("Amount", mark.amount), width: .ratio(0.72))
                .foregroundStyle(colors.color(mark.part))
                .opacity(picked == nil || picked == mark.date ? 1 : 0.4)
                .accessibilityLabel("\(mark.part.name), \(mark.date.formatted(.dateTime.month().year()))")
        }
        .moneyAxis()
        .chartLegend(.hidden)
    }
}

private struct HistoryWidget: View {
    @Environment(Store.self) private var store
    var grouping: AssetGrouping
    var months: Int
    var isSmall: Bool

    var body: some View {
        let db = store.db, history = db.assetHistory(by: grouping, months: months, limit: isSmall ? 3 : 6), colors = PartColors(history.parts, in: db, by: grouping)
        if history.parts.isEmpty { WidgetNote("Nothing to show yet.") } else {
            VStack(alignment: .leading, spacing: 10) {
                HistoryChart(history: history, colors: colors)
                    .chartXAxis(isSmall ? .hidden : .automatic).chartYAxis(isSmall ? .hidden : .automatic)
                    .frame(height: isSmall ? 84 : 170).allowsHitTesting(false)
                PartsKey(parts: history.parts, colors: colors)
            }
        }
    }
}

private struct BalanceChart: View {
    var history: [DatedWorth]
    var picked: Date?

    var body: some View {
        // A little debt shouldn't leave half the chart empty.
        let most = history.map(\.worth.assets.double).max() ?? 0, least = history.map(\.worth.debts.double).max() ?? 0, room = max(most, least, 1) * 0.06
        Chart(history) { month in
            BarMark(x: .value("Month", month.date, unit: .month), y: .value("Assets", month.worth.assets.double), width: .ratio(0.6))
                .foregroundStyle(Color.income).cornerRadius(3).opacity(picked == nil || picked == month.date ? 1 : 0.4)
            BarMark(x: .value("Month", month.date, unit: .month), y: .value("Debts", -month.worth.debts.double), width: .ratio(0.6))
                .foregroundStyle(Color.expense).cornerRadius(3).opacity(picked == nil || picked == month.date ? 1 : 0.4)
            RuleMark(y: .value("Zero", 0)).foregroundStyle(Color.secondary.opacity(0.4)).lineStyle(StrokeStyle(lineWidth: 1))
        }
        .chartYScale(domain: (least > 0 ? -least - room : 0)...(most + room))
        .moneyAxis()
        .chartLegend(.hidden)
    }
}

private struct BalanceWidget: View {
    @Environment(Store.self) private var store
    var months: Int
    var isSmall: Bool

    var body: some View {
        let db = store.db, base = db.settings.baseCurrency, history = db.worthHistory(months: months), now = history.last?.worth
        VStack(alignment: .leading, spacing: 10) {
            BalanceChart(history: history)
                .chartXAxis(isSmall ? .hidden : .automatic).chartYAxis(isSmall ? .hidden : .automatic)
                .frame(height: isSmall ? 74 : 150).allowsHitTesting(false)
            let figures = Group {
                KeyFigure(name: "Assets", color: .income, amount: now?.assets, currency: base)
                KeyFigure(name: "Debts", color: .expense, amount: now?.debts, currency: base)
            }
            .lineLimit(1).minimumScaleFactor(0.6)
            if isSmall { VStack(alignment: .leading, spacing: 6) { figures } } else { HStack { figures } }
        }
    }
}

/// One account's move, with a bar that shows how big it is next to the others.
private struct ChangeRow: View {
    var account: Account
    var change: AccountChange
    var most: Decimal
    var currency: String
    var showsBar = true

    var body: some View {
        HStack(spacing: 10) {
            IconBadge(icon: account.icon, color: account.color, size: showsBar ? 32 : 24)
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(verbatim: account.name).lineLimit(1)
                    Spacer(minLength: 4)
                    if showsBar { ChangeText(amount: change.amount, currency: currency).font(.subheadline.weight(.medium)) }
                }
                if showsBar {
                    GeometryReader { space in
                        Capsule().fill(change.amount > 0 ? Color.income : Color.expense)
                            .frame(width: max(4, space.size.width * (most > 0 ? (abs(change.amount) / most).double : 0)))
                    }
                    .frame(height: 5).accessibilityHidden(true)
                } else { ChangeText(amount: change.amount, currency: currency).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7) }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct ChangesWidget: View {
    @Environment(Store.self) private var store
    var months: Int
    var isSmall: Bool

    var body: some View {
        let db = store.db, changes = db.accountChanges(months: months)
        VStack(alignment: .leading, spacing: isSmall ? 8 : 12) {
            Text(rangeTitle(months)).font(.caption).foregroundStyle(.secondary)
            if changes.isEmpty { WidgetNote("No account has moved.") }
            ForEach(changes.prefix(isSmall ? 3 : 5)) { change in
                if let account = db.account(change.id) {
                    ChangeRow(account: account, change: change, most: abs(changes[0].amount), currency: db.settings.baseCurrency, showsBar: !isSmall)
                }
            }
            .font(isSmall ? .caption : .subheadline)
        }
    }
}

private struct CardBill: Identifiable {
    var account: Account
    var owed: Decimal
    var due: Decimal?
    var date: Date?
    var id: UUID { account.id }

    /// Cards that owe something, the soonest first.
    static func all(_ db: Database) -> [CardBill] {
        let balances = db.balances()
        return db.openAccounts().filter { $0.type == .creditCard }.map { card in
            let status = db.creditStatus(card.id)
            return CardBill(account: card, owed: max(0, -(balances[card.id] ?? 0)), due: status?.statementDue, date: status?.dueDate)
        }
        .filter { $0.owed > 0 || $0.due ?? 0 > 0 }
        .sorted { ($0.due ?? 0 > 0 ? $0.date ?? .distantFuture : .distantFuture, $1.owed) < ($1.due ?? 0 > 0 ? $1.date ?? .distantFuture : .distantFuture, $0.owed) }
    }
}

private struct CardBillRow: View {
    var bill: CardBill
    var isSmall: Bool

    var body: some View {
        let isDue = bill.due ?? 0 > 0
        HStack(spacing: 10) {
            IconBadge(icon: bill.account.icon, color: bill.account.color, size: isSmall ? 24 : 32)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: bill.account.name).lineLimit(1)
                Group {
                    if isDue, let date = bill.date { Text("due \(date.formatted(.dateTime.day().month()))") } else { Text("Owed so far") }
                }
                .font(.caption2).foregroundStyle(.secondary)
                if isSmall { amount(isDue) }
            }
            if !isSmall { Spacer(minLength: 4); amount(isDue) }
        }
        .accessibilityElement(children: .combine)
    }

    private func amount(_ isDue: Bool) -> some View {
        MoneyText(isDue ? bill.due ?? 0 : bill.owed, bill.account.currency).fontWeight(.semibold).lineLimit(1).minimumScaleFactor(0.7)
    }
}

private struct CardsWidget: View {
    @Environment(Store.self) private var store
    var isSmall: Bool

    var body: some View {
        let bills = CardBill.all(store.db)
        VStack(alignment: .leading, spacing: isSmall ? 8 : 12) {
            if bills.isEmpty { WidgetNote("No card needs paying.") }
            ForEach(bills.prefix(isSmall ? 2 : 4)) { CardBillRow(bill: $0, isSmall: isSmall) }.font(isSmall ? .caption : .subheadline)
            if bills.count > (isSmall ? 2 : 4) { Text("\(bills.count - (isSmall ? 2 : 4)) more").font(.caption).foregroundStyle(.secondary) }
        }
    }
}

private struct DebtsWidget: View {
    @Environment(Store.self) private var store
    var isSmall: Bool

    var body: some View {
        let db = store.db, base = db.settings.baseCurrency, balances = db.balances()
        let people = db.openAccounts().filter { $0.type == .receivable || $0.type == .payable }
        let worth = people.map { db.toBase(balances[$0.id] ?? 0, $0.currency) }
        let layout = isSmall ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 28))
        if people.isEmpty { WidgetNote("Nothing lent or borrowed") } else {
            layout {
                Figure("Owed to you", worth.filter { $0 > 0 }.reduce(0, +), base)
                Figure("You owe", -worth.filter { $0 < 0 }.reduce(0, +), base)
            }
        }
    }
}

private struct OneAccountWidget: View {
    @Environment(Store.self) private var store
    var account: Account
    var months: Int
    var isSmall: Bool

    var body: some View {
        let db = store.db
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                IconBadge(icon: account.icon, color: account.color, size: isSmall ? 24 : 36)
                MoneyText(db.balance(account.id), account.currency).font(.system(isSmall ? .subheadline : .title2, design: .rounded).weight(.semibold)).lineLimit(1).minimumScaleFactor(0.5)
            }
            Sparkline(points: db.balanceHistory(account.id, months: months), color: .income).frame(height: isSmall ? 50 : 90)
            Text(rangeTitle(months)).font(.caption2).foregroundStyle(.secondary)
        }
    }
}

// MARK: Pages

/// A widget at full size, with its figures in a list.
struct WidgetPage: View {
    @State var widget: AccountWidget

    var body: some View {
        Group {
            switch widget.kind {
            case .worth: NetWorthView(count: widget.months)
            case .parts: PartsPage(grouping: $widget.grouping)
            case .history: HistoryPage(grouping: $widget.grouping, months: $widget.months)
            case .balance: BalancePage(months: $widget.months)
            case .changes: ChangesPage(months: $widget.months)
            case .cards: CardsPage()
            case .debts: DebtsView()
            case .account: EmptyNote(title: "Nothing to show", icon: "building.columns", text: "Add an account first.")
            }
        }
        .listLook()
        .navigationTitle(widget.kind.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct RangePicker: View {
    var ranges: [Int]
    @Binding var months: Int
    var body: some View {
        Picker("Range", selection: $months) { ForEach(ranges, id: \.self) { Text(rangeTitle($0)).tag($0) } }.pickerStyle(.segmented)
    }
}

private struct GroupingPicker: View {
    @Binding var grouping: AssetGrouping
    var body: some View {
        Picker("Divide by", selection: $grouping) { ForEach(AssetGrouping.allCases, id: \.self) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
    }
}

private struct PartsPage: View {
    @Environment(Store.self) private var store
    @Binding var grouping: AssetGrouping

    var body: some View {
        let db = store.db, base = db.settings.baseCurrency, balances = db.balances(asOf: Date())
        // The ring folds small parts together. The list below names every one.
        let ring = db.assetParts(by: grouping, limit: 7), all = db.assetParts(by: grouping, limit: .max), colors = PartColors(ring, in: db, by: grouping)
        List {
            Section {
                GroupingPicker(grouping: $grouping)
                if ring.isEmpty { WidgetNote("Nothing to show yet.") } else {
                    ZStack {
                        PartsRing(parts: ring, colors: colors)
                        VStack(spacing: 2) {
                            Text("Assets").font(.caption).foregroundStyle(.secondary)
                            MoneyText(all.reduce(0) { $0 + $1.amount }, base).font(.system(.title3, design: .rounded).weight(.semibold)).lineLimit(1).minimumScaleFactor(0.5)
                        }
                        .padding(48)
                    }
                    .frame(height: 230)
                    .padding(.vertical, 8)
                }
            }
            Section {
                ForEach(all) { part in
                    let shown = ring.contains { $0.id == part.id }
                    DisclosureGroup {
                        ForEach(part.accounts.compactMap { db.account($0) }) { account in
                            NavigationLink(value: AccountsPage.account(account.id)) { AccountRow(account: account, balance: balances[account.id] ?? 0) }
                        }
                    } label: {
                        HStack(spacing: 10) {
                            RoundedRectangle(cornerRadius: 4).fill(shown ? colors.color(part) : .gray).frame(width: 14, height: 14)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: part.name)
                                Text(part.share.formatted(.percent.precision(.fractionLength(1)))).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            MoneyText(part.amount, base)
                        }
                    }
                }
            } footer: { Text("Accounts you owe on, and those excluded from net worth, are not part of this.") }
        }
    }
}

private struct HistoryPage: View {
    @Environment(Store.self) private var store
    @Binding var grouping: AssetGrouping
    @Binding var months: Int

    var body: some View {
        let db = store.db, history = db.assetHistory(by: grouping, months: months)
        List {
            Section { GroupingPicker(grouping: $grouping); RangePicker(ranges: AccountWidget.Kind.history.ranges, months: $months) }
            if history.parts.isEmpty { WidgetNote("Nothing to show yet.") } else {
                HistoryDetail(history: history, colors: PartColors(history.parts, in: db, by: grouping), currency: db.settings.baseCurrency)
            }
        }
    }
}

/// Keeps the touched month to itself, so moving a finger never adds everything up again.
private struct HistoryDetail: View {
    var history: AssetHistory
    var colors: PartColors
    var currency: String
    @State private var picked: Date?

    var body: some View {
        let chosen = picked.flatMap { date in history.points.last { $0.date <= date } }, point = chosen ?? history.points.last
        Section {
            if let point {
                VStack(alignment: .leading, spacing: 2) {
                    Text(point.date.formatted(.dateTime.month(.wide).year())).font(.caption).foregroundStyle(.secondary)
                    MoneyText(point.amounts.reduce(0, +), currency).font(.system(.title2, design: .rounded).weight(.semibold))
                }
            }
            HistoryChart(history: history, colors: colors, picked: chosen?.date).chartXSelection(value: $picked).frame(height: 240).padding(.vertical, 8)
        } footer: { Text("Other currencies are converted at today's rate.") }
        Section {
            ForEach(Array(history.parts.enumerated()), id: \.element.id) { i, part in
                HStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 4).fill(colors.color(part)).frame(width: 14, height: 14)
                    Text(verbatim: part.name)
                    Spacer()
                    MoneyText(point?.amounts[i] ?? 0, currency)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

private struct BalancePage: View {
    @Environment(Store.self) private var store
    @Binding var months: Int

    var body: some View {
        List {
            Section { RangePicker(ranges: AccountWidget.Kind.balance.ranges, months: $months) }
            BalanceDetail(history: store.db.worthHistory(months: months), currency: store.db.settings.baseCurrency)
        }
    }
}

private struct BalanceDetail: View {
    var history: [DatedWorth]
    var currency: String
    @State private var picked: Date?

    var body: some View {
        let chosen = picked.flatMap { date in history.last { $0.date <= date } }, month = chosen ?? history.last
        Section {
            if let month {
                Text(month.date.formatted(.dateTime.month(.wide).year())).font(.caption).foregroundStyle(.secondary)
                HStack {
                    KeyFigure(name: "Assets", color: .income, amount: month.worth.assets, currency: currency)
                    KeyFigure(name: "Debts", color: .expense, amount: month.worth.debts, currency: currency)
                }
                .lineLimit(1).minimumScaleFactor(0.6)
            }
            BalanceChart(history: history, picked: chosen?.date).chartXSelection(value: $picked).frame(height: 230).padding(.vertical, 8)
        } footer: { Text("Other currencies are converted at today's rate.") }
        Section("By month") {
            ForEach(history.reversed()) { month in
                LabeledContent {
                    MoneyText(month.worth.total, currency)
                } label: {
                    Text(month.date.formatted(.dateTime.month(.wide).year()))
                    HStack(spacing: 4) { MoneyText(month.worth.assets, currency); Text(verbatim: "−"); MoneyText(month.worth.debts, currency) }.font(.caption)
                }
            }
        }
    }
}

private struct ChangesPage: View {
    @Environment(Store.self) private var store
    @Binding var months: Int

    var body: some View {
        let db = store.db, changes = db.accountChanges(months: months), base = db.settings.baseCurrency
        List {
            Section {
                RangePicker(ranges: AccountWidget.Kind.changes.ranges, months: $months)
                LabeledContent("Net worth") { ChangeText(amount: changes.reduce(0) { $0 + $1.amount }, currency: base) }
            }
            Section {
                if changes.isEmpty { WidgetNote("No account has moved.") }
                ForEach(changes) { change in
                    if let account = db.account(change.id) {
                        NavigationLink(value: AccountsPage.account(account.id)) { ChangeRow(account: account, change: change, most: abs(changes[0].amount), currency: base) }
                    }
                }
            } footer: { Text("Moving money between your own accounts shows here too, once for each account.") }
        }
    }
}

private struct CardsPage: View {
    @Environment(Store.self) private var store

    var body: some View {
        let bills = CardBill.all(store.db)
        List {
            if bills.isEmpty { WidgetNote("No card needs paying.") }
            ForEach(bills) { bill in
                Section {
                    NavigationLink(value: AccountsPage.account(bill.id)) { CardBillRow(bill: bill, isSmall: false) }
                    if let limit = bill.account.creditLimit, limit > 0 {
                        ProgressView(value: min((bill.owed / limit).double, 1)) {
                            Text("\((bill.owed / limit).double.formatted(.percent.precision(.fractionLength(0)))) of your limit used").font(.caption)
                        }
                    }
                }
            }
            Section {} footer: { Text("Set a statement day and a payment due day on a card to see what is due and when.") }
        }
    }
}

// MARK: Adding and arranging

struct AccountsLayoutSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var added = 0

    var body: some View {
        @Bindable var layout = AccountsLayout.shared
        NavigationStack {
            List {
                Section {
                    Picker("Show accounts as", selection: $layout.tiles) { Text("List").tag(false); Text("Tiles").tag(true) }.pickerStyle(.segmented)
                    NavigationLink { SortAccountsView() } label: { Label("Groups and icons", systemImage: "square.grid.2x2") }
                } header: { Text("Show accounts as") }
                Section {
                    if layout.widgets.isEmpty { WidgetNote("No widgets. Add one below.") }
                    ForEach(layout.widgets) { widget in
                        HStack(spacing: 12) {
                            Button("Remove", systemImage: "minus.circle.fill") { Layout.shared.animate { layout.remove(widget) } }
                                .labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.red)
                                .accessibilityIdentifier("remove-\(widget.kind.rawValue)")
                            Label(widget.kind.title, systemImage: widget.kind.icon)
                            Spacer()
                            Text(widget.isSmall ? "Half width" : "Full width").font(.caption).foregroundStyle(.secondary)
                            Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary).accessibilityHidden(true)
                        }
                    }
                    .onMove { layout.widgets.move(fromOffsets: $0, toOffset: $1) }
                } header: { Text("On the page") } footer: { Text("Touch and hold a row, then drag it to change the order. Two half width widgets next to each other share a row. The menu on each widget changes its size and what it shows.") }
                Section("Add a widget") {
                    ForEach(AccountWidget.Kind.allCases) { kind in
                        Button { Layout.shared.animate { layout.widgets.append(AccountWidget(kind)) }; added += 1 } label: {
                            HStack(spacing: 12) {
                                IconBadge(icon: kind.icon, color: "blue", size: 32)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(kind.title).foregroundStyle(Color.primary)
                                    Text(kind.summary).font(.caption).foregroundStyle(Color.secondary).multilineTextAlignment(.leading)
                                }
                                Spacer(minLength: 4)
                                Image(systemName: "plus.circle.fill").font(.title3)
                            }
                        }
                        .accessibilityIdentifier("add-\(kind.rawValue)")
                    }
                }
                Section { Button("Back to the standard widgets", role: .destructive) { Layout.shared.animate { layout.reset() } } }
            }
            .listLook()
            .sensoryFeedback(.success, trigger: added)
            .navigationTitle("Arrange accounts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
