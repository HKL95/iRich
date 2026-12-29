import Charts
import IRichCore
import SwiftUI

/// The charts the user keeps on the Statistics page, on this device.
enum PinnedCharts {
    static let key = "statsCards", standard = "pace"
    static func read(_ saved: String) -> [ChartKind] { saved.split(separator: ",").compactMap { ChartKind(rawValue: String($0)) } }
    static func save(_ kinds: [ChartKind]) -> String { kinds.map(\.rawValue).joined(separator: ",") }
}

/// Every chart, to open or to keep on the Statistics page.
struct ChartsView: View {
    var scope: (ChartKind) -> ChartScope
    @AppStorage(PinnedCharts.key) private var saved = PinnedCharts.standard

    var body: some View {
        let pinned = PinnedCharts.read(saved), rest = ChartKind.allCases.filter { !pinned.contains($0) }
        List {
            if !pinned.isEmpty {
                Section {
                    ForEach(pinned) { row($0, true) }
                        .onMove { from, to in
                            var kinds = pinned
                            kinds.move(fromOffsets: from, toOffset: to)
                            saved = PinnedCharts.save(kinds)
                        }
                } header: { Text("On the Statistics page") } footer: { Text("Touch and hold a chart, then drag it to change the order.") }
            }
            if !rest.isEmpty { Section("Add a chart") { ForEach(rest) { row($0, false) } } }
        }
        .listLook()
        .navigationTitle("Charts")
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.selection, trigger: saved)
    }

    private func row(_ kind: ChartKind, _ on: Bool) -> some View {
        HStack(spacing: 12) {
            Button {
                var kinds = PinnedCharts.read(saved)
                if on { kinds.removeAll { $0 == kind } } else { kinds.append(kind) }
                Layout.shared.animate { saved = PinnedCharts.save(kinds) }
            } label: {
                Image(systemName: on ? "minus.circle.fill" : "plus.circle.fill")
                    .font(.title2).symbolRenderingMode(.palette).foregroundStyle(.white, on ? Color.red : Color.green)
                    .frame(width: 32, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(on ? "Remove from the Statistics page" : "Add to the Statistics page")
            .accessibilityIdentifier("pin-\(kind.rawValue)")
            NavigationLink { ChartPage(kind: kind, scope: scope(kind)) } label: {
                HStack(spacing: 12) {
                    Image(systemName: kind.icon).foregroundStyle(Color.accentColor).frame(width: 26)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(kind.title)
                        Text(kind.summary).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .accessibilityIdentifier("chart-\(kind.rawValue)")
        }
    }
}

/// One chart on the Statistics page. It follows that page's period, and its title opens the full chart.
struct ChartCard: View {
    @Environment(Store.self) private var store
    @AppStorage(PinnedCharts.key) private var saved = PinnedCharts.standard
    var kind: ChartKind
    var scope: ChartScope
    /// What the page shows. The card names its own period when it differs.
    var page: DateInterval

    var body: some View {
        Section {
            NavigationLink { ChartPage(kind: kind, scope: scope) } label: {
                CardTitle(kind.title) {
                    HStack(spacing: 4) {
                        if let period { Text(period).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                        options
                    }
                }
                .padding(.bottom, -8)
            }
            .accessibilityIdentifier("open-\(kind.rawValue)")
            .listRowSeparator(.hidden, edges: .bottom)
            ChartBody(kind: kind, scope: scope).environment(\.shortChart, true)
        }
    }

    private var options: some View {
        let kinds = PinnedCharts.read(saved), place = kinds.firstIndex(of: kind) ?? 0
        return Menu {
            if place > 0 { Button("Move up", systemImage: "arrow.up") { move(place, -1) } }
            if place < kinds.count - 1 { Button("Move down", systemImage: "arrow.down") { move(place, 1) } }
            Button("Remove", systemImage: "minus.circle", role: .destructive) {
                Layout.shared.animate { saved = PinnedCharts.save(kinds.filter { $0 != kind }) }
            }
        } label: {
            Image(systemName: "ellipsis").foregroundStyle(.secondary).frame(width: 36, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Chart options")
        .accessibilityIdentifier("options-\(kind.rawValue)")
    }

    private var period: String? {
        if kind.units.isEmpty { return String(localized: "Last 12 months") }
        let own = scope.interval(kind, store.db)
        return own == page ? nil : PeriodTitle.text(scope.step(kind), own, store.db.settings)
    }

    private func move(_ place: Int, _ by: Int) {
        var kinds = PinnedCharts.read(saved)
        kinds.swapAt(place, place + by)
        Layout.shared.animate { saved = PinnedCharts.save(kinds) }
    }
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
        case .kept: "Savings rate"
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
        case .pace, .flow, .map, .rhythm, .changes, .sizes: [.week, .month, .year]
        }
    }

    /// Whether the chart can show any two dates, not only whole weeks, months and years.
    var takesAnyDates: Bool { [.flow, .map, .rhythm, .sizes].contains(self) }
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
        List {
            Section { controls }
            // The charts keep their own selection, so touching one never recalculates the figures.
            ChartBody(kind: kind, scope: scope)
        }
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
    var kind: ChartKind
    var scope: ChartScope

    private var unit: PeriodUnit { scope.step(kind) }

    var body: some View { content }

    @ViewBuilder private var content: some View {
        let db = store.db, now = scope.interval(kind, db), base = db.settings.baseCurrency
        switch kind {
        case .pace:
            PaceSection(pace: db.spendingPace(ledgerID: scope.ledger, accountID: scope.account, unit: unit, containing: now.start), budget: budget(now), unit: unit, currency: base)
        case .flow:
            let entries = db.entries(ledgerID: scope.ledger, accountID: scope.account, in: now)
            FlowSection(flow: db.moneyFlow(entries), entries: entries, currency: base).id(scope)
        case .map:
            MapSection(entries: db.entries(ledgerID: scope.ledger, accountID: scope.account, in: now), currency: base).id(scope)
        case .heat:
            let spending = db.entries(ledgerID: scope.ledger, accountID: scope.account, in: now).filter { !$0.isIncome }
            HeatSection(spending: spending, points: db.trend(spending, in: now, by: .day), since: db.firstDay(ledgerID: scope.ledger, accountID: scope.account), currency: base).id(scope)
        case .rhythm:
            // Weekdays before the first record would drag the averages down.
            let used = DateInterval(start: min(max(now.start, db.firstDay(ledgerID: scope.ledger, accountID: scope.account)), now.end), end: now.end)
            RhythmSection(rhythm: db.spendingRhythm(db.entries(ledgerID: scope.ledger, accountID: scope.account, in: now), in: used), currency: base).id(scope)
        case .trend:
            CategoryTrendSection(trend: db.categoryTrend(ledgerID: scope.ledger, accountID: scope.account, months: scope.months), currency: base)
        case .changes:
            ChangesSection(changes: db.categoryChanges(ledgerID: scope.ledger, accountID: scope.account, unit: unit, containing: now.start),
                           entries: db.entries(ledgerID: scope.ledger, accountID: scope.account, in: now), isRunning: now.contains(Date()), currency: base)
        case .kept:
            let range = db.recentMonths(scope.months)
            KeptSection(points: db.trend(db.entries(ledgerID: scope.ledger, accountID: scope.account, in: range), in: range, by: .month), currency: base)
        case .sizes:
            SizesSection(sizes: db.purchaseSizes(db.entries(ledgerID: scope.ledger, accountID: scope.account, in: now)), currency: base).id(scope)
        }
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
