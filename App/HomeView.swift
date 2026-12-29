import IRichCore
import SwiftUI

struct HomeView: View {
    @Environment(Store.self) private var store
    var add: (TransactionKind) -> Void
    var smart: () -> Void
    var zoom: Namespace.ID
    @State private var offset = 0
    @State private var openedAccount: UUID?
    @State private var customizing = false
    @State private var chosenDay: Date?
    @State private var searching = false

    private var ledgerID: UUID { store.db.settings.defaultLedgerID }
    private var month: DateInterval {
        let p = store.db.periods
        return p.neighbour(.month, of: p.interval(.month, containing: Date()), offset: offset)
    }

    var body: some View {
        NavigationStack {
            let month = self.month, layout = Layout.shared, calendarMode = layout.shows(.calendar)
            let list = store.db.transactions
                .filter { $0.ledgerID == ledgerID && $0.date >= month.start && $0.date < month.end }
                .sorted { $0.date > $1.date }
            RecordList(transactions: shown(list)) {
                Section {
                    MonthBar(month: month, offset: $offset).listRowSeparator(.hidden)
                    ForEach(layout.visibleCards) { card($0, month) }
                }
                if list.isEmpty {
                    Section {
                        EmptyNote(title: "No records this month", icon: "tray", text: "Tap + to add your first expense, income or transfer.")
                    }
                }
            }
            .onChange(of: offset) { _, _ in chosenDay = nil }
            .navigationTitle(store.db.ledger(ledgerID)?.name ?? String(localized: "Records"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { ledgerMenu }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button(calendarMode ? "Hide calendar" : "Show calendar", systemImage: "calendar") {
                        layout.animate { layout.show(.calendar, !calendarMode) }
                        chosenDay = nil
                    }
                    Button("Search", systemImage: "magnifyingglass") { searching = true }
                }
            }
            .safeAreaInset(edge: .bottom) { addBar }
            .navigationDestination(isPresented: $searching) { SearchView() }
            .navigationDestination(item: $openedAccount) { AccountDetail(id: $0) }
            .sheet(isPresented: $customizing) {
                NavigationStack {
                    LayoutView().navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { customizing = false } } }
                }
            }
        }
    }

    private func shown(_ list: [Transaction]) -> [Transaction] {
        guard Layout.shared.shows(.calendar), let chosenDay else { return list }
        return list.filter { Calendar.current.isDate($0.date, inSameDayAs: chosenDay) }
    }

    @ViewBuilder private func card(_ card: HomeCard, _ month: DateInterval) -> some View {
        switch card {
        case .summary: MonthSummary(month: month)
        case .budget: BudgetCard(month: month)
        case .calendar: MonthCalendar(month: month, chosen: $chosenDay)
        case .quickAdd: QuickAddCard()
        case .accounts: AccountsCard { openedAccount = $0 }
        case .categories: TopCategoriesCard(month: month)
        }
    }

    private var ledgerMenu: some View {
        Menu {
            Picker("Ledger", selection: Binding(get: { ledgerID }, set: { id in store.change { $0.settings.defaultLedgerID = id } })) {
                ForEach(store.db.ledgers.filter { !$0.archived }) { Label($0.name, systemImage: $0.icon).tag($0.id) }
            }
            Divider()
            Button("Customise this page", systemImage: "rectangle.3.group") { customizing = true }
        } label: { Label("Switch ledger", systemImage: store.db.ledger(ledgerID)?.icon ?? "book.closed") }
    }

    private var addBar: some View {
        HStack(spacing: 12) {
            Spacer()
            TemplateMenu()
            Button("Smart entry", systemImage: "wand.and.stars", action: smart)
                .labelStyle(.iconOnly).font(.title3)
                .frame(width: 48, height: 48).glassEffect(.regular.interactive(), in: .circle)
            Button("Add record", systemImage: "plus") { add(.expense) }
                .labelStyle(.iconOnly).font(.title2.bold()).foregroundStyle(.white)
                .frame(width: 60, height: 60).glassEffect(.regular.tint(Layout.shared.accentColor).interactive(), in: .circle)
                .matchedTransitionSource(id: "add", in: zoom)
        }
        .padding(.horizontal).padding(.bottom, 10)
    }
}

extension Store {
    /// Records a template as something that happened now.
    func use(_ template: Template) {
        var t = template.transaction
        t.id = UUID()
        t.date = Date()
        change { $0.save(t) }
    }
}

struct TemplateMenu: View {
    @Environment(Store.self) private var store
    var body: some View {
        if !store.db.templates.isEmpty {
            Menu {
                ForEach(store.db.templates.sorted { $0.order < $1.order }) { template in
                    Button { store.use(template) } label: { Text("\(template.name)  \(template.transaction.net.money(template.transaction.currency))") }
                }
            } label: {
                Image(systemName: "bolt.fill").font(.title3).frame(width: 48, height: 48).glassEffect(.regular.interactive(), in: .circle)
            }
            .accessibilityLabel("Templates")
        }
    }
}

/// Steps through the months, with the arrows or a sideways swipe.
struct MonthBar: View {
    @Environment(Store.self) private var store
    var month: DateInterval
    @Binding var offset: Int

    var body: some View {
        HStack {
            Button("Previous month", systemImage: "chevron.left") { go(offset - 1) }
            Spacer()
            Button { go(0) } label: {
                Text(PeriodTitle.text(.month, month, store.db.settings)).font(.headline).contentTransition(.numericText(value: Double(offset)))
            }
            .foregroundStyle(.primary)
            Spacer()
            Button("Next month", systemImage: "chevron.right") { go(offset + 1) }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { drag in
            guard abs(drag.translation.width) > 2 * abs(drag.translation.height) else { return }
            go(offset + (drag.translation.width < 0 ? 1 : -1))
        })
        .sensoryFeedback(.selection, trigger: offset)
    }

    private func go(_ to: Int) { Layout.shared.animate { offset = to } }
}

struct MonthSummary: View {
    @Environment(Store.self) private var store
    var month: DateInterval

    var body: some View {
        let db = store.db, base = db.settings.baseCurrency
        let totals = db.totals(ledgerID: db.settings.defaultLedgerID, in: month)
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Spent").font(.subheadline).foregroundStyle(.secondary)
                MoneyText(totals.expense, base).font(.system(.largeTitle, design: .rounded).weight(.semibold))
            }
            HStack(spacing: 28) {
                figure("Income", totals.income, base)
                figure("Balance left", totals.balance, base)
            }
        }
        .padding(.vertical, 6)
    }

    private func figure(_ title: LocalizedStringKey, _ value: Decimal, _ currency: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            MoneyText(value, currency).font(.headline)
        }
    }
}

struct BudgetBar: View {
    var status: BudgetStatus
    var currency: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ProgressView(value: min(max(status.fraction, 0), 1)).tint(status.remaining < 0 ? .red : Layout.shared.accentColor)
            HStack(spacing: 4) {
                if status.remaining < 0 {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    MoneyText(-status.remaining, currency)
                    Text("over budget")
                } else {
                    MoneyText(status.remaining, currency)
                    Text("left of")
                    MoneyText(status.limit, currency)
                }
            }
            .font(.caption).foregroundStyle(.secondary)
        }
    }
}

enum PeriodTitle {
    static func text(_ unit: PeriodUnit, _ interval: DateInterval, _ settings: Settings) -> String {
        let last = interval.end.addingTimeInterval(-1)
        switch unit {
        case .day: return interval.start.formatted(date: .abbreviated, time: .omitted)
        case .month where settings.monthStartDay == 1: return interval.start.formatted(.dateTime.month(.wide).year())
        case .year where settings.monthStartDay == 1: return interval.start.formatted(.dateTime.year())
        default: return "\(interval.start.formatted(.dateTime.day().month().year())) – \(last.formatted(.dateTime.day().month()))"
        }
    }
}

struct MonthCalendar: View {
    @Environment(Store.self) private var store
    @AppStorage("hideAmounts") private var hidden = false
    var month: DateInterval
    @Binding var chosen: Date?

    var body: some View {
        let db = store.db, p = db.periods, c = p.calendar
        let points = db.trend(db.entries(ledgerID: db.settings.defaultLedgerID, in: month), in: month, by: .day)
        let lead = (c.component(.weekday, from: month.start) - c.firstWeekday + 7) % 7
        let symbols = (0..<7).map { c.veryShortStandaloneWeekdaySymbols[($0 + c.firstWeekday - 1) % 7] }
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 6) {
            ForEach(0..<7, id: \.self) { Text(symbols[$0]).font(.caption2).foregroundStyle(.secondary) }
            ForEach(0..<lead, id: \.self) { i in Color.clear.frame(height: 1).id("lead\(i)") }
            ForEach(points) { point in
                let isChosen = chosen.map { c.isDate($0, inSameDayAs: point.date) } ?? false
                Button { Layout.shared.animate { chosen = isChosen ? nil : point.date } } label: {
                    VStack(spacing: 1) {
                        Text("\(c.component(.day, from: point.date))").font(.callout).fontWeight(c.isDateInToday(point.date) ? .bold : .regular)
                        Text(short(point.expense)).foregroundStyle(Color.primary)
                        Text(short(point.income)).foregroundStyle(Color.income)
                    }
                    .font(.system(size: 9)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(isChosen ? Layout.shared.accentColor.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(point.date.formatted(date: .abbreviated, time: .omitted)), spent \(short(point.expense)), income \(short(point.income))")
            }
        }
        .padding(.vertical, 4)
    }

    private func short(_ value: Decimal) -> String {
        value == 0 ? " " : hidden ? "•••" : value.double.formatted(.number.notation(.compactName).precision(.fractionLength(0...1)))
    }
}

/// Transactions grouped by day, with swipe actions and multi-select.
struct RecordList<Header: View>: View {
    @Environment(Store.self) private var store
    var transactions: [Transaction]
    @ViewBuilder var header: Header
    @State private var selection = Set<UUID>()
    @State private var mode = EditMode.inactive
    @State private var opened: Transaction?
    @State private var refunding: Transaction?
    @State private var claiming: Transaction?
    @State private var batch = false

    init(transactions: [Transaction], @ViewBuilder header: () -> Header) {
        self.transactions = transactions
        self.header = header()
    }

    var body: some View {
        List(selection: $selection) {
            header
            ForEach(store.db.dayGroups(transactions)) { group in
                Section {
                    ForEach(group.items) { row($0) }
                } header: { DayHeader(day: group.id, totals: group.totals) }
            }
        }
        .listLook()
        .animation(Layout.shared.motion, value: transactions.count)
        .environment(\.editMode, $mode)
        .toolbar {
            if mode == .active {
                ToolbarItemGroup(placement: .bottomBar) {
                    Button("Done") { mode = .inactive; selection = [] }
                    Spacer()
                    Button("Change \(selection.count)") { batch = true }.disabled(selection.isEmpty)
                    Spacer()
                    Button("Delete", role: .destructive) {
                        let ids = selection
                        store.change { $0.delete(ids) }
                        selection = []
                        mode = .inactive
                    }
                    .disabled(selection.isEmpty)
                }
            }
        }
        .sheet(item: $opened) { TransactionDetail(id: $0.id) }
        .sheet(item: $refunding) { RefundSheet(expense: $0) }
        .sheet(item: $claiming) { ClaimSheet(expense: $0) }
        .sheet(isPresented: $batch) {
            BatchSheet(ids: selection) { selection = []; mode = .inactive }
        }
    }

    private func row(_ t: Transaction) -> some View {
        Button { opened = t } label: { TransactionRow(t: t) }
            .buttonStyle(.plain)
            .tag(t.id)
            .swipeActions(edge: .trailing) {
                Button("Delete", systemImage: "trash", role: .destructive) { store.change { $0.delete([t.id]) } }
                if t.claim == .pending {
                    Button("Paid back", systemImage: "person.badge.clock") { claiming = t }.tint(.income)
                } else if t.kind == .expense {
                    Button("Refund", systemImage: "arrow.uturn.backward") { refunding = t }.tint(.gray)
                }
            }
            .contextMenu { Button("Select several", systemImage: "checkmark.circle") { selection = [t.id]; mode = .active } }
    }
}

struct DayHeader: View {
    @Environment(Store.self) private var store
    var day: Date
    var totals: Totals

    var body: some View {
        let currency = store.db.settings.baseCurrency
        HStack {
            Text(day.formatted(.dateTime.weekday(.wide).day().month()))
            Spacer()
            if totals.income != 0 { MoneyText(totals.income, currency, sign: true) }
            if totals.expense != 0 { MoneyText(-totals.expense, currency) }
        }
        .font(.footnote)
        .textCase(nil)
    }
}

struct SearchView: View {
    @Environment(Store.self) private var store
    @State var filter = SearchFilter()
    @State private var showFilters = false

    private var isFiltered: Bool {
        var plain = filter
        plain.text = ""
        return plain != SearchFilter()
    }

    var body: some View {
        let results = filter == SearchFilter() ? [] : store.db.search(filter)
        RecordList(transactions: results) {
            Section {
                if filter == SearchFilter() {
                    EmptyNote(title: "Search your records", icon: "magnifyingglass", text: "Look for a note, payee, tag, category, account or amount, or use the filters.")
                } else {
                    let ids = Set(results.map(\.id))
                    let totals = store.db.totals(store.db.entries(ledgerID: nil).filter { ids.contains($0.transactionID) })
                    LabeledContent("\(results.count) records") {
                        HStack { MoneyText(totals.income, store.db.settings.baseCurrency, sign: true); MoneyText(-totals.expense, store.db.settings.baseCurrency) }
                    }
                }
            }
        }
        .searchable(text: $filter.text, placement: .navigationBarDrawer(displayMode: .always))
        .navigationTitle("Search")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Filters", systemImage: isFiltered ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle") { showFilters = true }
        }
        .sheet(isPresented: $showFilters) { FilterSheet(filter: $filter) }
    }
}

struct FilterSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Binding var filter: SearchFilter

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Type", selection: $filter.kind) {
                        Text("Any").tag(TransactionKind?.none)
                        ForEach(TransactionKind.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                    }
                    Picker("Ledger", selection: $filter.ledgerID) {
                        Text("Any").tag(UUID?.none)
                        ForEach(store.db.ledgers) { Text($0.name).tag(Optional($0.id)) }
                    }
                    AccountPicker(title: "Account", selection: $filter.accountID, none: "Any")
                    if filter.kind != .transfer {
                        CategoryPicker(kind: filter.kind == .income ? .income : .expense, selection: $filter.categoryID, none: "Any")
                    }
                    Picker("Tag", selection: $filter.tag) {
                        Text("Any").tag(String?.none)
                        ForEach(store.db.allTags, id: \.self) { Text("#\($0)").tag(Optional($0)) }
                    }
                }
                Section {
                    OptionalAmountField(title: "Minimum amount", value: $filter.minAmount)
                    OptionalAmountField(title: "Maximum amount", value: $filter.maxAmount)
                }
                Section {
                    Toggle("Choose dates", isOn: Binding(get: { filter.interval != nil }, set: { on in
                        filter.interval = on ? store.db.periods.interval(.month, containing: Date()) : nil
                    }))
                    if filter.interval != nil { DateRangeRows(interval: Binding(get: { filter.interval! }, set: { filter.interval = $0 })) }
                }
                Button("Clear filters") { let text = filter.text; filter = SearchFilter(); filter.text = text }
            }
            .navigationTitle("Filters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

/// Picks whole days. The interval ends at the start of the day after the last one.
struct DateRangeRows: View {
    @Binding var interval: DateInterval
    private let c = Calendar.current

    var body: some View {
        DatePicker("From", selection: Binding(get: { interval.start }, set: { new in
            let start = c.startOfDay(for: new)
            interval = DateInterval(start: start, end: max(interval.end, c.date(byAdding: .day, value: 1, to: start)!))
        }), displayedComponents: .date)
        DatePicker("To", selection: Binding(get: { c.date(byAdding: .day, value: -1, to: interval.end)! }, set: { new in
            let end = c.date(byAdding: .day, value: 1, to: c.startOfDay(for: new))!
            interval = DateInterval(start: min(interval.start, c.startOfDay(for: new)), end: end)
        }), displayedComponents: .date)
    }
}

struct BatchSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    var ids: Set<UUID>
    var done: () -> Void
    @State private var ledger: UUID?
    @State private var account: UUID?
    @State private var category: UUID?
    @State private var tag = ""

    private var kinds: Set<TransactionKind> { Set(store.db.transactions.filter { ids.contains($0.id) }.map(\.kind)) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Ledger", selection: $ledger) {
                        Text("Keep").tag(UUID?.none)
                        ForEach(store.db.ledgers.filter { !$0.archived }) { Text($0.name).tag(Optional($0.id)) }
                    }
                    if !kinds.contains(.transfer) { AccountPicker(title: "Account", selection: $account, none: "Keep") }
                    if kinds == [.expense] { CategoryPicker(kind: .expense, selection: $category, none: "Keep") }
                    if kinds == [.income] { CategoryPicker(kind: .income, selection: $category, none: "Keep") }
                    TextField("Add a tag", text: $tag)
                } footer: {
                    Text("Account can be changed when no transfers are selected. Category can be changed when every record is the same type.")
                }
            }
            .navigationTitle("Change \(ids.count) records")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save) }
            }
        }
    }

    private func save() {
        let newTag = tag.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        store.change { db in
            db.batch(ids) { t in
                if let ledger { t.ledgerID = ledger }
                if let account, t.accountID != account { t.accountID = account; t.accountAmount = nil }
                if let category { t.categoryID = category }
                if !newTag.isEmpty, !t.tags.contains(newTag) { t.tags.append(newTag) }
            }
        }
        dismiss()
        done()
    }
}
