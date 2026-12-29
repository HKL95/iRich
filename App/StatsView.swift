import Charts
import IRichCore
import SwiftUI

struct StatsView: View {
    enum Span: String, CaseIterable { case week, month, year, all, custom }
    enum Against: String { case before, lastYear }

    @Environment(Store.self) private var store
    @State private var span = Span.month
    @State private var offset = 0
    @State private var custom = DateInterval(start: Calendar.current.startOfDay(for: Date().addingTimeInterval(-90 * 86400)),
                                             end: Calendar.current.startOfDay(for: Date().addingTimeInterval(86400)))
    @State private var ledger: UUID?
    @State private var income = false
    @State private var key = SliceKey.category
    @State private var account: UUID?
    @State private var showsAll = false
    @AppStorage("statsAgainst") private var against = Against.before
    @AppStorage(PinnedCharts.key) private var pinned = PinnedCharts.standard

    private var yearAgo: Bool { against == .lastYear && span != .year }

    private var unit: PeriodUnit { span == .week ? .week : span == .year ? .year : .month }

    /// The period to compare with. Everything at once has nothing to compare with.
    private func earlier() -> DateInterval? {
        guard span != .all else { return nil }
        guard against == .lastYear, span != .year else { return interval(-1) }
        let now = interval(), c = store.db.periods.calendar
        // Weeks don't start on the same date each year, so go back 52 of them.
        func back(_ date: Date) -> Date { span == .week ? c.date(byAdding: .day, value: -364, to: date)! : c.date(byAdding: .year, value: -1, to: date)! }
        return DateInterval(start: back(now.start), end: back(now.end))
    }

    private func found(_ interval: DateInterval?) -> [StatEntry] {
        guard let interval else { return [] }
        let list = store.db.entries(ledgerID: ledger, in: interval)
        return account == nil ? list : list.filter { $0.accountID == account }
    }

    private func interval(_ shift: Int = 0) -> DateInterval {
        if span == .all { return store.db.allTime() }
        if span == .custom {
            return shift == 0 ? custom : DateInterval(start: custom.start.addingTimeInterval(-custom.duration), duration: custom.duration)
        }
        let p = store.db.periods
        return p.neighbour(unit, of: p.interval(unit, containing: Date()), offset: offset + shift)
    }

    var body: some View {
        NavigationStack {
            let db = store.db, now = interval()
            let entries = found(now), old = found(earlier())
            let totals = db.totals(entries), before = db.totals(old)
            List {
                if !db.currenciesMissingRates.isEmpty {
                    Label("No exchange rate for \(db.currenciesMissingRates.joined(separator: ", ")). Those amounts are counted one for one. Add rates under More, Currencies.",
                          systemImage: "exclamationmark.triangle.fill").font(.footnote)
                }
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        periodBar(now)
                        SummaryTiles(totals: totals, before: before, daily: totals.expense / Decimal(daysPassed(now)), currency: db.settings.baseCurrency, yearAgo: yearAgo)
                    }
                    .foregroundStyle(.white)
                    .padding(.vertical, 4)
                    .listRowBackground(HeroFill())
                }
                if span == .custom { Section { DateRangeRows(interval: $custom) } }
                Section {
                    CardTitle("Income and expense") { ColorKey() }.padding(.bottom, -8).listRowSeparator(.hidden, edges: .bottom)
                    TrendChart(points: db.trend(entries, in: now, by: bucket(now)), unit: bucket(now), currency: db.settings.baseCurrency)
                }
                Section { breakdown(entries, old) }
                ForEach(PinnedCharts.read(pinned)) { ChartCard(kind: $0, scope: scope($0), page: now) }
            }
            .listLook()
            .navigationTitle("Statistics")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    FilterMenu(ledger: $ledger, account: $account) {
                        if span != .all, span != .year {
                            Picker("Compare with", selection: $against) { Text("The period before").tag(Against.before); Text("The same time last year").tag(Against.lastYear) }
                                .pickerStyle(.menu)
                        }
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    NavigationLink { YearView() } label: { Label("Year in review", systemImage: "sparkles") }
                    NavigationLink { ChartsView { scope($0) } } label: { Label("Add a chart", systemImage: "rectangle.stack.badge.plus") }
                }
            }
        }
    }

    /// The page's filters and period, in a form the chart can show.
    private func scope(_ kind: ChartKind) -> ChartScope {
        var scope = ChartScope(ledger: ledger, account: account, unit: unit, offset: offset)
        if kind == .heat {
            // The year that holds the page's period.
            let p = store.db.periods, date = min(interval().start, Date())
            let this = p.interval(.year, containing: Date()).start, then = p.interval(.year, containing: span == .all || span == .custom ? min(interval().end.addingTimeInterval(-1), Date()) : date).start
            scope.offset = p.calendar.dateComponents([.year], from: this, to: then).year ?? 0
        } else if span == .all || span == .custom {
            scope.offset = 0
            if kind.takesAnyDates { scope.dates = interval() }
        }
        return scope
    }

    /// Days since the first record that have already come, so the average isn't watered down.
    private func daysPassed(_ now: DateInterval) -> Int {
        let start = max(now.start, store.db.firstDay(ledgerID: ledger, accountID: account)), end = min(now.end, Date())
        return max(1, Int((end.timeIntervalSince(start) / 86400).rounded(.up)))
    }

    private func bucket(_ interval: DateInterval) -> PeriodUnit {
        let days = interval.duration / 86400
        return days <= 45 ? .day : days <= 120 ? .week : days <= 1500 ? .month : .year
    }

    /// One line: the arrows move through time, and the title in the middle changes what a step is.
    @ViewBuilder private func periodBar(_ now: DateInterval) -> some View {
        if span == .all || span == .custom {
            periodMenu(PeriodTitle.dates(now), steps: false).font(.headline).frame(maxWidth: .infinity, minHeight: 34)
        } else {
            PeriodBar(previous: "Earlier", next: "Later", step: { by in Layout.shared.animate { offset += by } }) {
                periodMenu(PeriodTitle.text(unit, now, store.db.settings), steps: true)
            }
        }
    }

    private func periodMenu(_ title: String, steps: Bool) -> some View {
        Menu {
            Picker("Period", selection: Binding(get: { span }, set: { span = $0; offset = 0 })) {
                ForEach(Span.allCases, id: \.self) { Text(LocalizedStringKey($0.rawValue.capitalized)).tag($0) }
            }
            .pickerStyle(.inline)
            if steps, offset != 0 { Button("Go to today", systemImage: "arrow.uturn.backward") { offset = 0 } }
        } label: {
            VStack(spacing: 1) {
                HStack(spacing: 5) {
                    Text(title).lineLimit(1).minimumScaleFactor(0.8)
                    Image(systemName: "chevron.up.chevron.down").font(.caption2.bold()).opacity(0.8)
                }
                if let filter { Text(filter).font(.caption).opacity(0.8).lineLimit(1) }
            }
            .foregroundStyle(.white)
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("period")
    }

    /// Names the ledger and account, so a filter that was left on doesn't look like missing money.
    private var filter: String? {
        let names = [store.db.ledger(ledger)?.name, store.db.account(account)?.name].compactMap { $0 }
        return names.isEmpty ? nil : names.joined(separator: " · ")
    }

    @ViewBuilder private func breakdown(_ entries: [StatEntry], _ old: [StatEntry]) -> some View {
        let slices = store.db.slices(entries, income: income, by: key)
        let previous = store.db.slices(old, income: income, by: key)
        HStack {
            Picker("Show", selection: $income) { Text("Expense").tag(false); Text("Income").tag(true) }.pickerStyle(.segmented)
            Picker("Group by", selection: $key) { ForEach(SliceKey.allCases, id: \.self) { Text(LocalizedStringKey($0.rawValue.capitalized)).tag($0) } }
                .pickerStyle(.menu).labelsHidden().fixedSize()
        }
        .buttonStyle(.borderless)
        if slices.isEmpty {
            Text("There are no records for this period.").font(.subheadline).foregroundStyle(.secondary)
        } else {
            let shown = showsAll || slices.count <= 7 ? slices : Array(slices.prefix(6))
            if key == .category { CategoryDonut(slices: slices, currency: store.db.settings.baseCurrency) }
            ForEach(shown) { slice in
                NavigationLink {
                    SliceRecords(slice: slice, entries: entries, income: income, key: key)
                } label: {
                    SliceRow(slice: slice, before: previous.first { $0.id == slice.id }?.amount, tint: income ? .income : .expense, yearAgo: yearAgo)
                }
            }
            if slices.count > 7 {
                Button(showsAll ? "Show fewer" : "Show all \(slices.count)") { Layout.shared.animate { showsAll.toggle() } }.font(.subheadline)
            }
        }
    }
}

struct SliceRecords: View {
    @Environment(Store.self) private var store
    var slice: Slice
    var entries: [StatEntry]
    var income: Bool
    var key: SliceKey

    var body: some View {
        let ids = Set(entries.filter { store.db.slices([$0], income: income, by: key).contains { $0.id == slice.id } }.map(\.transactionID))
        let mine = entries.filter { ids.contains($0.transactionID) }
        // Subcategories, or for any other grouping the categories, inside this part.
        let inside = store.db.slices(mine, income: income, by: key == .category ? .subcategory : .category)
        RecordList(transactions: store.db.transactions.filter { ids.contains($0.id) }.sorted { $0.date > $1.date }) {
            if !mine.isEmpty {
                Section {
                    let total = mine.reduce(Decimal(0)) { $0 + $1.amount }
                    LabeledContent("Total") { MoneyText(total, store.db.settings.baseCurrency) }
                    LabeledContent("Average record") { MoneyText((total / Decimal(mine.count)).rounded(), store.db.settings.baseCurrency) }
                    SliceHistory(slice: slice, income: income, key: key)
                }
                if inside.count > 1, key != .subcategory {
                    Section(key == .category ? "Subcategories" : "Categories") { ForEach(inside) { SliceRow(slice: $0, before: nil, tint: income ? .income : .expense) } }
                }
            }
        }
            .navigationTitle(slice.name)
            .navigationBarTitleDisplayMode(.inline)
    }
}

/// The last twelve months of one category, payee, tag or account.
struct SliceHistory: View {
    @Environment(Store.self) private var store
    var slice: Slice
    var income: Bool
    var key: SliceKey

    var body: some View {
        let db = store.db, p = db.periods
        let month = p.interval(.month, containing: Date()), first = p.neighbour(.month, of: month, offset: -11)
        let span = DateInterval(start: first.start, end: month.end)
        let points = db.trend(db.entries(ledgerID: nil, in: span).filter { belongs($0, db) }, in: span, by: .month)
        VStack(alignment: .leading, spacing: 6) {
            Text("Last 12 months, all ledgers").font(.caption).foregroundStyle(.secondary)
            Chart(points) { point in
                BarMark(x: .value("Month", point.date, unit: .month), y: .value("Amount", (income ? point.income : point.expense).double))
                    .foregroundStyle(income ? Color.income : Color.expense).cornerRadius(3)
            }
            .chartYAxis { AxisMarks(format: FloatingPointFormatStyle<Double>.number.notation(.compactName)) }
            .frame(height: 130)
        }
        .padding(.vertical, 4)
    }

    private func belongs(_ e: StatEntry, _ db: Database) -> Bool {
        guard e.isIncome == income else { return false }
        switch key {
        case .category: return e.categoryID == slice.categoryID || e.categoryID.flatMap { db.category($0)?.parentID }.map { $0 == slice.categoryID } ?? false
        case .subcategory: return e.categoryID == slice.categoryID
        case .payee: return e.payee == slice.id
        case .tag: return slice.id.isEmpty ? e.tags.isEmpty : e.tags.contains(slice.id)
        case .account: return (e.accountID?.uuidString ?? "none") == slice.id
        }
    }
}

/// The figures in the main card, in white.
struct SummaryTiles: View {
    var totals: Totals
    var before: Totals
    var daily: Decimal
    var currency: String
    var yearAgo = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Expense").font(.subheadline).opacity(0.8)
                MoneyText(totals.expense, currency).font(.system(.largeTitle, design: .rounded).weight(.semibold)).lineLimit(1).minimumScaleFactor(0.6)
                Change(now: totals.expense, before: before.expense, yearAgo: yearAgo, color: .white.opacity(0.85))
            }
            HStack(alignment: .top) {
                Figure("Income", totals.income, currency).frame(maxWidth: .infinity, alignment: .leading)
                Figure("Balance left", totals.balance, currency).frame(maxWidth: .infinity, alignment: .leading)
                Figure("Daily average", daily.rounded(), currency).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// Which colour is which in the main chart.
private struct ColorKey: View {
    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 4) { Capsule().fill(Color.expense).frame(width: 12, height: 4); Text("Expense") }
            HStack(spacing: 4) { Capsule().fill(Color.income).frame(width: 12, height: 4); Text("Income") }
        }
        .font(.caption).foregroundStyle(.secondary)
    }
}

/// How a figure compares with the period before.
struct Change: View {
    var now: Decimal
    var before: Decimal
    var yearAgo = false
    /// Only the arrow and the size. VoiceOver still reads it in full.
    var isShort = false
    var color = Color.secondary
    var body: some View {
        if before > 0 {
            let change = ((now - before) / before).double
            let size = abs(change).formatted(.percent.precision(.fractionLength(0)))
            let text: LocalizedStringKey = yearAgo
                ? (abs(change) < 0.005 ? "About the same as a year before" : change >= 0 ? "\(size) more than a year before" : "\(size) less than a year before")
                : (abs(change) < 0.005 ? "About the same as the period before" : change >= 0 ? "\(size) more than the period before" : "\(size) less than the period before")
            HStack(spacing: 3) {
                Image(systemName: abs(change) < 0.005 ? "equal" : change >= 0 ? "arrow.up.right" : "arrow.down.right")
                if !isShort { Text(text) } else if abs(change) >= 0.005 { Text(size) }
            }
            .font(.caption).foregroundStyle(color)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(text))
        }
    }
}

struct TrendChart: View {
    var points: [TrendPoint]
    var unit: PeriodUnit
    var currency: String
    @State private var picked: Date?

    private var component: Calendar.Component { unit == .day ? .day : unit == .week ? .weekOfYear : unit == .year ? .year : .month }
    private var chosen: TrendPoint? {
        guard let picked else { return nil }
        return points.last { $0.date <= picked }
    }

    var body: some View {
        Chart {
            ForEach(points) { point in
                BarMark(x: .value("Date", point.date, unit: component), y: .value("Amount", point.income.double))
                    .foregroundStyle(by: .value("Type", tr("Income")))
                    .position(by: .value("Type", tr("Income")))
                    .cornerRadius(3)
                BarMark(x: .value("Date", point.date, unit: component), y: .value("Amount", point.expense.double))
                    .foregroundStyle(by: .value("Type", tr("Expense")))
                    .position(by: .value("Type", tr("Expense")))
                    .cornerRadius(3)
            }
            if let chosen {
                RuleMark(x: .value("Date", chosen.date, unit: component)).foregroundStyle(Color.secondary.opacity(0.4)).lineStyle(StrokeStyle(lineWidth: 1))
                    .annotation(position: .top, spacing: 0, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) { readout(chosen) }
            }
        }
        .chartForegroundStyleScale([tr("Income"): Color.income, tr("Expense"): Color.expense])
        .chartLegend(.hidden)
        .chartXSelection(value: $picked)
        .moneyAxis()
        .frame(height: 170)
        .sensoryFeedback(.selection, trigger: chosen?.date)
    }

    private func readout(_ point: TrendPoint) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(unit == .year ? point.date.formatted(.dateTime.year()) : unit == .month ? point.date.formatted(.dateTime.month(.wide).year()) : point.date.formatted(.dateTime.day().month()))
                .foregroundStyle(.secondary)
            HStack(spacing: 5) { Capsule().fill(Color.expense).frame(width: 10, height: 4); MoneyText(point.expense, currency) }
            HStack(spacing: 5) { Capsule().fill(Color.income).frame(width: 10, height: 4); MoneyText(point.income, currency) }
        }
        .font(.caption)
        .padding(8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
    }
}

struct CategoryDonut: View {
    @Environment(Store.self) private var store
    var slices: [Slice]
    var currency: String
    @State private var angle: Double?
    @State private var picked: String?

    private struct Piece: Identifiable { var id: String; var name: String; var amount: Decimal; var color: Color }

    /// The seven biggest categories keep their own colour. The rest are drawn together in grey.
    private var pieces: [Piece] {
        let positive = slices.filter { $0.amount > 0 }
        var result = positive.prefix(7).map { Piece(id: $0.id, name: $0.name, amount: $0.amount, color: .named(store.db.category($0.categoryID)?.color ?? "gray")) }
        let rest = positive.dropFirst(7).reduce(Decimal(0)) { $0 + $1.amount }
        if rest > 0 { result.append(Piece(id: "rest", name: String(localized: "Everything else"), amount: rest, color: .gray)) }
        return result
    }

    var body: some View {
        let pieces = self.pieces, chosen = pieces.first { $0.id == picked }
        Chart(pieces) { piece in
            SectorMark(angle: .value("Amount", piece.amount.double), innerRadius: .ratio(0.68), angularInset: 1.5)
                .cornerRadius(3)
                .foregroundStyle(piece.color)
                .opacity(chosen == nil || chosen?.id == piece.id ? 1 : 0.35)
                .accessibilityLabel(piece.name)
                .accessibilityValue(piece.amount.money(currency))
        }
        .chartLegend(.hidden)
        .chartAngleSelection(value: $angle)
        .onChange(of: angle) { old, new in
            guard let new else { return }
            var end = 0.0
            let hit = pieces.first { end += $0.amount.double; return new <= end }?.id
            // Tapping the same part again goes back to the total.
            withAnimation(.snappy) { picked = old == nil && hit == picked ? nil : hit }
        }
        .sensoryFeedback(.selection, trigger: picked)
        .chartBackground { _ in
            VStack(spacing: 2) {
                if let chosen { Text(chosen.name).font(.caption).foregroundStyle(.secondary).lineLimit(1).frame(maxWidth: 110) } else { Text("Total").font(.caption).foregroundStyle(.secondary) }
                MoneyText(chosen?.amount ?? slices.reduce(0) { $0 + $1.amount }, currency).font(.headline)
            }
        }
        .frame(height: 176)
        .padding(.vertical, 6)
    }
}

struct SliceRow: View {
    @Environment(Store.self) private var store
    var slice: Slice
    var before: Decimal?
    var tint: Color
    var yearAgo = false

    var body: some View {
        let category = store.db.category(slice.categoryID)
        HStack(spacing: 12) {
            if let category { IconBadge(icon: category.icon, color: category.color, size: 32) }
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(slice.name).lineLimit(1)
                    Text(slice.share.formatted(.percent.precision(.fractionLength(0)))).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if let before { Change(now: slice.amount, before: before, yearAgo: yearAgo, isShort: true) }
                    MoneyText(slice.amount, store.db.settings.baseCurrency)
                }
                ProgressView(value: min(slice.share, 1)).tint(category.map { Color.named($0.color) } ?? tint)
            }
        }
        .padding(.vertical, 2)
    }
}

struct YearView: View {
    @Environment(Store.self) private var store
    @State private var offset = 0

    var body: some View {
        let db = store.db, p = db.periods, base = db.settings.baseCurrency
        let year = p.neighbour(.year, of: p.interval(.year, containing: Date()), offset: offset)
        let s = db.yearSummary(ledgerID: nil, containing: year.start)
        List {
            Section {
                HStack {
                    Button("Earlier", systemImage: "chevron.left") { offset -= 1 }
                    Spacer()
                    Text(PeriodTitle.text(.year, year, db.settings)).font(.headline)
                    Spacer()
                    Button("Later", systemImage: "chevron.right") { offset += 1 }.disabled(offset >= 0)
                }
                .labelStyle(.iconOnly).buttonStyle(.borderless)
            }
            if s.count == 0 {
                EmptyNote(title: "No records this year", icon: "sparkles", text: "Your review fills in as you add records.")
            } else {
                Section {
                    LabeledContent("Spent") { MoneyText(s.totals.expense, base) }
                    LabeledContent("Income") { MoneyText(s.totals.income, base) }
                    LabeledContent("Balance left") { MoneyText(s.totals.balance, base) }
                    if s.totals.income > 0 {
                        LabeledContent("Savings rate", value: (s.totals.balance / s.totals.income).double.formatted(.percent.precision(.fractionLength(0))))
                    }
                }
                Section {
                    LabeledContent("Days with a record", value: "\(s.daysRecorded)")
                    if let month = s.busiestMonth { LabeledContent("Most expensive month", value: month.formatted(.dateTime.month(.wide))) }
                    if let payee = s.topPayee { LabeledContent("Top payee") { HStack { Text(payee.name); MoneyText(payee.amount, base) } } }
                }
                if let largest = db.transaction(s.largestExpense) { Section("Largest expense") { TransactionRow(t: largest, showsDate: true) } }
                Section("Where it went") { ForEach(s.topCategories) { SliceRow(slice: $0, before: nil, tint: .expense) } }
            }
        }
        .navigationTitle("Year in review")
        .navigationBarTitleDisplayMode(.inline)
    }
}
