import Charts
import IRichCore
import SwiftUI

// The cards about income and spending. They follow the page's period and filters unless the user gives them their own period.

extension CardBoard {
    static let statistics = CardBoard("cards.stats", groups: [.spending, .assets, .everyday], standard: [
        Card("page.summary"), Card("stats.bars"), Card("stats.breakdown"),
        Card("stats.number", .small, options: ["figure": StatFigure.savings.rawValue]), Card("stats.days", .small),
        Card("stats.pace"),
    ], old: {
        // Before the main figures were a card, they stood above the others.
        var summary = Card("page.summary")
        summary.isFolded = UserDefaults.standard.bool(forKey: "statsFolded")
        if let cards = CardBoard.saved("cards.statistics") { return [summary] + cards }
        // Version 0.1.33 and later kept a plain list of the charts the user had pinned.
        return UserDefaults.standard.string(forKey: "statsCards").map { saved in
            [summary, Card("stats.bars"), Card("stats.breakdown")] + saved.split(separator: ",").map { Card("stats.\($0)") }
        }
    })
}

extension CardKind {
    static let statistics: [CardKind] = [breakdown, number] + ChartKind.allCases.map { chart($0) }

    private static let breakdown = CardKind("stats.breakdown", "Where it went", "Your spending or income by category, payee, tag or account", icon: "chart.pie", group: .spending, sizes: [.small, .tall, .medium, .large, .huge], isInteractive: true) { card in
        BreakdownCard(card: card)
    }
    .detail { CardPeriodName(card: $0) }
    .choices { $card in
        Picker("Show", selection: $card.flag("income")) { Text("Expense").tag(false); Text("Income").tag(true) }
        Picker("Group by", selection: $card.choice("by", SliceKey.category)) { ForEach(SliceKey.allCases, id: \.self) { Text(LocalizedStringKey($0.rawValue.capitalized)).tag($0) } }
        Picker("Style", selection: $card.choice("style", BreakdownStyle.ring)) { ForEach(BreakdownStyle.allCases) { Text($0.title).tag($0) } }
        PeriodChoice(card: $card)
    }
    .figure { StatFigureText(card: $0, figure: $0.flag("income") ? .income : .expense) }
    .page { BreakdownPage(card: $0) }
    .named { card, _ in card.flag("income") ? String(localized: "Where it came from") : nil }

    private static let number = CardKind("stats.number", "One figure", "A single number, such as your savings rate or days with no spending", icon: "number", group: .spending,
                                         sizes: [.small, .tall, .medium], standard: .small, options: ["figure": StatFigure.daily.rawValue]) { card in
        NumberCard(card: card)
    }
    .choices { $card in
        Picker("Figure", selection: $card.choice("figure", StatFigure.daily)) { ForEach(StatFigure.allCases, id: \.self) { Text($0.title).tag($0) } }
        PeriodChoice(card: $card)
    }
    .detail { CardPeriodName(card: $0) }
    .figure { StatFigureText(card: $0, figure: $0.choice("figure", StatFigure.daily)) }
    .named { card, _ in String(localized: card.choice("figure", StatFigure.daily).name) }

    private static func chart(_ kind: ChartKind) -> CardKind {
        var made = CardKind("stats.\(kind.rawValue)", kind.title, kind.summary, icon: kind.icon, group: .spending, sizes: kind.fillsTall ? [.small, .tall, .medium, .large, .huge] : [.small, .medium, .large, .huge], isInteractive: true) { card in
            StatChartCard(kind: kind, card: card)
        }
        .detail { CardPeriodName(card: $0, kind: kind) }
        .page { StatChartPage(kind: kind, card: $0) }
        let figure: StatFigure? = switch kind {
        case .pace, .flow, .map, .days, .steps: .expense
        case .bars, .balance: .balance
        case .sizes: .average
        default: nil
        }
        if let figure { made = made.figure { StatFigureText(card: $0, figure: figure) } }
        if kind == .budgets { return made }
        return made.choices { $card in
            if kind.showsMonths {
                Picker("Range", selection: $card.number("months", 12)) { Text("6 months").tag(6); Text("1 year").tag(12); Text("2 years").tag(24) }
            } else { PeriodChoice(card: $card) }
        }
    }
}

struct PeriodChoice: View {
    @Binding var card: Card
    var body: some View {
        Picker("Period", selection: $card.choice("period", CardPeriod.page)) { ForEach(CardPeriod.allCases) { Text($0.title).tag($0) } }
    }
}

/// Names the card's period when the page's own title doesn't.
private struct CardPeriodName: View {
    @Environment(Store.self) private var store
    @Environment(\.pageScope) private var page
    var card: Card
    var kind: ChartKind?

    var body: some View {
        let db = store.db
        if kind == .budgets { EmptyView() } else if kind?.showsMonths == true {
            switch card.number("months", 12) { case 6: Text("6 months"); case 24: Text("2 years"); default: Text("1 year") }
        } else {
            let own = page.own(card, db), choice = card.choice("period", CardPeriod.page)
            let now = kind.map { own.chart($0, db).interval($0, db) } ?? own.interval(db)
            if now != page.interval(db) {
                if choice != .page, kind.map({ $0.units.count > 1 }) ?? true { Text(choice.title) } else {
                    Text(verbatim: PeriodTitle.text(kind.map { own.chart($0, db).step($0) } ?? own.unit, now, db.settings))
                }
            }
        }
    }
}

/// A chart on a card: a glance at half width, and one that answers to touch at full width.
private struct StatChartCard: View {
    @Environment(Store.self) private var store
    @Environment(\.pageScope) private var page
    var kind: ChartKind
    var card: Card

    var body: some View {
        let scope = StatChartPage.scope(kind, card, page, store.db)
        if card.isSmall { GlanceChart(kind: kind, scope: scope, isTall: card.isTall).environment(\.chartScale, card.isTall ? 2.4 : 1) } else {
            ChartBody(kind: kind, scope: scope)
                .environment(\.shortChart, true)
                .environment(\.chartScale, card.size == .huge ? 2.2 : card.size == .large ? 1.5 : 1)
        }
    }
}

private struct StatChartPage: View {
    @Environment(Store.self) private var store
    @Environment(\.pageScope) private var page
    var kind: ChartKind
    var card: Card

    var body: some View { ChartPage(kind: kind, scope: Self.scope(kind, card, page, store.db)) }

    static func scope(_ kind: ChartKind, _ card: Card, _ page: PageScope, _ db: Database) -> ChartScope {
        var scope = page.own(card, db).chart(kind, db)
        scope.months = card.number("months", 12)
        return scope
    }
}

// MARK: Breakdown

enum BreakdownStyle: String, CaseIterable, Identifiable {
    case ring, blocks, list
    var id: String { rawValue }
    var title: LocalizedStringKey { self == .ring ? "Ring" : self == .blocks ? "Blocks" : "List only" }
}

/// Categories keep their own colour. Anything else gets one from the shared set, largest first.
@MainActor
private func sliceColors(_ slices: [Slice], _ db: Database) -> [String: Color] {
    var next = 0
    return slices.reduce(into: [:]) { colors, slice in
        if let category = db.category(slice.categoryID) { colors[slice.id] = .named(category.color) } else if slice.id == "none" || slice.id.isEmpty { colors[slice.id] = .gray } else {
            colors[slice.id] = next < Color.series.count ? Color.series[next] : .gray
            next += 1
        }
    }
}

private struct BreakdownCard: View {
    @Environment(Store.self) private var store
    @Environment(\.pageScope) private var page
    @Environment(\.cardBoard) private var board
    @Environment(\.isCardPreview) private var isPreview
    var card: Card
    /// Every row, for the full page.
    var isFull = false
    /// Where the pickers write. The board's own card when nil.
    var binding: Binding<Card>?
    @State private var showsAll = false

    var body: some View {
        let db = store.db, scope = page.own(card, db), now = scope.interval(db)
        let entries = db.entries(ledgerID: scope.ledger, accountID: scope.account, in: now)
        let income = card.flag("income"), key = card.choice("by", SliceKey.category)
        let slices = db.slices(entries, income: income, by: key), colors = sliceColors(slices, db)
        if card.isSmall { glance(slices, colors) } else {
            if !isPreview, let saved = binding ?? board?.binding(card) { controls(saved) }
            if slices.isEmpty { Text("There are no records for this period.").font(.subheadline).foregroundStyle(.secondary) } else {
                picture(slices, colors)
                rows(slices, colors, entries, scope, income, key)
            }
        }
    }

    private func controls(_ saved: Binding<Card>) -> some View {
        HStack {
            Picker("Show", selection: saved.flag("income")) { Text("Expense").tag(false); Text("Income").tag(true) }.pickerStyle(.segmented)
            Picker("Group by", selection: saved.choice("by", SliceKey.category)) { ForEach(SliceKey.allCases, id: \.self) { Text(LocalizedStringKey($0.rawValue.capitalized)).tag($0) } }
                .pickerStyle(.menu).labelsHidden().fixedSize()
        }
        .buttonStyle(.borderless)
        .padding(.top, isFull ? 0 : -8)
    }

    @ViewBuilder private func picture(_ slices: [Slice], _ colors: [String: Color]) -> some View {
        let scale: CGFloat = card.size == .huge ? 1.7 : card.size == .large ? 1.35 : 1
        switch card.choice("style", BreakdownStyle.ring) {
        case .ring: CategoryDonut(slices: slices, colors: colors, currency: store.db.settings.baseCurrency).environment(\.chartScale, scale)
        case .blocks: SliceBlocks(slices: slices, colors: colors).frame(height: 190 * scale).padding(.vertical, 6)
        case .list: EmptyView()
        }
    }

    @ViewBuilder private func rows(_ slices: [Slice], _ colors: [String: Color], _ entries: [StatEntry], _ scope: PageScope, _ income: Bool, _ key: SliceKey) -> some View {
        let limit = isPreview ? 3 : card.size == .huge ? 14 : card.size == .large ? 8 : 4
        let shown = isFull || showsAll || slices.count <= limit + 1 ? slices : Array(slices.prefix(limit))
        let old = scope.earlier.map { store.db.slices(store.db.entries(ledgerID: scope.ledger, accountID: scope.account, in: $0), income: income, by: key) } ?? []
        let before = Dictionary(old.map { ($0.id, $0.amount) }, uniquingKeysWith: { first, _ in first })
        ForEach(shown) { slice in
            let row = SliceRow(slice: slice, before: before[slice.id], tint: colors[slice.id] ?? .expense, yearAgo: scope.yearAgo)
            if isPreview { row } else { NavigationLink { SliceRecords(slice: slice, entries: entries, income: income, key: key) } label: { row } }
        }
        if !isFull, !isPreview, slices.count > limit + 1 {
            Button(showsAll ? "Show fewer" : "Show all \(slices.count)") { Layout.shared.animate { showsAll.toggle() } }.font(.subheadline)
        }
    }

    private func glance(_ slices: [Slice], _ colors: [String: Color]) -> some View {
        let total = slices.reduce(Decimal(0)) { $0 + max($1.amount, 0) }
        return VStack(alignment: .leading, spacing: 8) {
            if slices.isEmpty { GlanceNote() } else {
                HStack {
                    Spacer(minLength: 0)
                    Chart(slices.filter { $0.amount > 0 }.prefix(8)) { slice in
                        SectorMark(angle: .value("Amount", slice.amount.double), innerRadius: .ratio(0.62), angularInset: 1).cornerRadius(2).foregroundStyle(colors[slice.id] ?? .gray)
                    }
                    .chartLegend(.hidden)
                    .chartBackground { _ in MoneyText(total, store.db.settings.baseCurrency).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.5).padding(.horizontal, card.isTall ? 32 : 22) }
                    .frame(width: card.isTall ? 128 : 84, height: card.isTall ? 128 : 84)
                    .accessibilityHidden(true)
                    Spacer(minLength: 0)
                }
                ForEach(slices.prefix(card.isTall ? 6 : 2)) { slice in
                    HStack(spacing: 5) {
                        Circle().fill(colors[slice.id] ?? .gray).frame(width: 8, height: 8)
                        Text(verbatim: slice.name).lineLimit(1)
                        Spacer(minLength: 2)
                        Text(slice.share.formatted(.percent.precision(.fractionLength(0)))).foregroundStyle(.secondary)
                    }
                    .font(.caption)
                }
            }
        }
    }
}

private struct BreakdownPage: View {
    @State var card: Card

    init(card: Card) {
        var full = card
        if full.isSmall { full.size = .medium }
        _card = State(initialValue: full)
    }

    var body: some View {
        List { Group {
            Section {
                Picker("Style", selection: $card.choice("style", BreakdownStyle.ring)) { ForEach(BreakdownStyle.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
                PeriodChoice(card: $card)
            }
            Section { BreakdownCard(card: card, isFull: true, binding: $card) }
        }.listRowBackground(Color.cardRow) }
        .listLook()
        .navigationTitle("Where it went")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Tiles sized by amount, with names where they fit.
struct SliceBlocks: View {
    var slices: [Slice]
    var colors: [String: Color]
    var showsNames = true

    var body: some View {
        let parts = Array(slices.filter { $0.amount > 0 }.prefix(16))
        GeometryReader { space in
            let tiles = treemap(parts.map(\.amount.double), in: CGRect(origin: .zero, size: space.size))
            ZStack(alignment: .topLeading) {
                ForEach(Array(zip(parts, tiles)), id: \.0.id) { slice, rect in
                    let width = max(0, rect.width - 2), height = max(0, rect.height - 2)
                    RoundedRectangle(cornerRadius: 6).fill((colors[slice.id] ?? .gray).opacity(showsNames ? 0.3 : 0.8))
                        .overlay(alignment: .topLeading) {
                            if showsNames, width >= 56, height >= 34 {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(verbatim: slice.name).font(.caption.weight(.semibold)).lineLimit(1)
                                    Text(slice.share.formatted(.percent.precision(.fractionLength(0)))).font(.caption2)
                                }
                                .padding(6)
                            }
                        }
                        .frame(width: width, height: height)
                        .offset(x: rect.minX, y: rect.minY)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(slice.name)
                        .accessibilityValue(slice.share.formatted(.percent.precision(.fractionLength(0))))
                }
            }
        }
    }
}

// MARK: One figure

extension StatFigure {
    var name: LocalizedStringResource {
        switch self {
        case .expense: "Expense"
        case .income: "Income"
        case .balance: "Balance left"
        case .savings: "Savings rate"
        case .daily: "Daily average"
        case .count: "Number of records"
        case .average: "Average purchase"
        case .quiet: "Days with no spending"
        }
    }
    var title: LocalizedStringKey { LocalizedStringKey(String(localized: name)) }
}

/// A figure for the card's own period.
struct StatFigureText: View {
    @Environment(Store.self) private var store
    @Environment(\.pageScope) private var page
    var card: Card
    var figure: StatFigure

    var body: some View {
        let db = store.db, scope = page.own(card, db), now = scope.interval(db)
        let value = db.figure(figure, db.entries(ledgerID: scope.ledger, accountID: scope.account, in: now), in: now, since: db.firstDay(ledgerID: scope.ledger, accountID: scope.account))
        FigureValue(figure: figure, value: value, currency: db.settings.baseCurrency)
    }
}

struct FigureValue: View {
    var figure: StatFigure
    var value: Decimal?
    var currency: String
    var body: some View {
        if let value {
            if figure.isMoney { MoneyText(value.rounded(), currency) } else if figure == .savings { Text(value.double.formatted(.percent.precision(.fractionLength(0)))) } else { Text(value.double.formatted(.number.precision(.fractionLength(0)))) }
        } else { Text(verbatim: "–") }
    }
}

private struct NumberCard: View {
    @Environment(Store.self) private var store
    @Environment(\.pageScope) private var page
    var card: Card

    var body: some View {
        let db = store.db, figure = card.choice("figure", StatFigure.daily), scope = page.own(card, db), now = scope.interval(db), base = db.settings.baseCurrency
        let since = db.firstDay(ledgerID: scope.ledger, accountID: scope.account)
        let entries = db.entries(ledgerID: scope.ledger, accountID: scope.account, in: now), value = db.figure(figure, entries, in: now, since: since)
        let old = scope.earlier.flatMap { past in db.figure(figure, db.entries(ledgerID: scope.ledger, accountID: scope.account, in: past), in: past, since: since) }
        let points = db.trend(entries, in: now, by: now.bucket).filter { $0.date <= Date() }
        let bars = points.map { figure == .income ? $0.income.double : figure == .balance || figure == .savings ? ($0.income - $0.expense).double : $0.expense.double }
        let layout = card.isSmall ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 20))
        layout {
            VStack(alignment: .leading, spacing: 4) {
                FigureValue(figure: figure, value: value, currency: base).font(.system(.title2, design: .rounded).weight(.bold)).lineLimit(1).minimumScaleFactor(0.5)
                if let old {
                    HStack(spacing: 4) { scope.yearAgo ? Text("A year before") : Text("Before"); FigureValue(figure: figure, value: old, currency: base) }
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
                }
            }
            .frame(maxWidth: card.isSmall ? nil : .infinity, alignment: .leading)
            GlanceBars(values: bars, color: figure == .income ? .income : figure == .balance || figure == .savings ? .income : .expense).frame(height: card.isTall ? 180 : 46)
        }
        .padding(.vertical, card.isSmall ? 0 : 4)
    }
}

// MARK: Glances

struct GlanceNote: View {
    var body: some View { Text("No records yet").font(.caption).foregroundStyle(.secondary) }
}

/// Bars without axes. Values below zero hang down in the expense colour.
struct GlanceBars: View {
    var values: [Double]
    var color: Color
    /// A second set, drawn in grey behind.
    var behind: [Double] = []
    @State private var isGrown = Layout.shared.motion == nil

    var body: some View {
        let all = values + behind, high = max(all.max() ?? 0, 0), low = min(all.min() ?? 0, 0), span = max(high - low, 0.0001)
        GeometryReader { space in
            let count = max(values.count, behind.count, 1), slot = space.size.width / CGFloat(count), width = min(max(slot * 0.68, 1), 16)
            let zero = space.size.height * CGFloat(high / span), scale = space.size.height / CGFloat(span)
            ZStack(alignment: .topLeading) {
                ForEach(0..<count, id: \.self) { i in
                    if i < behind.count { bar(behind[i], .gray.opacity(0.35), i, slot, min(slot * 0.92, 22), zero, scale) }
                    if i < values.count { bar(values[i], values[i] < 0 ? .expense : color, i, slot, width, zero, scale) }
                }
            }
        }
        // Bars grow once when the card comes into view.
        .scaleEffect(y: isGrown ? 1 : 0.05, anchor: .bottom)
        .onAppear { withAnimation(.spring(duration: 0.6, bounce: 0.25)) { isGrown = true } }
        .accessibilityHidden(true)
    }

    private func bar(_ value: Double, _ color: Color, _ i: Int, _ slot: CGFloat, _ width: CGFloat, _ zero: CGFloat, _ scale: CGFloat) -> some View {
        let height = max(CGFloat(abs(value)) * scale, value == 0 ? 1 : 2)
        return RoundedRectangle(cornerRadius: min(width / 3, 3)).fill(value == 0 ? Color.gray.opacity(0.3) : color)
            .frame(width: width, height: height)
            .offset(x: (CGFloat(i) + 0.5) * slot - width / 2, y: value >= 0 ? zero - height : zero)
    }
}

/// A line without axes, drawn between two shared limits so several fit over each other.
struct GlanceLine: Shape {
    var values: [Double]
    var low: Double
    var high: Double
    /// How many points the full width holds.
    var count: Int

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for (i, value) in values.enumerated() {
            let up = CGFloat((value - low) / max(high - low, 0.0001))
            let x = rect.width * CGFloat(i) / CGFloat(max(count - 1, 1)), y = rect.height * (1 - up)
            if i == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
        }
        return path
    }
}

/// A chart in half the width of the page: one figure and a simple picture, without touches.
private struct GlanceChart: View {
    @Environment(Store.self) private var store
    var kind: ChartKind
    var scope: ChartScope
    var isTall = false

    private var base: String { store.db.settings.baseCurrency }

    var body: some View {
        let db = store.db, now = scope.interval(kind, db)
        let entries = kind.units.isEmpty ? [] : db.entries(ledgerID: scope.ledger, accountID: scope.account, in: now)
        VStack(alignment: .leading, spacing: 8) {
            if entries.isEmpty, !kind.units.isEmpty { GlanceNote() } else { content(db, now, entries) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func content(_ db: Database, _ now: DateInterval, _ entries: [StatEntry]) -> some View {
        switch kind {
        case .bars:
            let points = db.trend(entries, in: now, by: now.bucket).filter { $0.date <= Date() }, sums = db.totals(entries)
            two("Income", sums.income, .income, "Expense", sums.expense, .expense)
            GlanceBars(values: points.map(\.expense.double), color: .expense).chartHeight(isTall ? 84 : 44)
        case .pace:
            let pace = db.spendingPace(ledgerID: scope.ledger, accountID: scope.account, unit: scope.step(kind), containing: now.start)
            let spent = pace.days.compactMap(\.spent).map(\.double), before = pace.days.compactMap(\.before).map(\.double), high = max(spent.max() ?? 0, before.max() ?? 0)
            head("Spent", pace.spent)
            Change(now: pace.spent, before: pace.days.last { $0.spent != nil }?.before ?? 0, isShort: true)
            ZStack {
                GlanceLine(values: before, low: 0, high: high, count: pace.days.count).stroke(Color.gray.opacity(0.6), lineWidth: 1.5)
                GlanceLine(values: spent, low: 0, high: high, count: pace.days.count).stroke(Color.expense, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
            }
            .chartHeight(isTall ? 65 : 48).padding(.vertical, 2)
        case .balance:
            let values = db.runningBalance(entries, in: now, by: now.duration > 100 * 86400 ? now.bucket : .day).map(\.value.double)
            head("Balance left", db.totals(entries).balance)
            GlanceLine(values: values, low: min(values.min() ?? 0, 0), high: max(values.max() ?? 0, 0), count: values.count)
                .stroke(Color.income, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round)).chartHeight(isTall ? 73 : 56).padding(.vertical, 2)
        case .steps:
            let steps = db.balanceSteps(entries, limit: 4)
            head("Balance left", steps.last?.amount ?? 0)
            StepBars(steps: steps).chartHeight(isTall ? 73 : 66)
        case .flow:
            let sums = db.totals(entries)
            two("Money in", sums.income, .income, "Money out", sums.expense, .expense)
            FlowPicture(flow: db.moneyFlow(entries, limit: 6), currency: base, showsNames: false, picked: .constant(nil)).chartHeight(isTall ? 78 : 72)
        case .shape:
            RadarPlot(parts: db.spendingShape(entries, before: []), showsNames: false).chartHeight(104)
        case .map:
            let slices = db.slices(entries, income: false, by: .category)
            SliceBlocks(slices: slices, colors: sliceColors(slices, db), showsNames: false).chartHeight(84)
            if let top = slices.first { note(top.name, top.share.formatted(.percent.precision(.fractionLength(0)))) }
        case .days:
            let points = db.trend(entries, in: now, by: .day)
            Text(verbatim: PeriodTitle.text(.month, now, db.settings)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            MonthDots(points: points).chartHeight(90)
        case .heat:
            WeekDots(points: db.trend(entries, in: now, by: .day)).chartHeight(88)
            HStack(spacing: 4) { MoneyText(db.totals(entries).expense, base).fontWeight(.semibold); Text(now.start.formatted(.dateTime.year())).foregroundStyle(.secondary) }.font(.caption).lineLimit(1)
        case .years:
            let months = db.yearOnYear(ledgerID: scope.ledger, accountID: scope.account, containing: now.start), past = months.filter { $0.now != nil }
            head("Spent", past.reduce(0) { $0 + ($1.now ?? 0) })
            Change(now: past.reduce(0) { $0 + ($1.now ?? 0) }, before: past.reduce(0) { $0 + $1.before }, yearAgo: true, isShort: true)
            GlanceBars(values: months.map { $0.now?.double ?? 0 }, color: .expense, behind: months.map(\.before.double)).chartHeight(isTall ? 75 : 48)
        case .rhythm:
            let used = DateInterval(start: min(max(now.start, db.firstDay(ledgerID: scope.ledger, accountID: scope.account)), now.end), end: now.end)
            let days = db.spendingRhythm(entries, in: used).weekdays, names = db.periods.calendar.veryShortStandaloneWeekdaySymbols
            if let top = days.max(by: { $0.average < $1.average }) { note(db.periods.calendar.standaloneWeekdaySymbols[top.weekday - 1], nil) }
            GlanceBars(values: days.map(\.average.double), color: .expense).chartHeight(isTall ? 76 : 62)
            HStack(spacing: 0) { ForEach(days) { Text(verbatim: names[$0.weekday - 1]).frame(maxWidth: .infinity) } }.font(.caption2).foregroundStyle(.secondary)
        case .trend:
            let trend = db.categoryTrend(ledgerID: scope.ledger, accountID: scope.account, months: 6, top: 4)
            if trend.series.isEmpty { GlanceNote() } else {
                StackedBars(parts: trend.series.map { line in StackedBars.Part(color: .named(db.category(line.categoryID)?.color ?? "gray"), values: line.values.map { max($0.double, 0) }) }, count: trend.months.count).chartHeight(84)
                if let top = trend.series.first { note(top.name, nil) }
            }
        case .changes:
            let changes = db.categoryChanges(ledgerID: scope.ledger, accountID: scope.account, unit: scope.step(kind), containing: now.start)
            if changes.isEmpty { GlanceNote() }
            ForEach(changes.prefix(isTall ? 6 : 3)) { change in
                HStack(spacing: 7) {
                    IconBadge(icon: db.category(change.slice.categoryID)?.icon ?? "questionmark", color: db.category(change.slice.categoryID)?.color ?? "gray", size: 24)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(verbatim: change.slice.name).lineLimit(1)
                        MoneyText(change.difference, base, sign: true).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
                    }
                }
                .font(.caption)
            }
        case .kept:
            let range = db.recentMonths(scope.months), points = db.trend(db.entries(ledgerID: scope.ledger, accountID: scope.account, in: range), in: range, by: .month), sums = points.reduce(into: Totals()) { $0.income += $1.income; $0.expense += $1.expense }
            Text(sums.income > 0 ? (sums.balance / sums.income).double.formatted(.percent.precision(.fractionLength(0))) : "–").font(.system(.title2, design: .rounded).weight(.bold))
            GlanceBars(values: points.map { $0.income > 0 ? max(-1, (($0.income - $0.expense) / $0.income).double) : 0 }, color: .income).chartHeight(isTall ? 82 : 62)
        case .sizes:
            if let sizes = db.purchaseSizes(entries) {
                head("Average purchase", sizes.average.rounded())
                GlanceBars(values: sizes.bins.map { Double($0.count) }, color: .expense).chartHeight(isTall ? 76 : 56)
            } else { GlanceNote() }
        case .largest:
            let top = db.largest(entries, limit: isTall ? 6 : 3)
            if top.isEmpty { GlanceNote() }
            ForEach(top, id: \.transactionID) { entry in
                HStack(spacing: 7) {
                    IconBadge(icon: db.category(entry.categoryID)?.icon ?? "questionmark", color: db.category(entry.categoryID)?.color ?? "gray", size: 24)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(verbatim: entry.payee.isEmpty ? db.category(entry.categoryID)?.name ?? "–" : entry.payee).lineLimit(1)
                        MoneyText(entry.amount, base).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
                    }
                }
                .font(.caption)
            }
        case .budgets:
            let budgets = BudgetsSection.list(db, scope.ledger)
            if let first = budgets.first {
                let status = db.budgetStatus(first)
                HStack { Spacer(minLength: 0); Ring(fraction: status.fraction, color: status.remaining < 0 ? .red : Layout.shared.accentColor, size: 70); Spacer(minLength: 0) }
                HStack(spacing: 4) { MoneyText(abs(status.remaining), base).fontWeight(.semibold); status.remaining < 0 ? Text("over budget") : Text("left") }.font(.caption).lineLimit(1).minimumScaleFactor(0.7)
            } else { Text("No budgets yet").font(.caption).foregroundStyle(.secondary) }
        }
    }

    private func head(_ title: LocalizedStringKey, _ amount: Decimal) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            MoneyText(amount, base).font(.system(.title3, design: .rounded).weight(.bold)).lineLimit(1).minimumScaleFactor(0.5)
        }
    }

    private func two(_ a: LocalizedStringKey, _ first: Decimal, _ one: Color, _ b: LocalizedStringKey, _ second: Decimal, _ other: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach([0, 1], id: \.self) { i in
                HStack(spacing: 5) {
                    Capsule().fill(i == 0 ? one : other).frame(width: 10, height: 4).accessibilityHidden(true)
                    Text(i == 0 ? a : b).foregroundStyle(.secondary)
                    Spacer(minLength: 2)
                    MoneyText(i == 0 ? first : second, base).fontWeight(.semibold)
                }
                .font(.caption).lineLimit(1).minimumScaleFactor(0.6)
            }
        }
    }

    private func note(_ name: String, _ value: String?) -> some View {
        HStack(spacing: 4) {
            Text(verbatim: name).fontWeight(.semibold).lineLimit(1)
            if let value { Text(verbatim: value).foregroundStyle(.secondary) }
        }
        .font(.caption)
    }
}

private struct StackedBars: View {
    struct Part { var color: Color; var values: [Double] }
    var parts: [Part]
    var count: Int
    var body: some View {
        let most = max((0..<count).map { i in parts.reduce(0) { $0 + $1.values[i] } }.max() ?? 1, 0.0001)
        GeometryReader { space in
            HStack(alignment: .bottom, spacing: 5) {
                ForEach(0..<count, id: \.self) { i in
                    VStack(spacing: 1) {
                        ForEach(parts.indices.reversed(), id: \.self) { p in
                            Rectangle().fill(parts[p].color).frame(height: max(0, (space.size.height - CGFloat(parts.count)) * CGFloat(parts[p].values[i] / most)))
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 3))
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .accessibilityHidden(true)
    }
}

/// The month as a grid of small squares.
struct MonthDots: View {
    @Environment(Store.self) private var store
    var points: [TrendPoint]
    var body: some View {
        let c = store.db.periods.calendar, steps = heatSteps(points.map(\.expense).filter { $0 > 0 })
        let lead = points.first.map { (c.component(.weekday, from: $0.date) - c.firstWeekday + 7) % 7 } ?? 0
        Canvas { context, size in
            let rows = CGFloat((points.count + lead + 6) / 7), step = min(size.width / 7, size.height / max(rows, 1))
            for (i, point) in points.enumerated() {
                let place = i + lead, rect = CGRect(x: CGFloat(place % 7) * step, y: CGFloat(place / 7) * step, width: step - 2.5, height: step - 2.5)
                context.fill(Path(roundedRect: rect, cornerRadius: 3), with: .color(.heat(point.expense <= 0 ? 0 : 1 + steps.filter { $0 <= point.expense }.count)))
            }
        }
        .accessibilityHidden(true)
    }
}

/// The latest weeks of the year as columns of small squares.
private struct WeekDots: View {
    @Environment(Store.self) private var store
    var points: [TrendPoint]
    var body: some View {
        let c = store.db.periods.calendar, steps = heatSteps(points.map(\.expense).filter { $0 > 0 })
        let lead = points.first.map { (c.component(.weekday, from: $0.date) - c.firstWeekday + 7) % 7 } ?? 0
        Canvas { context, size in
            let step = size.height / 7, columns = max(Int(size.width / step), 1)
            let last = ((points.lastIndex { $0.date <= Date() } ?? 0) + lead) / 7, first = max(0, last - columns + 1)
            for (i, point) in points.enumerated() where point.date <= Date() {
                let place = i + lead, column = place / 7 - first
                guard column >= 0 else { continue }
                let rect = CGRect(x: CGFloat(column) * step, y: CGFloat(place % 7) * step, width: step - 2, height: step - 2)
                context.fill(Path(roundedRect: rect, cornerRadius: 3), with: .color(.heat(point.expense <= 0 ? 0 : 1 + steps.filter { $0 <= point.expense }.count)))
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: Income and expense

struct BarsSection: View {
    @Environment(\.shortChart) private var short
    var points: [TrendPoint]
    var unit: PeriodUnit
    var currency: String

    var body: some View {
        if points.allSatisfy({ $0.income == 0 && $0.expense == 0 }) { NoChart() } else {
            ChartBlock {
                VStack(alignment: .leading, spacing: 10) {
                    ColorKey()
                    TrendChart(points: points, unit: unit, currency: currency)
                }
                .chartPadding()
            }
            if !short {
                Section {
                    ForEach(points.reversed().filter { $0.income != 0 || $0.expense != 0 }) { point in
                        LabeledContent {
                            VStack(alignment: .trailing, spacing: 2) {
                                if point.income != 0 { MoneyText(point.income, currency, sign: true).foregroundStyle(Color.income) }
                                if point.expense != 0 { MoneyText(point.expense, currency) }
                            }
                        } label: {
                            Text(unit == .year ? point.date.formatted(.dateTime.year()) : unit == .month ? point.date.formatted(.dateTime.month(.wide).year()) : point.date.formatted(.dateTime.day().month()))
                        }
                    }
                }
            }
        }
    }
}

// MARK: Running balance

struct BalanceSection: View {
    @Environment(\.shortChart) private var short
    var points: [WorthPoint]
    var totals: Totals
    var currency: String
    @State private var picked: Date?

    var body: some View {
        if totals.income == 0, totals.expense == 0 { NoChart() } else {
            let chosen = picked.flatMap { p in points.last { $0.date <= p } ?? points.first } ?? points.last
            ChartBlock(note: short ? nil : "The line rises when money comes in and falls when you spend. It starts at zero.") {
                VStack(alignment: .leading, spacing: 10) {
                    if let chosen {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Up to \(chosen.date.formatted(.dateTime.day().month(.wide)))").font(.subheadline).foregroundStyle(.secondary)
                            MoneyText(chosen.value, currency).font(.system(.title2, design: .rounded).weight(.semibold))
                        }
                    }
                    Chart {
                        ForEach(points) { point in
                            AreaMark(x: .value("Date", point.date), y: .value("Amount", point.value.double)).foregroundStyle(Color.income.opacity(0.12))
                            LineMark(x: .value("Date", point.date), y: .value("Amount", point.value.double))
                                .foregroundStyle(Color.income).lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                        }
                        RuleMark(y: .value("Amount", 0)).foregroundStyle(Color.secondary.opacity(0.5)).lineStyle(StrokeStyle(lineWidth: 1))
                        if let chosen {
                            if picked != nil { RuleMark(x: .value("Date", chosen.date)).foregroundStyle(Color.secondary.opacity(0.4)).lineStyle(StrokeStyle(lineWidth: 1)) }
                            PointMark(x: .value("Date", chosen.date), y: .value("Amount", chosen.value.double)).foregroundStyle(Color.income).symbolSize(70)
                        }
                    }
                    .chartXSelection(value: $picked)
                    // Keeps the last date's label whole.
                    .chartXScale(range: .plotDimension(endPadding: 26))
                    .moneyAxis()
                    .chartHeight(short ? 170 : 240)
                    .sensoryFeedback(.selection, trigger: picked == nil ? nil : chosen?.date)
                }
                .chartPadding()
            }
        }
    }
}

// MARK: From income to balance

private extension [BalanceStep] {
    /// The lowest point of all the bars, and how far they stretch from there.
    var reach: (low: Double, span: Double) {
        let ends: [Double] = [0] + map { $0.from.double } + map { $0.to.double }
        let low = ends.min() ?? 0
        return (low, Swift.max((ends.max() ?? 0) - low, 0.0001))
    }
}

/// Each step's part of the way, without names.
struct StepBars: View {
    var steps: [BalanceStep]
    var body: some View {
        let (low, span) = steps.reach
        GeometryReader { space in
            VStack(spacing: 2) { ForEach(steps) { StepBar(step: $0, low: low, span: span, width: space.size.width) } }
        }
        .accessibilityHidden(true)
    }
}

private struct StepBar: View {
    @Environment(Store.self) private var store
    var step: BalanceStep
    var low: Double
    var span: Double
    var width: CGFloat
    private var color: Color {
        switch step.kind {
        case .income: .income
        case .left: step.amount < 0 ? .red : .income
        case .rest: .gray
        case .category: .named(store.db.category(step.categoryID)?.color ?? "gray")
        }
    }

    var body: some View {
        let start = CGFloat((min(step.from, step.to).double - low) / span), length = CGFloat(abs(step.to - step.from).double / span)
        RoundedRectangle(cornerRadius: 3).fill(color)
            .frame(width: max(2, width * length)).frame(maxHeight: .infinity)
            .offset(x: width * start)
            .frame(width: width, alignment: .leading)
    }
}

struct StepsSection: View {
    @Environment(\.shortChart) private var short
    var steps: [BalanceStep]
    var currency: String

    var body: some View {
        if steps.isEmpty { NoChart() } else {
            let (low, span) = steps.reach
            ChartBlock(note: short ? nil : "Each bar starts where the one above it ends.") {
                VStack(spacing: 7) {
                    ForEach(steps) { step in
                        HStack(spacing: 8) {
                            Text(verbatim: step.name).lineLimit(1).frame(width: 92, alignment: .leading)
                            GeometryReader { StepBar(step: step, low: low, span: span, width: $0.size.width) }.frame(height: 18)
                            MoneyText(step.kind == .income || step.kind == .left ? step.amount : -step.amount, currency)
                                .fontWeight(step.kind == .income || step.kind == .left ? .semibold : .regular)
                                .lineLimit(1).minimumScaleFactor(0.6).frame(width: 84, alignment: .trailing)
                        }
                        .font(.caption)
                        .frame(minHeight: 24)
                        .accessibilityElement(children: .combine)
                    }
                }
                .chartPadding()
            }
        }
    }
}

// MARK: Spending shape

/// Categories around a circle. The further out, the more was spent.
struct RadarPlot: View {
    @Environment(Store.self) private var store
    var parts: [ShapePart]
    var showsNames = true

    /// Square roots keep small categories in sight next to a large one.
    private func share(_ amount: Decimal, _ most: Double) -> Double { (amount.double / most).squareRoot() }

    private func place(_ i: Int, _ share: Double, _ centre: CGPoint, _ radius: CGFloat) -> CGPoint {
        let angle: Double = Double(i) / Double(max(parts.count, 1)) * 2 * Double.pi - Double.pi / 2
        let far = radius * CGFloat(share)
        return CGPoint(x: centre.x + far * CGFloat(cos(angle)), y: centre.y + far * CGFloat(sin(angle)))
    }

    private func outline(_ shares: [Double], _ centre: CGPoint, _ radius: CGFloat) -> Path {
        var path = Path()
        path.addLines(shares.indices.map { place($0, shares[$0], centre, radius) })
        path.closeSubpath()
        return path
    }

    var body: some View {
        let most = max(parts.map { max($0.now, $0.before).double }.max() ?? 1, 0.0001)
        let now = parts.map { share($0.now, most) }, before = parts.map { share($0.before, most) }
        GeometryReader { space in
            let centre = CGPoint(x: space.size.width / 2, y: space.size.height / 2)
            let radius = max(10, min(space.size.width / 2 - (showsNames ? 62 : 0), space.size.height / 2 - (showsNames ? 24 : 2)))
            ZStack {
                ForEach(1..<5, id: \.self) { ring in
                    outline(parts.map { _ in Double(ring) / 4 }, centre, radius).stroke(Color.secondary.opacity(0.2), lineWidth: 1)
                }
                if before.contains(where: { $0 > 0 }) {
                    outline(before, centre, radius).stroke(Color.gray, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                }
                outline(now, centre, radius).fill(Color.expense.opacity(0.22))
                outline(now, centre, radius).stroke(Color.expense, style: StrokeStyle(lineWidth: 2, lineJoin: .round))
                if showsNames { ForEach(parts.indices, id: \.self) { name($0, centre, radius) } }
            }
        }
        .accessibilityHidden(true)
    }

    private func name(_ i: Int, _ centre: CGPoint, _ radius: CGFloat) -> some View {
        let point = place(i, 1, centre, radius), dx = point.x - centre.x, isMiddle = abs(dx) < 4
        return Text(verbatim: parts[i].name).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            .frame(width: 60, alignment: isMiddle ? .center : dx > 0 ? .leading : .trailing)
            .position(x: point.x + (isMiddle ? 0 : dx > 0 ? 34 : -34), y: point.y + (isMiddle ? (point.y < centre.y ? -11 : 11) : 0))
    }
}

struct ShapeSection: View {
    @Environment(\.shortChart) private var short
    @Environment(Store.self) private var store
    var parts: [ShapePart]
    var currency: String

    var body: some View {
        if parts.isEmpty { NoChart() } else if parts.count < 3 {
            ChartBlock { Text("This chart needs at least three categories.").font(.subheadline).foregroundStyle(.secondary) }
        } else {
            ChartBlock(note: short ? nil : "While a period is running, the grey line counts only the same number of days. Large amounts are drawn closer together, so small categories stay in sight.") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top) {
                        KeyFigure(name: "This period", color: .expense, amount: parts.reduce(0) { $0 + $1.now }, currency: currency)
                        KeyFigure(name: "The one before", color: .gray, amount: parts.reduce(0) { $0 + $1.before }, currency: currency)
                    }
                    RadarPlot(parts: parts).chartHeight(short ? 220 : 300)
                }
                .chartPadding()
            }
            if !short {
                Section {
                    ForEach(parts.sorted { $0.now > $1.now }) { part in
                        LabeledContent {
                            VStack(alignment: .trailing, spacing: 2) {
                                MoneyText(part.now, currency)
                                MoneyText(part.before, currency).font(.caption)
                            }
                        } label: { Text(verbatim: part.name) }
                    }
                }
            }
        }
    }
}

// MARK: Spending calendar

struct DaysSection: View {
    @Environment(\.shortChart) private var short
    @Environment(Store.self) private var store
    @AppStorage("hideAmounts") private var hidden = false
    var points: [TrendPoint]
    var spending: [StatEntry]
    var currency: String
    @State private var picked: Date?

    var body: some View {
        let c = store.db.periods.calendar, steps = heatSteps(points.map(\.expense).filter { $0 > 0 })
        let lead = points.first.map { (c.component(.weekday, from: $0.date) - c.firstWeekday + 7) % 7 } ?? 0
        ChartBlock {
            VStack(spacing: 4) {
                HStack(spacing: 4) {
                    ForEach(0..<7, id: \.self) { Text(verbatim: c.veryShortStandaloneWeekdaySymbols[($0 + c.firstWeekday - 1) % 7]).font(.caption2).foregroundStyle(.secondary).frame(maxWidth: .infinity) }
                }
                ForEach(0..<((points.count + lead + 6) / 7), id: \.self) { week in
                    HStack(spacing: 4) {
                        ForEach(0..<7, id: \.self) { weekday in
                            let i = week * 7 + weekday - lead
                            if points.indices.contains(i) { day(points[i], steps, c) } else { Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
                        }
                    }
                }
            }
            .chartPadding()
            if let picked {
                let ids = Set(spending.filter { c.isDate($0.date, inSameDayAs: picked) }.map(\.transactionID)), title = picked.formatted(.dateTime.weekday(.wide).day().month())
                NavigationLink { RecordsPage(title: title, ids: ids) } label: {
                    LabeledContent { MoneyText(points.first { $0.date == picked }?.expense ?? 0, currency) } label: {
                        Text(title)
                        Text(recordCount(ids.count)).font(.caption)
                    }
                }
                .disabled(ids.isEmpty)
            }
        }
        .sensoryFeedback(.selection, trigger: picked)
        if !short {
            Section { LabeledContent("Total") { MoneyText(points.reduce(0) { $0 + $1.expense }, currency) } }
        }
    }

    private func day(_ point: TrendPoint, _ steps: [Decimal], _ c: Calendar) -> some View {
        let level = point.expense <= 0 ? 0 : 1 + steps.filter { $0 <= point.expense }.count
        return Button { withAnimation(.snappy) { picked = picked == point.date ? nil : point.date } } label: {
            VStack(spacing: 0) {
                Text(verbatim: "\(c.component(.day, from: point.date))").font(.caption.weight(c.isDateInToday(point.date) ? .bold : .regular))
                Text(verbatim: point.expense == 0 ? " " : hidden ? "•••" : point.expense.double.formatted(.number.notation(.compactName).precision(.fractionLength(0)))).font(.system(size: 9)).monospacedDigit()
            }
            .lineLimit(1).minimumScaleFactor(0.7)
            .foregroundStyle(level >= 4 ? Color.black : Color.primary)
            .chartHeight(short ? 34 : 44)
            .frame(maxWidth: .infinity)
            .background(point.date > Date() ? Color.clear : .heat(level), in: RoundedRectangle(cornerRadius: 7))
            .overlay { if picked == point.date { RoundedRectangle(cornerRadius: 7).strokeBorder(Color.primary, lineWidth: 2) } }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(point.date.formatted(date: .abbreviated, time: .omitted))
        .accessibilityValue(MoneyValue.text(point.expense, currency))
    }
}

// MARK: This year and last

struct YearsSection: View {
    @Environment(\.shortChart) private var short
    var months: [YearMonth]
    var currency: String
    @State private var picked: Date?

    var body: some View {
        if months.allSatisfy({ ($0.now ?? 0) == 0 && $0.before == 0 }) { NoChart() } else {
            let chosen = picked.flatMap { p in months.last { $0.date <= p } }, past = months.filter { $0.now != nil }
            // A dash rather than zero when there are no records from that year.
            let earlier: Decimal? = months.allSatisfy { $0.before == 0 } ? nil : chosen?.before ?? past.reduce(Decimal(0)) { $0 + $1.before }
            let spent: Decimal? = chosen != nil ? chosen?.now : past.reduce(Decimal(0)) { $0 + ($1.now ?? 0) }
            ChartBlock {
                VStack(alignment: .leading, spacing: 10) {
                    if let chosen { Text(chosen.date.formatted(.dateTime.month(.wide))).font(.subheadline).foregroundStyle(.secondary) } else { Text("The same months of both years").font(.subheadline).foregroundStyle(.secondary) }
                    HStack(alignment: .top) {
                        KeyFigure(name: "This year", color: .expense, amount: spent, currency: currency)
                        KeyFigure(name: "A year before", color: .gray, amount: earlier, currency: currency)
                    }
                    chart(chosen)
                }
                .chartPadding()
            }
            .sensoryFeedback(.selection, trigger: chosen?.date)
            if !short {
                Section {
                    ForEach(past.reversed()) { month in
                        LabeledContent {
                            VStack(alignment: .trailing, spacing: 2) {
                                MoneyText(month.now ?? 0, currency)
                                MoneyText(month.before, currency).font(.caption)
                            }
                        } label: { Text(month.date.formatted(.dateTime.month(.wide))) }
                    }
                }
            }
        }
    }

    private func chart(_ chosen: YearMonth?) -> some View {
        Chart(months) { month in
            BarMark(x: .value("Month", month.date, unit: .month), y: .value("Amount", month.before.double))
                .foregroundStyle(Color.gray.opacity(0.55)).position(by: .value("Year", "before")).cornerRadius(2)
                .opacity(chosen == nil || chosen == month ? 1 : 0.4)
                .accessibilityLabel("A year before, \(month.date.formatted(.dateTime.month(.wide)))")
            BarMark(x: .value("Month", month.date, unit: .month), y: .value("Amount", (month.now ?? 0).double))
                .foregroundStyle(Color.expense).position(by: .value("Year", "now")).cornerRadius(2)
                .opacity(chosen == nil || chosen == month ? 1 : 0.4)
                .accessibilityLabel(month.date.formatted(.dateTime.month(.wide).year()))
        }
        .chartXSelection(value: $picked)
        .chartXAxis {
            AxisMarks(values: .stride(by: .month, count: 2)) { _ in
                AxisGridLine()
                AxisValueLabel(format: .dateTime.month(.abbreviated))
            }
        }
        .moneyAxis()
        .chartHeight(short ? 180 : 240)
    }
}

// MARK: Largest expenses

struct LargestSection: View {
    @Environment(\.shortChart) private var short
    @Environment(\.chartScale) private var scale
    @Environment(Store.self) private var store
    var entries: [StatEntry]
    @State private var opened: Transaction?

    var body: some View {
        if entries.isEmpty { NoChart() } else {
            ChartBlock {
                ForEach(entries.prefix(!short ? 50 : scale > 1 ? 8 : 4), id: \.transactionID) { entry in
                    if let t = store.db.transaction(entry.transactionID) {
                        Button { opened = t } label: { TransactionRow(t: t, showsDate: true).contentShape(Rectangle()) }.buttonStyle(.plain)
                    }
                }
            }
            .sheet(item: $opened) { TransactionDetail(id: $0.id) }
        }
    }
}

// MARK: Budgets

struct BudgetsSection: View {
    @Environment(\.shortChart) private var short
    @Environment(\.chartScale) private var scale
    @Environment(Store.self) private var store
    var ledger: UUID?

    /// The whole ledger's budgets first, then those closest to their limit.
    @MainActor static func list(_ db: Database, _ ledger: UUID?) -> [Budget] {
        db.budgets.filter { $0.ledgerID == ledger ?? db.settings.defaultLedgerID }.map { ($0, db.budgetStatus($0).fraction) }
            .sorted { ($0.0.categoryID == nil ? 1 : 0, $0.1) > ($1.0.categoryID == nil ? 1 : 0, $1.1) }.map(\.0)
    }

    var body: some View {
        let budgets = Self.list(store.db, ledger)
        if budgets.isEmpty {
            ChartBlock { Text("No budgets yet").foregroundStyle(.secondary) }
        } else {
            ChartBlock {
                ForEach(budgets.prefix(!short ? budgets.count : scale > 1 ? 6 : 3)) { budget in
                    NavigationLink { BudgetDetail(id: budget.id) } label: { BudgetRow(budget: budget) }
                }
            }
        }
    }
}
