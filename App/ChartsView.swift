import Charts
import IRichCore
import SwiftUI

/// The period and filters of the page a card is on. Cards on other pages get this month, unfiltered.
struct PageScope: Equatable {
    var ledger: UUID?
    var account: UUID?
    var unit = PeriodUnit.month
    var offset = 0
    /// Two dates of the user's own, or everything at once.
    var dates: DateInterval?
    /// What to compare with. nil when nothing came before.
    var earlier: DateInterval?
    var yearAgo = false
    /// Changes at midnight, so the figures move on without a restart.
    var today = Calendar.current.startOfDay(for: Date())

    init() {}

    @MainActor func interval(_ db: Database) -> DateInterval {
        if let dates { return dates }
        let p = db.periods
        return p.neighbour(unit, of: p.interval(unit, containing: Date()), offset: offset)
    }

    /// The same scope with the card's own period, when the user gave it one.
    @MainActor func own(_ card: Card, _ db: Database) -> PageScope {
        let choice = card.choice("period", CardPeriod.page)
        if choice == .page, earlier != nil || dates != nil { return self }
        var scope = self
        scope.yearAgo = false
        if choice == .all { scope.dates = db.allTime(); scope.earlier = nil; return scope }
        if choice != .page {
            scope.unit = choice == .week ? .week : choice == .year ? .year : .month
            scope.offset = 0
            scope.dates = nil
        }
        scope.earlier = db.periods.neighbour(scope.unit, of: scope.interval(db), offset: -1)
        return scope
    }

    /// The scope in a form the chart can show. A chart that can't show this period gets one that holds its last day.
    @MainActor func chart(_ kind: ChartKind, _ db: Database) -> ChartScope {
        var scope = ChartScope(ledger: ledger, account: account, unit: unit, offset: offset)
        guard !kind.units.isEmpty else { return scope }
        if dates != nil, kind.takesAnyDates { scope.dates = dates; return scope }
        if dates == nil, kind.units.contains(unit) { return scope }
        let p = db.periods, now = Date()
        let last = min(interval(db).end.addingTimeInterval(-1), now), step = dates != nil && kind.units.contains(.month) ? .month : kind.units.first!
        let from = p.interval(step, containing: now).start, to = p.interval(step, containing: last).start
        let gap = p.calendar.dateComponents([step == .year ? .year : step == .month ? .month : .day], from: from, to: to)
        scope.unit = step
        scope.offset = gap.year ?? gap.month ?? (gap.day ?? 0) / 7
        return scope
    }
}

/// The period a card shows.
enum CardPeriod: String, CaseIterable, Identifiable {
    case page, week, month, year, all
    var id: String { rawValue }
    var title: LocalizedStringKey {
        switch self {
        case .page: "Same as the page"
        case .week: "This week"
        case .month: "This month"
        case .year: "This year"
        case .all: "All"
        }
    }
}

extension EnvironmentValues {
    @Entry var pageScope = PageScope()
    /// Large and tall cards draw their charts taller.
    @Entry var chartScale: CGFloat = 1
}

private struct ChartHeight: ViewModifier {
    @Environment(\.chartScale) private var scale
    var height: CGFloat
    func body(content: Content) -> some View { content.frame(height: height * scale) }
}

private struct ChartPadding: ViewModifier {
    @Environment(\.shortChart) private var short
    func body(content: Content) -> some View { content.padding(.top, short ? -10 : 6).padding(.bottom, short ? 2 : 6) }
}

extension View {
    /// Room around a chart. On a card it moves up towards the title.
    func chartPadding() -> some View { modifier(ChartPadding()) }
    func chartHeight(_ height: CGFloat) -> some View { modifier(ChartHeight(height: height)) }
}

extension EnvironmentValues {
    /// True on the Statistics page, where a chart leaves out its extra figures and hints.
    @Entry var shortChart = false
}

/// A section of its own on a chart's page, and plain rows inside a card.
struct ChartBlock<Content: View>: View {
    @Environment(\.shortChart) private var short
    var note: LocalizedStringKey?
    @ViewBuilder var content: Content

    var body: some View {
        if short { content } else {
            Section { content } footer: { if let note { Text(note) } }
        }
    }
}

enum ChartKind: String, CaseIterable, Identifiable {
    case bars, pace, balance, steps, flow, shape, map, days, heat, years, rhythm, trend, changes, kept, sizes, largest, budgets
    var id: String { rawValue }
    /// Whether the small form still looks full at twice the height.
    var fillsTall: Bool { ![.shape, .days, .budgets].contains(self) }

    var title: LocalizedStringKey {
        switch self {
        case .bars: "Income and expense"
        case .balance: "Running balance"
        case .steps: "From income to balance"
        case .shape: "Spending shape"
        case .days: "Spending calendar"
        case .years: "This year and last"
        case .largest: "Largest expenses"
        case .budgets: "Budgets"
        case .pace: "Spending pace"
        case .flow: "Money flow"
        case .map: "Spending map"
        case .heat: "Daily heatmap"
        case .rhythm: "When you spend"
        case .trend: "Categories over time"
        case .changes: "What changed"
        case .kept: "Savings rate"
        case .sizes: "Purchase sizes"
        }
    }

    var summary: LocalizedStringKey {
        switch self {
        case .bars: "What came in and went out, day by day or month by month"
        case .balance: "Your income minus your spending, added up through the period"
        case .steps: "How each category takes a part of your income"
        case .shape: "Your biggest categories as a shape, over the period before"
        case .days: "A month at a glance, darker on expensive days"
        case .years: "Each month next to the same month a year before"
        case .largest: "The single purchases that cost the most"
        case .budgets: "How much of each budget is used"
        case .pace: "Your running total against the period before, and where it is heading"
        case .flow: "Where your money came from and where it went"
        case .map: "Every category as a tile sized by what you spent"
        case .heat: "A year of spending, one square for each day"
        case .rhythm: "The weekdays and hours you spend most"
        case .trend: "Your biggest categories, month by month"
        case .changes: "Categories that rose or fell the most"
        case .kept: "How much of each month's income you did not spend"
        case .sizes: "Whether many small purchases or a few big ones add up"
        }
    }

    var icon: String {
        switch self {
        case .bars: "chart.bar.xaxis"
        case .balance: "chart.line.uptrend.xyaxis"
        case .steps: "stairs"
        case .shape: "hexagon"
        case .days: "calendar.badge.clock"
        case .years: "calendar"
        case .largest: "list.number"
        case .budgets: "gauge.with.dots.needle.67percent"
        case .pace: "gauge.with.needle"
        case .flow: "arrow.triangle.branch"
        case .map: "square.grid.3x3.square"
        case .heat: "square.grid.4x3.fill"
        case .rhythm: "clock"
        case .trend: "chart.bar.fill"
        case .changes: "arrow.up.arrow.down"
        case .kept: "percent"
        case .sizes: "chart.bar"
        }
    }

    /// What one step of the arrows moves by. Empty for charts that show the latest months.
    var units: [PeriodUnit] {
        switch self {
        case .trend, .kept, .budgets: []
        case .heat, .years: [.year]
        case .days: [.month]
        case .bars, .pace, .balance, .steps, .flow, .shape, .map, .rhythm, .changes, .sizes, .largest: [.week, .month, .year]
        }
    }

    /// Whether the chart can show any two dates, not only whole weeks, months and years.
    var takesAnyDates: Bool { [.bars, .balance, .steps, .flow, .map, .rhythm, .sizes, .largest].contains(self) }
    /// Shows the latest months instead of one period.
    var showsMonths: Bool { self == .trend || self == .kept }
}

struct ChartScope: Hashable {
    var ledger: UUID?
    var account: UUID?
    var unit = PeriodUnit.month
    var offset = 0
    var months = 12
    /// Two dates of the user's own, in place of a whole period.
    var dates: DateInterval?

    func step(_ kind: ChartKind) -> PeriodUnit { kind.units.contains(unit) ? unit : kind.units.first ?? .month }

    @MainActor func interval(_ kind: ChartKind, _ db: Database) -> DateInterval {
        if let dates { return dates }
        let p = db.periods, unit = step(kind)
        return p.neighbour(unit, of: p.interval(unit, containing: Date()), offset: offset)
    }
}

struct ChartPage: View {
    @Environment(Store.self) private var store
    var kind: ChartKind
    @State var scope: ChartScope

    var body: some View {
        List { Group {
            if kind != .budgets { Section { controls } }
            // The charts keep their own selection, so touching one never recalculates the figures.
            ChartBody(kind: kind, scope: scope)
        }.listRowBackground(Color.cardRow) }
        .listLook()
        .navigationTitle(kind.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { FilterMenu(ledger: $scope.ledger, account: $scope.account) }
    }

    @ViewBuilder private var controls: some View {
        if kind.units.isEmpty {
            Picker("Range", selection: $scope.months) { Text("6 months").tag(6); Text("1 year").tag(12); Text("2 years").tag(24) }.pickerStyle(.segmented)
        } else {
            let unit = scope.step(kind), now = scope.interval(kind, store.db)
            if kind.units.count > 1 {
                Picker("Period", selection: Binding<PeriodUnit?>(get: { scope.dates == nil ? unit : nil }, set: { new in
                    guard let new else { return }
                    scope.unit = new; scope.offset = 0; scope.dates = nil
                })) {
                    Text("Week").tag(Optional(PeriodUnit.week)); Text("Month").tag(Optional(PeriodUnit.month)); Text("Year").tag(Optional(PeriodUnit.year))
                }
                .pickerStyle(.segmented)
            }
            if scope.dates == nil {
                PeriodBar(previous: "Earlier", next: "Later", step: { by in if by < 0 || scope.offset < 0 { scope.offset += by } }) {
                    Text(PeriodTitle.text(unit, now, store.db.settings))
                }
            } else {
                Text(PeriodTitle.dates(now)).font(.headline).frame(maxWidth: .infinity)
            }
        }
    }
}

/// Works out the figures for one chart and draws it.
struct ChartBody: View {
    @Environment(Store.self) private var store
    @Environment(\.shortChart) private var short
    @Environment(\.chartScale) private var scale
    var kind: ChartKind
    var scope: ChartScope

    private var unit: PeriodUnit { scope.step(kind) }

    var body: some View { content }

    @ViewBuilder private var content: some View {
        let db = store.db, now = scope.interval(kind, db), base = db.settings.baseCurrency
        let entries = kind.units.isEmpty ? [] : db.entries(ledgerID: scope.ledger, accountID: scope.account, in: now)
        switch kind {
        case .bars:
            let step = now.bucket
            BarsSection(points: db.trend(entries, in: now, by: step), unit: step, currency: base)
        case .balance:
            BalanceSection(points: db.runningBalance(entries, in: now, by: now.duration > 100 * 86400 ? now.bucket : .day), totals: db.totals(entries), currency: base).id(scope)
        case .steps:
            StepsSection(steps: db.balanceSteps(entries), currency: base)
        case .shape:
            ShapeSection(parts: db.spendingShape(entries, before: db.entries(ledgerID: scope.ledger, accountID: scope.account, in: before(now))), currency: base)
        case .days:
            let spending = entries.filter { !$0.isIncome }
            DaysSection(points: db.trend(spending, in: now, by: .day), spending: spending, currency: base).id(scope)
        case .years:
            YearsSection(months: db.yearOnYear(ledgerID: scope.ledger, accountID: scope.account, containing: now.start), currency: base).id(scope)
        case .largest:
            LargestSection(entries: db.largest(entries, limit: 50))
        case .budgets:
            BudgetsSection(ledger: scope.ledger)
        case .pace:
            PaceSection(pace: db.spendingPace(ledgerID: scope.ledger, accountID: scope.account, unit: unit, containing: now.start), budget: budget(now), unit: unit, currency: base)
        case .flow:
            FlowSection(flow: db.moneyFlow(entries, limit: short ? (scale > 2 ? 9 : scale > 1 ? 6 : 4) : 9), entries: entries, currency: base).id(scope)
        case .map:
            MapSection(entries: entries, currency: base).id(scope)
        case .heat:
            let spending = entries.filter { !$0.isIncome }
            HeatSection(spending: spending, points: db.trend(spending, in: now, by: .day), since: db.firstDay(ledgerID: scope.ledger, accountID: scope.account), currency: base).id(scope)
        case .rhythm:
            // Weekdays before the first record would drag the averages down.
            let used = DateInterval(start: min(max(now.start, db.firstDay(ledgerID: scope.ledger, accountID: scope.account)), now.end), end: now.end)
            RhythmSection(rhythm: db.spendingRhythm(entries, in: used), currency: base).id(scope)
        case .trend:
            CategoryTrendSection(trend: db.categoryTrend(ledgerID: scope.ledger, accountID: scope.account, months: scope.months), currency: base)
        case .changes:
            ChangesSection(changes: db.categoryChanges(ledgerID: scope.ledger, accountID: scope.account, unit: unit, containing: now.start),
                           entries: entries, isRunning: now.contains(Date()), currency: base)
        case .kept:
            let range = db.recentMonths(scope.months)
            KeptSection(points: db.trend(db.entries(ledgerID: scope.ledger, accountID: scope.account, in: range), in: range, by: .month), currency: base)
        case .sizes:
            SizesSection(sizes: db.purchaseSizes(entries), currency: base).id(scope)
        }
    }

    /// The period before. While this one is running, only the same number of days.
    private func before(_ now: DateInterval) -> DateInterval {
        var past = store.db.periods.neighbour(unit, of: now, offset: -1)
        if now.contains(Date()) { past.end = min(past.end, past.start.addingTimeInterval(Date().timeIntervalSince(now.start))) }
        return past
    }

    /// The limit for everything in the ledger, when there is one for this kind of period.
    private func budget(_ now: DateInterval) -> Decimal? {
        let db = store.db
        guard scope.account == nil, let ledger = scope.ledger ?? (db.ledgers.count == 1 ? db.ledgers.first?.id : nil),
              let budget = db.budgets.first(where: { $0.ledgerID == ledger && $0.categoryID == nil && $0.period == unit }) else { return nil }
        return db.budgetStatus(budget, on: now.start).limit
    }
}

// MARK: Shared parts

/// Limits Statistics and its charts to one ledger or account.
struct FilterMenu<More: View>: View {
    @Environment(Store.self) private var store
    @Binding var ledger: UUID?
    @Binding var account: UUID?
    @ViewBuilder var more: More

    var body: some View {
        Menu {
            Picker("Ledger", selection: $ledger) {
                Text("All ledgers").tag(UUID?.none)
                ForEach(store.db.ledgers) { IconLabel($0.name, $0.icon).tag(Optional($0.id)) }
            }
            .pickerStyle(.menu)
            Picker("Account", selection: $account) {
                Text("All accounts").tag(UUID?.none)
                ForEach(store.db.openAccounts()) { IconLabel($0.name, $0.icon).tag(Optional($0.id)) }
            }
            .pickerStyle(.menu)
            more
        } label: { Label("Filters", systemImage: account == nil && ledger == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill") }
    }
}

extension FilterMenu where More == EmptyView {
    init(ledger: Binding<UUID?>, account: Binding<UUID?>) { self.init(ledger: ledger, account: account) { EmptyView() } }
}

extension DateInterval {
    /// How finely to divide this stretch of time, so a chart has neither too few bars nor too many.
    var bucket: PeriodUnit {
        let days = duration / 86400
        return days <= 45 ? .day : days <= 120 ? .week : days <= 1500 ? .month : .year
    }
}

extension PeriodTitle {
    /// Two dates of the user's own.
    static func dates(_ interval: DateInterval) -> String {
        let style = Date.FormatStyle.dateTime.day().month(.abbreviated).year()
        return "\(interval.start.formatted(style)) – \(interval.end.addingTimeInterval(-1).formatted(style))"
    }
}

func recordCount(_ count: Int) -> LocalizedStringKey { count == 1 ? "1 record" : "\(count) records" }

/// An amount axis that leaves the figures out when amounts are hidden.
private struct MoneyAxis: ViewModifier {
    @AppStorage("hideAmounts") private var hidden = false

    func body(content: Content) -> some View {
        content.chartYAxis {
            AxisMarks { value in
                AxisGridLine()
                if !hidden, let amount = value.as(Double.self) {
                    AxisValueLabel { Text(amount.formatted(.number.notation(.compactName))) }
                }
            }
        }
    }
}

extension View {
    func moneyAxis() -> some View { modifier(MoneyAxis()) }
}

/// A name with the mark that stands for it in a chart, and its amount.
struct KeyFigure: View {
    var name: LocalizedStringKey
    var color: Color?
    var amount: Decimal?
    var currency: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                if let color { Capsule().fill(color).frame(width: 12, height: 4) }
                Text(name).font(.caption).foregroundStyle(.secondary)
            }
            if let amount { MoneyText(amount, currency).font(.headline) } else { Text("–").font(.headline) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// The records behind a part of a chart.
struct RecordsPage: View {
    @Environment(Store.self) private var store
    var title: String
    var ids: Set<UUID>

    var body: some View {
        RecordList(transactions: store.db.transactions.filter { ids.contains($0.id) }.sorted { $0.date > $1.date }) { EmptyView() }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
    }
}

/// What a chart shows when there is nothing to draw.
struct NoChart: View {
    @Environment(\.shortChart) private var short
    var body: some View {
        if short { Text("There are no records for this period.").font(.subheadline).foregroundStyle(.secondary) } else {
            EmptyNote(title: "Nothing to show", icon: "chart.xyaxis.line", text: "There are no records for this period.")
        }
    }
}

extension Color {
    /// Five steps of one colour, from little to much. Level 0 means nothing was spent.
    static func heat(_ level: Int) -> Color {
        level == 0 ? Color(.tertiarySystemFill) : Color.expense.opacity([0.2, 0.4, 0.6, 0.8, 1][min(level, 5) - 1])
    }
}

/// The key for heat colours.
struct HeatKey: View {
    var body: some View {
        HStack(spacing: 4) {
            Text("Less")
            ForEach(0..<6, id: \.self) { RoundedRectangle(cornerRadius: 3).fill(Color.heat($0)).frame(width: 14, height: 14) }
            Text("More")
        }
        .font(.caption2).foregroundStyle(.secondary)
        .accessibilityHidden(true)
    }
}
