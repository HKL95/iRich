import Charts
import IRichCore
import SwiftUI

// The cards about accounts and what is in them. They can go on any page that shows cards.

/// How the parts of a whole are drawn.
enum PartsShape: String, CaseIterable {
    case ring, bars, blocks
    var title: LocalizedStringKey { self == .ring ? "Ring" : self == .bars ? "Bars" : "Blocks" }
}

/// How parts are drawn over time.
enum HistoryShape: String, CaseIterable {
    case stacked, lines, share
    var title: LocalizedStringKey { self == .stacked ? "Stacked bars" : self == .lines ? "Lines" : "Share of the total" }
}

extension CardSize {
    static let full: [CardSize] = [.small, .tall, .medium, .large, .huge]

    /// The value for this size. Slim cards draw no content.
    func pick<Value>(_ small: Value, tall: Value, _ medium: Value, large: Value, huge: Value) -> Value {
        switch self {
        case .slim, .medium: medium
        case .small: small
        case .tall: tall
        case .large: large
        case .huge: huge
        }
    }
}

extension CardBoard {
    static let accounts = CardBoard("cards.accounts", groups: [.assets, .spending, .everyday], standard: [
        Card("assets.worth"), Card("assets.parts", .small, options: ["shape": "ring"]), Card("assets.changes", .small, options: ["months": "1"]), Card("assets.history", options: ["shape": "stacked"]),
    ], old: oldWidgets)

    /// The widgets as the first version of the page saved them.
    private static func oldWidgets() -> [Card]? {
        struct Widget: Decodable { var kind: String; var isSmall: Bool?; var months: Int?; var grouping: String?; var account: UUID? }
        struct Maybe: Decodable { var widget: Widget?; init(from decoder: Decoder) throws { widget = try? Widget(from: decoder) } }
        struct Saved: Decodable { var widgets: [Maybe] }
        guard let data = UserDefaults.standard.data(forKey: "accountsCards"), let saved = try? JSONDecoder().decode(Saved.self, from: data) else { return nil }
        return saved.widgets.compactMap(\.widget).map { old in
            var options: [String: String] = [:]
            options["months"] = old.months.map(String.init)
            options["grouping"] = old.grouping
            options["account"] = old.account?.uuidString
            return Card("assets.\(old.kind)", old.isSmall == true ? .small : .medium, options: options)
        }
    }
}

private struct GroupingChoice: View {
    @Binding var card: Card
    var usual = AssetGrouping.heading
    var body: some View { Picker("Divide by", selection: $card.choice("grouping", usual)) { ForEach(AssetGrouping.allCases, id: \.self) { Text($0.title).tag($0) } } }
}

private struct MonthsChoice: View {
    @Binding var card: Card
    var ranges = [6, 12, 36]
    var usual = 12
    var body: some View { Picker("Range", selection: $card.number("months", usual)) { ForEach(ranges, id: \.self) { Text(rangeTitle($0)).tag($0) } } }
}

private struct SortChoice: View {
    @Binding var card: Card
    var body: some View { Picker("Sort by", selection: $card.choice("sort", AssetSort.amount)) { ForEach(AssetSort.allCases, id: \.self) { Text($0.title).tag($0) } } }
}

private struct AccountChoice: View {
    @Environment(Store.self) private var store
    @Binding var card: Card
    var body: some View {
        Picker("Account", selection: $card.uuid("account")) {
            Text("First account").tag(UUID?.none)
            ForEach(store.db.openAccounts()) { IconLabel($0.name, $0.icon).tag(Optional($0.id)) }
        }
    }
}

private func chosenAccount(_ card: Card, _ db: Database) -> Account? { db.account(card.uuid("account")) ?? db.openAccounts().first }

/// One figure for a folded card, read from the data when it is drawn.
private struct FoldedFigure: View {
    @Environment(Store.self) private var store
    var isChange = false
    var amount: (Database) -> Decimal
    var body: some View {
        let db = store.db
        if isChange { ChangeText(amount: amount(db), currency: db.settings.baseCurrency) } else { MoneyText(amount(db), db.settings.baseCurrency) }
    }
}

extension CardKind {
    static let assets: [CardKind] = [
        CardKind("assets.worth", "Net worth", "Everything you own minus what you owe, and how it grew", icon: "chart.line.uptrend.xyaxis", group: .assets, sizes: CardSize.full, isHero: true) {
            WorthCard(months: $0.number("months", 12), size: $0.size)
        }
        .choices { MonthsChoice(card: $0) }
        .figure { _ in FoldedFigure { $0.netWorth().total } }
        .page { NetWorthView(count: $0.number("months", 12)).listLook() },

        CardKind("assets.parts", "What you own", "How your money is divided, as a ring, bars or blocks", icon: "chart.pie", group: .assets, sizes: CardSize.full) {
            PartsCard(grouping: $0.choice("grouping", .heading), side: $0.choice("side", .owned), shape: $0.choice("shape", .ring), size: $0.size)
        }
        .choices { card in
            GroupingChoice(card: card)
            Picker("Shape", selection: card.choice("shape", PartsShape.ring)) { ForEach(PartsShape.allCases, id: \.self) { Text($0.title).tag($0) } }
            Picker("Show", selection: card.choice("side", AssetSide.owned)) { Text("What you own").tag(AssetSide.owned); Text("What you owe").tag(AssetSide.owed) }
        }
        .figure { card in FoldedFigure { db in card.choice("side", AssetSide.owned) == .owned ? db.netWorth().assets : db.netWorth().debts } }
        .named { card, _ in card.choice("side", AssetSide.owned) == .owed ? String(localized: "What you owe") : nil }
        .page { PartsPage(grouping: $0.choice("grouping", .heading), shape: $0.choice("shape", .ring), side: $0.choice("side", .owned)) },

        CardKind("assets.history", "Growth by type", "How each part of your money grew, month by month", icon: "chart.bar.xaxis", group: .assets, sizes: CardSize.full) {
            HistoryCard(grouping: $0.choice("grouping", .heading), months: $0.number("months", 12), shape: $0.choice("shape", .stacked), size: $0.size)
        }
        .choices { card in
            GroupingChoice(card: card)
            Picker("Shape", selection: card.choice("shape", HistoryShape.stacked)) { ForEach(HistoryShape.allCases, id: \.self) { Text($0.title).tag($0) } }
            MonthsChoice(card: card)
        }
        .named { card, _ in
            switch card.choice("grouping", AssetGrouping.heading) {
            case .heading: nil
            case .currency: String(localized: "Growth by currency")
            case .bank: String(localized: "Growth by bank")
            case .account: String(localized: "Growth by account")
            }
        }
        .page { HistoryPage(grouping: $0.choice("grouping", .heading), months: $0.number("months", 12), shape: $0.choice("shape", .stacked)) },

        CardKind("assets.balances", "Balances compared", "Every balance as a bar, by account, type, bank or currency", icon: "chart.bar.doc.horizontal", group: .assets, sizes: CardSize.full) {
            BalancesCard(grouping: $0.choice("grouping", .account), sort: $0.choice("sort", .amount), size: $0.size)
        }
        .choices { GroupingChoice(card: $0, usual: .account); SortChoice(card: $0) }
        .page { BalancesPage(grouping: $0.choice("grouping", .account), sort: $0.choice("sort", .amount)) },

        CardKind("assets.gains", "Gain each month", "How much your net worth rose or fell in each month", icon: "plus.forwardslash.minus", group: .assets, sizes: CardSize.full) {
            GainsCard(months: $0.number("months", 12), size: $0.size)
        }
        .choices { MonthsChoice(card: $0) }
        .figure { _ in FoldedFigure(isChange: true) { $0.worthChanges(months: 1).last?.value ?? 0 } }
        .page { GainsPage(months: $0.number("months", 12)) },

        CardKind("assets.flow", "Money in and out", "What came into each account, type or bank, and what went out", icon: "arrow.left.arrow.right", group: .assets, sizes: CardSize.full) {
            FlowCard(grouping: $0.choice("grouping", .account), months: $0.number("months", 1), size: $0.size)
        }
        .choices { GroupingChoice(card: $0, usual: .account); MonthsChoice(card: $0, ranges: [1, 3, 12], usual: 1) }
        .page { FlowPage(grouping: $0.choice("grouping", .account), months: $0.number("months", 1)) },

        CardKind("assets.balance", "Assets and debts", "What you own against what you owe, month by month", icon: "scalemass", group: .assets, sizes: CardSize.full) {
            BalanceCard(months: $0.number("months", 12), size: $0.size)
        }
        .choices { MonthsChoice(card: $0) }
        .page { BalancePage(months: $0.number("months", 12)) },

        CardKind("assets.changes", "What moved", "The accounts that rose or fell the most", icon: "arrow.up.arrow.down", group: .assets, sizes: CardSize.full, options: ["months": "1"]) {
            ChangesCard(months: $0.number("months", 1), size: $0.size)
        }
        .choices { MonthsChoice(card: $0, ranges: [1, 3, 12], usual: 1) }
        .page { ChangesPage(months: $0.number("months", 1)) },

        CardKind("assets.limits", "Credit used", "How much of each card's limit is used", icon: "gauge.with.dots.needle.50percent", group: .assets, sizes: CardSize.full) { LimitsCard(size: $0.size) }
            .page { _ in LimitsPage() },

        CardKind("assets.cards", "Cards to pay", "What each credit card needs, and by when", icon: "creditcard", group: .assets, sizes: CardSize.full) { CardsCard(size: $0.size) }
            .page { _ in CardsPage() },

        CardKind("assets.debts", "Lent and borrowed", "What others owe you, and what you owe them", icon: "person.2", group: .assets, sizes: [.small, .medium]) { DebtsCard(isSmall: $0.isSmall) }
            .page { _ in DebtsView().listLook().navigationTitle("Lent and borrowed").navigationBarTitleDisplayMode(.inline) },

        CardKind("assets.account", "One account", "The balance of an account you choose, over time", icon: "building.columns", group: .assets, sizes: CardSize.full) { OneAccountCard(card: $0) }
            .choices { AccountChoice(card: $0); MonthsChoice(card: $0) }
            .named { card, db in chosenAccount(card, db)?.name }
            .page { card in if let account = chosenAccount(card, Store.shared.db) { AccountDetail(id: account.id) } },
    ]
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
    var title: LocalizedStringKey { self == .heading ? "Type" : self == .currency ? "Currency" : self == .bank ? "Bank" : "Account" }
}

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
            case .bank, .account: give(account.part(by: grouping).id, nil)
            }
        }
        // With more than eight, those on show take over the colours of those that aren't.
        used = Set(parts.compactMap { slots[$0.id] })
        for part in parts where !part.isRest { give(part.id, nil) }
    }

    func color(_ part: AssetPart) -> Color { part.isRest ? .gray : slots[part.id].map { Color.series[$0] } ?? .gray }
}

// MARK: Content

private struct WidgetNote: View {
    @Environment(\.isCardPreview) private var isPreview
    var text: LocalizedStringKey
    init(_ text: LocalizedStringKey) { self.text = text }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if isPreview { Image(systemName: "chart.bar.xaxis").font(.largeTitle).foregroundStyle(.tertiary) }
            Text(text).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.leading)
        }
    }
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

private struct WorthCard: View {
    @Environment(Store.self) private var store
    var months: Int
    var size: CardSize

    var body: some View {
        let isSmall = size.isHalf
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
            Sparkline(points: points, color: .white).frame(height: size.pick(44, tall: 150, 72, large: 150, huge: 290))
            if size == .tall {
                VStack(alignment: .leading, spacing: 6) { Figure("Assets", now.assets, base); Figure("Debts", now.debts, base) }
            } else if !isSmall {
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

extension AssetPart {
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

struct PartsRing: View {
    var parts: [AssetPart]
    var colors: PartColors
    var picked: String?
    /// How much of the middle is empty. Nothing makes it a pie.
    var hole = 0.68
    var showsShares = false

    var body: some View {
        Chart(parts) { part in
            SectorMark(angle: .value("Amount", part.amount.double), innerRadius: .ratio(hole), angularInset: 1.5)
                .cornerRadius(3)
                .foregroundStyle(colors.color(part))
                .opacity(picked == nil || picked == part.id ? 1 : 0.35)
                .annotation(position: .overlay) {
                    // A thin slice has no room for text.
                    if showsShares, part.share >= 0.07 {
                        Text(part.shareText).font(.caption2.bold()).padding(.horizontal, 5).padding(.vertical, 2).background(.regularMaterial, in: Capsule())
                    }
                }
                .accessibilityLabel(part.name)
                .accessibilityValue(part.share.formatted(.percent.precision(.fractionLength(0))))
        }
        .chartLegend(.hidden)
    }
}

/// The parts of a whole as blocks, each as big as its share.
struct PartsBlocks: View {
    var parts: [AssetPart]
    var colors: PartColors
    var currency: String

    var body: some View {
        GeometryReader { space in
            let blocks = Blocks.layout(parts.map(\.share), width: space.size.width, height: space.size.height)
            ForEach(Array(zip(parts, blocks)), id: \.0.id) { part, block in
                let color = colors.color(part), width = max(block.width - 3, 1), height = max(block.height - 3, 1)
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: min(9, width / 3, height / 3)).fill(color.opacity(0.26))
                        .strokeBorder(color, lineWidth: 1.5)
                    if width > 46, height > 32 {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: part.name).font(.caption.weight(.semibold)).lineLimit(height > 60 ? 2 : 1)
                            Text(part.shareText).font(.caption2).foregroundStyle(.secondary)
                            if width > 100, height > 64 { MoneyText(part.amount, currency).font(.caption2).foregroundStyle(.secondary) }
                        }
                        .minimumScaleFactor(0.8).padding(6)
                    }
                }
                .frame(width: width, height: height)
                .position(x: block.x + block.width / 2, y: block.y + block.height / 2)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(part.name), \(part.shareText)")
            }
        }
    }
}

/// The parts of a whole as one bar each, longest first.
struct PartsRows: View {
    var parts: [AssetPart]
    var colors: PartColors
    var currency: String
    var isSmall: Bool

    var body: some View {
        let most = parts.map(\.share).max() ?? 1
        VStack(spacing: isSmall ? 7 : 10) {
            ForEach(parts) { part in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(verbatim: part.name).lineLimit(1)
                        Spacer(minLength: 4)
                        if !isSmall { MoneyText(part.amount, currency).foregroundStyle(.secondary) }
                        Text(part.shareText).monospacedDigit().fontWeight(.medium)
                    }
                    .font(isSmall ? .caption2 : .footnote)
                    GeometryReader { space in Capsule().fill(colors.color(part)).frame(width: max(4, space.size.width * (most > 0 ? part.share / most : 0))) }
                        .frame(height: isSmall ? 5 : 8).accessibilityHidden(true)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

private struct PartsCard: View {
    @Environment(Store.self) private var store
    var grouping: AssetGrouping
    var side: AssetSide
    var shape: PartsShape
    var size: CardSize

    var body: some View {
        let isSmall = size.isHalf
        let db = store.db, base = db.settings.baseCurrency
        let parts = db.assetParts(by: grouping, side: side, limit: size.pick(shape == .ring ? 5 : 4, tall: shape == .bars ? 8 : 6, 6, large: 8, huge: shape == .bars ? 12 : 8)), colors = PartColors(parts, in: db, by: grouping)
        if parts.isEmpty { WidgetNote(side == .owned ? "Nothing to show yet." : "You owe nothing.") } else {
            switch shape {
            case .bars: PartsRows(parts: parts, colors: colors, currency: base, isSmall: isSmall)
            case .blocks: PartsBlocks(parts: parts, colors: colors, currency: base).frame(height: size.pick(108, tall: 240, 170, large: 270, huge: 430))
            case .ring:
                if size == .tall {
                    VStack(spacing: 12) { ring(parts, colors, base).frame(height: 126); names(parts, colors) }
                } else if isSmall {
                    VStack(spacing: 6) {
                        PartsRing(parts: parts, colors: colors).frame(height: 86)
                        if let first = parts.first { PartName(part: first, color: colors.color(first)).font(.caption) }
                    }
                } else if size == .large || size == .huge {
                    VStack(spacing: 14) { ring(parts, colors, base).frame(height: size == .huge ? 310 : 200); names(parts, colors) }
                } else {
                    HStack(spacing: 18) { ring(parts, colors, base).frame(width: 128, height: 128); names(parts, colors) }
                }
            }
        }
    }

    private func ring(_ parts: [AssetPart], _ colors: PartColors, _ base: String) -> some View {
        ZStack {
            PartsRing(parts: parts, colors: colors)
            VStack(spacing: 1) {
                Text(side == .owned ? "Assets" : "Debts").font(.caption2).foregroundStyle(.secondary)
                MoneyText(parts.reduce(0) { $0 + $1.amount }, base).font(size == .large || size == .huge ? .title3.weight(.semibold) : .caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.5)
            }
            .padding(24)
        }
    }

    private func names(_ parts: [AssetPart], _ colors: PartColors) -> some View {
        VStack(spacing: 7) { ForEach(parts) { PartName(part: $0, color: colors.color($0)) } }.font(size == .tall ? .caption : .footnote)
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
    var shape = HistoryShape.stacked
    var picked: Date?

    private struct Mark: Identifiable { var id: String; var date: Date; var part: AssetPart; var amount: Double }

    var body: some View {
        // Largest at the bottom, where a change is easiest to read.
        let marks = history.parts.enumerated().flatMap { i, part in
            history.points.map { Mark(id: "\(part.id)|\($0.date.timeIntervalSince1970)", date: $0.date, part: part, amount: $0.amounts[i].double) }
        }
        if shape == .lines {
            Chart(marks) { mark in
                LineMark(x: .value("Month", mark.date), y: .value("Amount", mark.amount), series: .value("Part", mark.part.id))
                    .foregroundStyle(colors.color(mark.part)).lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round)).interpolationMethod(.monotone)
                    .accessibilityLabel("\(mark.part.name), \(mark.date.formatted(.dateTime.month().year()))")
                if mark.date == picked || picked == nil && mark.date == history.points.last?.date {
                    PointMark(x: .value("Month", mark.date), y: .value("Amount", mark.amount)).foregroundStyle(colors.color(mark.part)).symbolSize(40)
                }
            }
            .moneyAxis()
            .chartLegend(.hidden)
        } else {
            let bars = Chart(marks) { mark in
                BarMark(x: .value("Month", mark.date, unit: .month), y: .value("Amount", mark.amount), width: .ratio(0.72), stacking: shape == .share ? .normalized : .standard)
                    .foregroundStyle(colors.color(mark.part))
                    .opacity(picked == nil || picked == mark.date ? 1 : 0.4)
                    .accessibilityLabel("\(mark.part.name), \(mark.date.formatted(.dateTime.month().year()))")
            }
            .chartLegend(.hidden)
            if shape == .share { bars.chartYAxis { AxisMarks(format: FloatingPointFormatStyle<Double>.Percent()) } } else { bars.moneyAxis() }
        }
    }
}

private struct HistoryCard: View {
    @Environment(Store.self) private var store
    var grouping: AssetGrouping
    var months: Int
    var shape: HistoryShape
    var size: CardSize

    var body: some View {
        let isSmall = size.isHalf
        let db = store.db, history = db.assetHistory(by: grouping, months: months, limit: size.pick(3, tall: 5, 6, large: 6, huge: 8)), colors = PartColors(history.parts, in: db, by: grouping)
        if history.parts.isEmpty { WidgetNote("Nothing to show yet.") } else {
            VStack(alignment: .leading, spacing: 10) {
                HistoryChart(history: history, colors: colors, shape: shape)
                    .chartXAxis(isSmall ? .hidden : .automatic).chartYAxis(isSmall ? .hidden : .automatic)
                    .frame(height: size.pick(84, tall: 170, 160, large: 270, huge: 420))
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

private struct BalanceCard: View {
    @Environment(Store.self) private var store
    var months: Int
    var size: CardSize

    var body: some View {
        let isSmall = size.isHalf
        let db = store.db, base = db.settings.baseCurrency, history = db.worthHistory(months: months), now = history.last?.worth
        VStack(alignment: .leading, spacing: 10) {
            BalanceChart(history: history)
                .chartXAxis(isSmall ? .hidden : .automatic).chartYAxis(isSmall ? .hidden : .automatic)
                .frame(height: size.pick(60, tall: 160, 150, large: 250, huge: 410))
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

private struct ChangesCard: View {
    @Environment(Store.self) private var store
    var months: Int
    var size: CardSize

    var body: some View {
        let isSmall = size.isHalf
        let db = store.db, changes = db.accountChanges(months: months)
        VStack(alignment: .leading, spacing: isSmall ? 8 : 12) {
            Text(rangeTitle(months)).font(.caption).foregroundStyle(.secondary)
            if changes.isEmpty { WidgetNote("No account has moved.") }
            ForEach(changes.prefix(size.pick(2, tall: 5, 5, large: 8, huge: 12))) { change in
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

private struct CardsCard: View {
    @Environment(Store.self) private var store
    var size: CardSize

    var body: some View {
        let isSmall = size.isHalf, limit = size.pick(2, tall: 4, 4, large: 7, huge: 11)
        let bills = CardBill.all(store.db)
        VStack(alignment: .leading, spacing: isSmall ? 8 : 12) {
            if bills.isEmpty { WidgetNote("No card needs paying.") }
            ForEach(bills.prefix(limit)) { CardBillRow(bill: $0, isSmall: isSmall) }.font(isSmall ? .caption : .subheadline)
            if bills.count > limit { Text("\(bills.count - limit) more").font(.caption).foregroundStyle(.secondary) }
        }
    }
}

private struct DebtsCard: View {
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

private struct OneAccountCard: View {
    @Environment(Store.self) private var store
    var card: Card

    var body: some View {
        let db = store.db, months = card.number("months", 12), isSmall = card.isSmall
        if let account = chosenAccount(card, db) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    IconBadge(icon: account.icon, color: account.color, size: isSmall ? 24 : 36)
                    MoneyText(db.balance(account.id), account.currency).font(.system(isSmall ? .subheadline : .title2, design: .rounded).weight(.semibold)).lineLimit(1).minimumScaleFactor(0.5)
                }
                Sparkline(points: db.balanceHistory(account.id, months: months), color: .income).frame(height: card.size.pick(50, tall: 170, 90, large: 180, huge: 360))
                Text(rangeTitle(months)).font(.caption2).foregroundStyle(.secondary)
            }
        } else { WidgetNote("Add an account first.") }
    }
}

/// Balances as bars from one side, with what is owed in the other colour.
private struct BalanceRows: View {
    @Environment(Store.self) private var store
    var parts: [AssetPart]
    var grouping: AssetGrouping
    var isSmall = false

    var body: some View {
        let db = store.db, base = db.settings.baseCurrency
        VStack(spacing: isSmall ? 6 : 12) {
            ForEach(parts) { part in
                HStack(spacing: 10) {
                    if !isSmall { PartIcon(id: part.id, name: part.name, account: part.accounts.first, grouping: grouping) }
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(verbatim: part.name).lineLimit(1)
                            Spacer(minLength: 4)
                            if !isSmall { MoneyText(part.amount, base).fontWeight(.medium) }
                        }
                        GeometryReader { space in Capsule().fill(part.amount < 0 ? Color.expense : Color.income).frame(width: max(4, space.size.width * part.share)) }
                            .frame(height: isSmall ? 5 : 8).accessibilityHidden(true)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .font(isSmall ? .caption2 : .footnote)
    }
}

/// The icon of an account, type, bank or currency in a chart's rows.
private struct PartIcon: View {
    @Environment(Store.self) private var store
    var id: String
    var name: String
    var account: UUID?
    var grouping: AssetGrouping

    var body: some View {
        let db = store.db
        switch grouping {
        case .account:
            let account = db.account(account)
            IconBadge(icon: account?.icon ?? "building.columns", color: account?.color ?? "gray", size: 30)
        case .bank: IconBadge(icon: Brand.find(id)?.icon ?? "building.columns", color: "gray", size: 30)
        case .heading: IconBadge(icon: db.icon(of: name), color: db.kind(name)?.color ?? "blue", size: 30)
        case .currency: IconBadge(icon: "dollarsign.circle", color: "green", size: 30)
        }
    }
}

private struct BalancesCard: View {
    @Environment(Store.self) private var store
    var grouping: AssetGrouping
    var sort: AssetSort
    var size: CardSize

    var body: some View {
        let limit = size.pick(5, tall: 9, 6, large: 9, huge: 14), parts = store.db.assetBalances(by: grouping, sort: sort)
        if parts.isEmpty { WidgetNote("Nothing to show yet.") } else {
            BalanceRows(parts: Array(parts.prefix(limit)), grouping: grouping, isSmall: size.isHalf)
            if parts.count > limit, size != .small { Text("\(parts.count - limit) more").font(.caption).foregroundStyle(.secondary) }
        }
    }
}

private struct GainsChart: View {
    var points: [WorthPoint]
    var picked: Date?
    var body: some View {
        Chart(points) { point in
            BarMark(x: .value("Month", point.date, unit: .month), y: .value("Amount", point.value.double), width: .ratio(0.65))
                .foregroundStyle(point.value < 0 ? Color.expense : Color.income).cornerRadius(3).opacity(picked == nil || picked == point.date ? 1 : 0.4)
            RuleMark(y: .value("Zero", 0)).foregroundStyle(Color.secondary.opacity(0.4)).lineStyle(StrokeStyle(lineWidth: 1))
        }
        .moneyAxis()
        .chartLegend(.hidden)
    }
}

private struct GainsCard: View {
    @Environment(Store.self) private var store
    var months: Int
    var size: CardSize

    var body: some View {
        let db = store.db, points = db.worthChanges(months: months), isSmall = size.isHalf
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                ChangeText(amount: points.last?.value ?? 0, currency: db.settings.baseCurrency).font(isSmall ? .subheadline.weight(.semibold) : .title3.weight(.semibold))
                if !isSmall { Text("so far this month").font(.caption).foregroundStyle(.secondary) }
            }
            .lineLimit(1).minimumScaleFactor(0.6)
            GainsChart(points: points)
                .chartXAxis(isSmall ? .hidden : .automatic).chartYAxis(isSmall ? .hidden : .automatic)
                .frame(height: size.pick(74, tall: 190, 140, large: 250, huge: 410))
        }
    }
}

/// What came in and what went out, as two bars under each name.
private struct FlowRows: View {
    @Environment(Store.self) private var store
    var flows: [AssetFlow]
    var grouping: AssetGrouping
    var isSmall = false

    var body: some View {
        let base = store.db.settings.baseCurrency, most = flows.map { max($0.received, $0.spent) }.max() ?? 0
        VStack(alignment: .leading, spacing: isSmall ? 8 : 14) {
            ForEach(flows) { flow in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        if !isSmall { PartIcon(id: flow.id, name: flow.name, account: flow.accounts.first, grouping: grouping) }
                        Text(verbatim: flow.name).lineLimit(1)
                    }
                    bar(flow.received, most, .income, base, "Money in")
                    bar(flow.spent, most, .expense, base, "Money out")
                }
                .accessibilityElement(children: .combine)
            }
        }
        .font(isSmall ? .caption2 : .footnote)
    }

    private func bar(_ amount: Decimal, _ most: Decimal, _ color: Color, _ base: String, _ name: LocalizedStringKey) -> some View {
        HStack(spacing: 8) {
            GeometryReader { space in if amount > 0 { Capsule().fill(color).frame(width: max(3, space.size.width * (most > 0 ? (amount / most).double : 0))) } }.frame(height: isSmall ? 5 : 8)
            if !isSmall { MoneyText(amount, base).foregroundStyle(.secondary).frame(width: 96, alignment: .trailing).lineLimit(1).minimumScaleFactor(0.7) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(name)
        .accessibilityValue(amount.money(base))
    }
}

private struct FlowKey: View {
    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 4) { Capsule().fill(Color.income).frame(width: 12, height: 4); Text("Money in") }
            HStack(spacing: 4) { Capsule().fill(Color.expense).frame(width: 12, height: 4); Text("Money out") }
        }
        .font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
    }
}

private struct FlowCard: View {
    @Environment(Store.self) private var store
    var grouping: AssetGrouping
    var months: Int
    var size: CardSize

    var body: some View {
        let flows = store.db.assetFlows(by: grouping, months: months), limit = size.pick(2, tall: 5, 3, large: 5, huge: 8)
        if flows.isEmpty { WidgetNote("Nothing came in or went out.") } else {
            VStack(alignment: .leading, spacing: 10) {
                FlowKey()
                FlowRows(flows: Array(flows.prefix(limit)), grouping: grouping, isSmall: size.isHalf)
            }
        }
    }
}

private struct LimitRing: View {
    @Environment(Store.self) private var store
    var use: CreditUse
    var size: CGFloat

    var body: some View {
        VStack(spacing: 6) {
            // Four fifths of a limit is where it starts to get tight.
            Ring(fraction: use.share, color: use.share >= 0.8 ? .expense : .income, size: size)
            Text(verbatim: store.db.account(use.id)?.name ?? "").font(.caption2).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

private struct LimitsCard: View {
    @Environment(Store.self) private var store
    var size: CardSize

    var body: some View {
        let list = store.db.creditUse()
        if list.isEmpty { WidgetNote("Set a credit limit on a card to see how much of it is used.") } else if size == .tall {
            VStack(spacing: 14) { ForEach(list.prefix(2)) { LimitRing(use: $0, size: 92) } }
        } else if size == .small {
            HStack(spacing: 8) { ForEach(list.prefix(2)) { LimitRing(use: $0, size: list.count == 1 ? 84 : 58) } }
        } else {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: min(max(list.count, 1), size.pick(4, tall: 4, 4, large: 3, huge: 3))), spacing: 14) {
                ForEach(list.prefix(size.pick(4, tall: 4, 4, large: 9, huge: 12))) { LimitRing(use: $0, size: size.pick(66, tall: 66, 66, large: 84, huge: 100)) }
            }
        }
    }
}

// MARK: Pages

/// The usual frame of a card's full page.
private extension View {
    func assetPage(_ title: LocalizedStringKey) -> some View { listLook().navigationTitle(title).navigationBarTitleDisplayMode(.inline) }
}

private struct RangePicker: View {
    var ranges = [6, 12, 36]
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
    @State var grouping: AssetGrouping
    @State var shape: PartsShape
    @State var side: AssetSide

    var body: some View {
        let db = store.db, base = db.settings.baseCurrency, balances = db.balances(asOf: Date())
        // The ring folds small parts together. The list below names every one.
        let ring = db.assetParts(by: grouping, side: side, limit: 7), all = db.assetParts(by: grouping, side: side, limit: .max), colors = PartColors(ring, in: db, by: grouping)
        List { Group {
            Section {
                Picker("Show", selection: $side) { Text("What you own").tag(AssetSide.owned); Text("What you owe").tag(AssetSide.owed) }.pickerStyle(.segmented)
                GroupingPicker(grouping: $grouping)
                Picker("Shape", selection: $shape) { ForEach(PartsShape.allCases, id: \.self) { Text($0.title).tag($0) } }
                if ring.isEmpty { WidgetNote(side == .owned ? "Nothing to show yet." : "You owe nothing.") }
                else if shape == .bars { PartsRows(parts: ring, colors: colors, currency: base, isSmall: false).padding(.vertical, 8) }
                else if shape == .blocks { PartsBlocks(parts: ring, colors: colors, currency: base).frame(height: 280).padding(.vertical, 8) }
                else {
                    ZStack {
                        PartsRing(parts: ring, colors: colors)
                        VStack(spacing: 2) {
                            Text(side == .owned ? "Assets" : "Debts").font(.caption).foregroundStyle(.secondary)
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
                            NavigationLink { AccountDetail(id: account.id) } label: { AccountRow(account: account, balance: balances[account.id] ?? 0) }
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
            } footer: { Text("Accounts excluded from net worth are not part of this.") }
        }.listRowBackground(Color.cardRow) }
        .listLook()
        .assetPage(side == .owned ? "What you own" : "What you owe")
    }
}

private struct HistoryPage: View {
    @Environment(Store.self) private var store
    @State var grouping: AssetGrouping
    @State var months: Int
    @State var shape: HistoryShape

    var body: some View {
        let db = store.db, history = db.assetHistory(by: grouping, months: months)
        List { Group {
            Section { GroupingPicker(grouping: $grouping); RangePicker(months: $months)
                Picker("Shape", selection: $shape) { ForEach(HistoryShape.allCases, id: \.self) { Text($0.title).tag($0) } }
            }
            if history.parts.isEmpty { WidgetNote("Nothing to show yet.") } else {
                HistoryDetail(history: history, colors: PartColors(history.parts, in: db, by: grouping), shape: shape, currency: db.settings.baseCurrency)
            }
        }.listRowBackground(Color.cardRow) }
        .listLook()
        .assetPage("Growth over time")
    }
}

/// Keeps the touched month to itself, so moving a finger never adds everything up again.
private struct HistoryDetail: View {
    var history: AssetHistory
    var colors: PartColors
    var shape: HistoryShape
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
            HistoryChart(history: history, colors: colors, shape: shape, picked: chosen?.date).chartXSelection(value: $picked).frame(height: 240).padding(.vertical, 8)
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
    @State var months: Int

    var body: some View {
        List { Group {
            Section { RangePicker(months: $months) }
            BalanceDetail(history: store.db.worthHistory(months: months), currency: store.db.settings.baseCurrency)
        }.listRowBackground(Color.cardRow) }
        .listLook()
        .assetPage("Assets and debts")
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
    @State var months: Int

    var body: some View {
        let db = store.db, changes = db.accountChanges(months: months), base = db.settings.baseCurrency
        List { Group {
            Section {
                RangePicker(ranges: [1, 3, 12], months: $months)
                LabeledContent("Net worth") { ChangeText(amount: changes.reduce(0) { $0 + $1.amount }, currency: base) }
            }
            Section {
                if changes.isEmpty { WidgetNote("No account has moved.") }
                ForEach(changes) { change in
                    if let account = db.account(change.id) {
                        NavigationLink { AccountDetail(id: account.id) } label: { ChangeRow(account: account, change: change, most: abs(changes[0].amount), currency: base) }
                    }
                }
            } footer: { Text("Moving money between your own accounts shows here too, once for each account.") }
        }.listRowBackground(Color.cardRow) }
        .listLook()
        .assetPage("What moved")
    }
}

private struct CardsPage: View {
    @Environment(Store.self) private var store

    var body: some View {
        let bills = CardBill.all(store.db)
        List { Group {
            if bills.isEmpty { WidgetNote("No card needs paying.") }
            ForEach(bills) { bill in
                Section {
                    NavigationLink { AccountDetail(id: bill.id) } label: { CardBillRow(bill: bill, isSmall: false) }
                    if let limit = bill.account.creditLimit, limit > 0 {
                        ProgressView(value: min((bill.owed / limit).double, 1)) {
                            Text("\((bill.owed / limit).double.formatted(.percent.precision(.fractionLength(0)))) of your limit used").font(.caption)
                        }
                    }
                }
            }
            Section {} footer: { Text("Set a statement day and a payment due day on a card to see what is due and when.") }
        }.listRowBackground(Color.cardRow) }
        .listLook()
        .assetPage("Cards to pay")
    }
}

private struct BalancesPage: View {
    @Environment(Store.self) private var store
    @State var grouping: AssetGrouping
    @State var sort: AssetSort

    var body: some View {
        let parts = store.db.assetBalances(by: grouping, sort: sort)
        List { Group {
            Section {
                GroupingPicker(grouping: $grouping)
                Picker("Sort by", selection: $sort) { ForEach(AssetSort.allCases, id: \.self) { Text($0.title).tag($0) } }
            }
            Section {
                if parts.isEmpty { WidgetNote("Nothing to show yet.") }
                ForEach(parts) { part in
                    if grouping == .account, let id = part.accounts.first { NavigationLink { AccountDetail(id: id) } label: { BalanceRows(parts: [part], grouping: grouping) } } else { BalanceRows(parts: [part], grouping: grouping) }
                }
            } footer: { Text("Blue is what you own and orange is what you owe, in your main currency.") }
        }.listRowBackground(Color.cardRow) }
        .listLook()
        .assetPage("Balances compared")
    }
}

private struct GainsPage: View {
    @Environment(Store.self) private var store
    @State var months: Int
    @State private var picked: Date?

    var body: some View {
        let points = store.db.worthChanges(months: months), base = store.db.settings.baseCurrency
        let chosen = picked.flatMap { date in points.last { $0.date <= date } }, total = points.reduce(Decimal(0)) { $0 + $1.value }
        List { Group {
            Section {
                RangePicker(months: $months)
                VStack(alignment: .leading, spacing: 2) {
                    if let chosen { Text(chosen.date.formatted(.dateTime.month(.wide).year())).font(.caption).foregroundStyle(.secondary) } else { Text(rangeTitle(months)).font(.caption).foregroundStyle(.secondary) }
                    ChangeText(amount: chosen?.value ?? total, currency: base).font(.title2.weight(.semibold))
                }
                GainsChart(points: points, picked: chosen?.date).chartXSelection(value: $picked).frame(height: 230).padding(.vertical, 8)
                LabeledContent("Average month") { ChangeText(amount: (total / Decimal(max(points.count, 1))).rounded(), currency: base) }
            }
            Section("By month") {
                ForEach(points.reversed()) { point in LabeledContent(point.date.formatted(.dateTime.month(.wide).year())) { ChangeText(amount: point.value, currency: base) } }
            }
        }.listRowBackground(Color.cardRow) }
        .listLook()
        .assetPage("Gain each month")
    }
}

private struct FlowPage: View {
    @Environment(Store.self) private var store
    @State var grouping: AssetGrouping
    @State var months: Int

    var body: some View {
        let flows = store.db.assetFlows(by: grouping, months: months)
        List { Group {
            Section { GroupingPicker(grouping: $grouping); RangePicker(ranges: [1, 3, 12], months: $months) }
            Section {
                if flows.isEmpty { WidgetNote("Nothing came in or went out.") } else { FlowKey(); FlowRows(flows: flows, grouping: grouping) }
            } footer: { Text("Counts whole months, this one included. Moving money inside the same group is left out.") }
        }.listRowBackground(Color.cardRow) }
        .listLook()
        .assetPage("Money in and out")
    }
}

private struct LimitsPage: View {
    @Environment(Store.self) private var store

    var body: some View {
        let list = store.db.creditUse()
        List { Group {
            if list.isEmpty { WidgetNote("Set a credit limit on a card to see how much of it is used.") }
            ForEach(list) { use in
                if let account = store.db.account(use.id) {
                    NavigationLink { AccountDetail(id: use.id) } label: {
                        HStack(spacing: 14) {
                            Ring(fraction: use.share, color: use.share >= 0.8 ? .expense : .income)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: account.name)
                                Text("\(use.owed.money(account.currency)) of \(use.limit.money(account.currency))").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }.listRowBackground(Color.cardRow) }
        .listLook()
        .assetPage("Credit used")
    }
}
