import Charts
import IRichCore
import SwiftUI

/// The list of extra charts, opened from Statistics.
struct ChartsView: View {
    var ledger: UUID?

    var body: some View {
        List(ChartKind.allCases) { kind in
            NavigationLink { ChartPage(kind: kind, scope: ChartScope(ledger: ledger)) } label: {
                HStack(spacing: 12) {
                    IconBadge(icon: kind.icon, color: "blue")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(kind.title)
                        Text(kind.summary).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 2)
            }
            .accessibilityIdentifier("chart-\(kind.rawValue)")
        }
        .navigationTitle("More charts")
        .navigationBarTitleDisplayMode(.inline)
    }
}

enum ChartKind: String, CaseIterable, Identifiable {
    case pace, flow, map, heat, rhythm, trend, changes, kept, sizes
    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .pace: "Spending pace"
        case .flow: "Money flow"
        case .map: "Spending map"
        case .heat: "Daily heatmap"
        case .rhythm: "When you spend"
        case .trend: "Categories over time"
        case .changes: "What changed"
        case .kept: "Share of income kept"
        case .sizes: "Purchase sizes"
        }
    }

    var summary: LocalizedStringKey {
        switch self {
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
        case .pace: "gauge.with.needle"
        case .flow: "arrow.triangle.branch"
        case .map: "square.grid.3x3.square"
        case .heat: "calendar"
        case .rhythm: "clock"
        case .trend: "chart.bar.xaxis"
        case .changes: "arrow.up.arrow.down"
        case .kept: "percent"
        case .sizes: "chart.bar"
        }
    }

    /// What one step of the arrows moves by. Empty for charts that show the latest months.
    var units: [PeriodUnit] {
        switch self {
        case .trend, .kept: []
        case .heat: [.year]
        case .pace, .flow, .map, .rhythm, .changes, .sizes: [.month, .year]
        }
    }
}

struct ChartScope: Hashable {
    var ledger: UUID?
    var unit = PeriodUnit.month
    var offset = 0
    var months = 12
}

struct ChartPage: View {
    @Environment(Store.self) private var store
    var kind: ChartKind
    @State var scope: ChartScope

    private var unit: PeriodUnit { kind.units.contains(scope.unit) ? scope.unit : kind.units.first ?? .month }
    private var interval: DateInterval {
        let p = store.db.periods
        return p.neighbour(unit, of: p.interval(unit, containing: Date()), offset: scope.offset)
    }

    var body: some View {
        List {
            Section { controls }
            // The charts below keep their own selection, so touching one never recalculates the figures.
            content
        }
        .navigationTitle(kind.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Menu {
                Picker("Ledger", selection: $scope.ledger) {
                    Text("All ledgers").tag(UUID?.none)
                    ForEach(store.db.ledgers) { Label($0.name, systemImage: $0.icon).tag(Optional($0.id)) }
                }
            } label: { Label("Ledger", systemImage: "book.closed") }
        }
    }

    @ViewBuilder private var controls: some View {
        if kind.units.isEmpty {
            Picker("Range", selection: $scope.months) { Text("6 months").tag(6); Text("1 year").tag(12); Text("2 years").tag(24) }.pickerStyle(.segmented)
        } else {
            if kind.units.count > 1 {
                Picker("Period", selection: $scope.unit) { Text("Month").tag(PeriodUnit.month); Text("Year").tag(PeriodUnit.year) }
                    .pickerStyle(.segmented)
                    .onChange(of: scope.unit) { _, _ in scope.offset = 0 }
            }
            HStack {
                Button("Earlier", systemImage: "chevron.left") { scope.offset -= 1 }
                Spacer()
                Text(PeriodTitle.text(unit, interval, store.db.settings)).font(.headline)
                Spacer()
                Button("Later", systemImage: "chevron.right") { scope.offset += 1 }.disabled(scope.offset >= 0)
            }
            .labelStyle(.iconOnly).buttonStyle(.borderless)
        }
    }

    @ViewBuilder private var content: some View {
        let db = store.db, now = interval, base = db.settings.baseCurrency
        switch kind {
        case .pace:
            PaceSection(pace: db.spendingPace(ledgerID: scope.ledger, unit: unit, containing: now.start), budget: budget(now), unit: unit, currency: base)
        case .flow:
            let entries = db.entries(ledgerID: scope.ledger, in: now)
            FlowSection(flow: db.moneyFlow(entries), entries: entries, currency: base).id(scope)
        case .map:
            MapSection(entries: db.entries(ledgerID: scope.ledger, in: now), currency: base).id(scope)
        case .heat:
            let spending = db.entries(ledgerID: scope.ledger, in: now).filter { !$0.isIncome }
            HeatSection(spending: spending, points: db.trend(spending, in: now, by: .day), since: db.firstDay(ledgerID: scope.ledger), currency: base).id(scope)
        case .rhythm:
            // Weekdays before the first record would drag the averages down.
            let used = DateInterval(start: min(max(now.start, db.firstDay(ledgerID: scope.ledger)), now.end), end: now.end)
            RhythmSection(rhythm: db.spendingRhythm(db.entries(ledgerID: scope.ledger, in: now), in: used), currency: base).id(scope)
        case .trend:
            CategoryTrendSection(trend: db.categoryTrend(ledgerID: scope.ledger, months: scope.months), currency: base)
        case .changes:
            ChangesSection(changes: db.categoryChanges(ledgerID: scope.ledger, unit: unit, containing: now.start),
                           entries: db.entries(ledgerID: scope.ledger, in: now), isRunning: scope.offset == 0, currency: base)
        case .kept:
            let range = db.recentMonths(scope.months)
            KeptSection(points: db.trend(db.entries(ledgerID: scope.ledger, in: range), in: range, by: .month), currency: base)
        case .sizes:
            SizesSection(sizes: db.purchaseSizes(db.entries(ledgerID: scope.ledger, in: now)), currency: base).id(scope)
        }
    }

    /// The limit for everything in the ledger, when there is one for this kind of period.
    private func budget(_ now: DateInterval) -> Decimal? {
        let db = store.db
        guard let ledger = scope.ledger ?? (db.ledgers.count == 1 ? db.ledgers.first?.id : nil),
              let budget = db.budgets.first(where: { $0.ledgerID == ledger && $0.categoryID == nil && $0.period == unit }) else { return nil }
        return db.budgetStatus(budget, on: now.start).limit
    }
}

// MARK: Shared parts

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
    var body: some View {
        EmptyNote(title: "Nothing to show", icon: "chart.xyaxis.line", text: "There are no records for this period.")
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
