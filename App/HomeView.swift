import IRichCore
import SwiftUI

extension CardBoard {
    /// The cards the user adds to the Records page, below the page's own.
    static let records = CardBoard("cards.records", groups: [.everyday, .spending, .assets], standard: [])
}

struct HomeView: View {
    @Environment(Store.self) private var store
    @State private var offset = 0
    @State private var openedAccount: UUID?
    @State private var customizing = false
    @State private var chosenDay: Date?
    @State private var searching = false
    @State private var pickingMonth = false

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
            // The budget is part of the month card, unless that card is hidden.
            let cards = layout.visibleCards.filter { $0 != .budget || !layout.shows(.summary) && store.db.monthBudget(month) != nil }
            RecordList(transactions: shown(list)) {
                if !layout.shows(.summary) { Section { monthBar }.listRowBackground(Color.cardRow) }
                ForEach(cards) { card in
                    if card == .summary {
                        Section { VStack(spacing: 12) { monthBar; MonthSummary(month: month, showsBudget: layout.shows(.budget)) }.foregroundStyle(.white) }
                            .listRowBackground(HeroFill())
                    } else {
                        Section { self.card(card, month) }.listRowBackground(Color.cardRow)
                    }
                }
                CardRows(board: .records)
                Section {
                    AddCardButton(board: .records).font(.footnote.weight(.medium)).buttonStyle(.borderless).frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                }
                if list.isEmpty {
                    Section {
                        EmptyNote(title: "No records this month", icon: "tray", text: "Tap + to add your first expense, income or transfer.")
                    }
                    .listRowBackground(Color.cardRow)
                }
            }
            .cardBoard(.records)
            .onChange(of: offset) { _, _ in chosenDay = nil }
            .navigationTitle(store.db.ledger(ledgerID)?.name ?? String(localized: "Records"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { ledgerMenu }
                // The ledger's name is already on its button.
                ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1).accessibilityHidden(true) }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button(calendarMode ? "Hide calendar" : "Show calendar", systemImage: "calendar") {
                        layout.animate { layout.show(.calendar, !calendarMode) }
                        chosenDay = nil
                    }
                    Button("Search", systemImage: "magnifyingglass") { searching = true }
                }
            }
            .navigationDestination(isPresented: $searching) { SearchView() }
            .navigationDestination(item: $openedAccount) { AccountDetail(id: $0) }
            .sheet(isPresented: $pickingMonth) { MonthPicker(offset: $offset) }
            .sheet(isPresented: $customizing) {
                NavigationStack {
                    LayoutView().navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { customizing = false } } }
                }
            }
        }
    }

    private var monthBar: some View {
        PeriodBar(step: { by in Layout.shared.animate { offset += by } }) {
            Button { pickingMonth = true } label: {
                HStack(spacing: 5) {
                    Text(PeriodTitle.text(.month, month, store.db.settings)).contentTransition(.numericText(value: Double(offset)))
                    Image(systemName: "chevron.down").font(.caption2.bold()).opacity(0.8)
                }
                .frame(minHeight: 34).contentShape(Rectangle())
            }
            .accessibilityIdentifier("month")
        }
        .foregroundStyle(Layout.shared.shows(.summary) ? Color.white : Color.primary)
        .sensoryFeedback(.selection, trigger: offset)
    }

    private func shown(_ list: [Transaction]) -> [Transaction] {
        guard Layout.shared.shows(.calendar) || Layout.shared.shows(.trend), let chosenDay else { return list }
        return list.filter { Calendar.current.isDate($0.date, inSameDayAs: chosenDay) }
    }

    @ViewBuilder private func card(_ card: HomeCard, _ month: DateInterval) -> some View {
        switch card {
        case .summary: EmptyView()
        case .budget: BudgetCard(month: month)
        case .trend: DailyCard(month: month, chosen: $chosenDay)
        case .calendar: MonthCalendar(month: month, chosen: $chosenDay)
        case .quickAdd: QuickAddCard()
        case .accounts: AccountsCard { openedAccount = $0 }
        case .categories: TopCategoriesCard(month: month)
        }
    }

    private var ledgerMenu: some View {
        Menu {
            Picker("Ledger", selection: Binding(get: { ledgerID }, set: { id in store.change { $0.settings.defaultLedgerID = id } })) {
                ForEach(store.db.ledgers.filter { !$0.archived }) { IconLabel($0.name, $0.icon).tag($0.id) }
            }
            Divider()
            Button("Customise this page", systemImage: "rectangle.3.group") { customizing = true }
        } label: {
            HStack(spacing: 6) {
                IconImage(icon: store.db.ledger(ledgerID)?.icon ?? "book.closed").frame(maxWidth: 22, maxHeight: 22)
                Text(store.db.ledger(ledgerID)?.name ?? "").fontWeight(.semibold).lineLimit(1).frame(maxWidth: 150)
                Image(systemName: "chevron.down").font(.caption2.bold())
            }
            .fixedSize()
            .padding(.horizontal, 4)
        }
        .accessibilityLabel("Switch ledger")
    }
}

extension Store {
    /// Records a template as something that happened now.
    func use(_ template: Template) {
        var t = template.transaction
        t.id = UUID()
        t.date = Date()
        // Without an amount, or when the user wants to look first, the filled-in record opens instead.
        if t.amount == 0 || template.asksFirst == true || !db.canPost(t) { pendingLink = .draft(t) } else { change(undo: String(localized: "Recorded \(template.name)")) { $0.save(t) } }
    }
}

struct TemplateMenu: View {
    @Environment(Store.self) private var store
    var pick: (Template) -> Void
    var body: some View {
        if !store.db.templates.isEmpty {
            Menu {
                ForEach(store.db.templates.sorted { $0.order < $1.order }) { template in
                    Button { pick(template) } label: { Text(verbatim: template.transaction.amount == 0 ? template.name : "\(template.name)  \(template.transaction.net.money(template.transaction.currency))") }
                }
            } label: { Label("Templates", systemImage: "bolt") }
        }
    }
}

/// The main figures of a month, drawn in white on the accent colour.
struct MonthSummary: View {
    @Environment(Store.self) private var store
    @AppStorage("hideAmounts") private var hidden = false
    var month: DateInterval
    var showsBudget: Bool

    var body: some View {
        let db = store.db, base = db.settings.baseCurrency
        let totals = db.totals(ledgerID: db.settings.defaultLedgerID, in: month)
        let budget = showsBudget ? db.monthBudget(month) : nil
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 2) {
                        Text("Spent").font(.subheadline)
                        Button { hidden.toggle() } label: {
                            Image(systemName: hidden ? "eye.slash" : "eye").font(.footnote).frame(width: 34, height: 28).contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(hidden ? "Show amounts" : "Hide amounts")
                    }
                    .opacity(0.9)
                    MoneyText(totals.expense, base).font(.system(size: 36, weight: .bold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.5)
                }
                Spacer(minLength: 12)
                if let budget { Ring(fraction: budget.fraction, color: .white, size: 60).accessibilityLabel("Budget used") }
            }
            HStack(alignment: .top) {
                Figure("Income", totals.income, base).frame(maxWidth: .infinity, alignment: .leading)
                Figure("Balance left", totals.balance, base).frame(maxWidth: .infinity, alignment: .leading)
                if let budget {
                    if budget.remaining < 0 { Figure("Over budget", -budget.remaining, base).frame(maxWidth: .infinity, alignment: .leading) }
                    else { Figure("Budget left", budget.remaining, base).frame(maxWidth: .infinity, alignment: .leading) }
                }
            }
            if let daily = budget?.perDay() {
                HStack(spacing: 4) { MoneyText(daily, base).fontWeight(.semibold); Text("a day keeps you on budget") }.font(.caption)
            }
        }
        .padding(.bottom, 4)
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
    /// Off when the list is sorted by something other than its date.
    var byDay = true
    @ViewBuilder var header: Header
    @State private var selection = Set<UUID>()
    @State private var mode = EditMode.inactive
    @State private var opened: Transaction?
    @State private var refunding: Transaction?
    @State private var claiming: Transaction?
    @State private var batch = false
    /// Days whose records are tucked away.
    @State private var folded = Set<Date>()
    @State private var editing: EntryRequest?

    init(transactions: [Transaction], byDay: Bool = true, @ViewBuilder header: () -> Header) {
        self.transactions = transactions
        self.byDay = byDay
        self.header = header()
    }

    var body: some View {
        List(selection: $selection) {
            header
            if byDay {
                ForEach(store.db.dayGroups(transactions)) { group in
                    Section {
                        if !folded.contains(group.id) { ForEach(group.items) { row($0) } }
                    } header: {
                        Button { Layout.shared.animate { if folded.remove(group.id) == nil { folded.insert(group.id) } } } label: {
                            DayHeader(day: group.id, totals: group.totals, isFolded: folded.contains(group.id))
                        }
                        .buttonStyle(.plain)
                    }
                    .listRowBackground(Color.cardRow)
                }
            } else {
                Section { ForEach(transactions) { row($0, showsDate: true) } }.listRowBackground(Color.cardRow)
            }
        }
        .listLook()
        .animation(Layout.shared.motion, value: transactions.count)
        .environment(\.editMode, $mode)
        .safeAreaInset(edge: .top) { if mode == .active { selectionBar } }
        .safeAreaInset(edge: .bottom) {
            if mode == .active {
                ActionBar {
                    Button("Done") { mode = .inactive; selection = [] }
                    Spacer()
                    Button("Change \(selection.count)") { batch = true }.disabled(selection.isEmpty)
                    Spacer()
                    Button("Delete", role: .destructive) {
                        let ids = selection
                        store.change(undo: ids.count == 1 ? String(localized: "Record deleted") : String(localized: "Deleted \(ids.count) records")) { $0.delete(ids) }
                        selection = []
                        mode = .inactive
                    }
                    .foregroundStyle(selection.isEmpty ? Color.secondary : .red)
                    .disabled(selection.isEmpty)
                }
            }
        }
        .sheet(item: $opened) { TransactionDetail(id: $0.id) }
        .sheet(item: $refunding) { RefundSheet(expense: $0) }
        .sheet(item: $claiming) { ClaimSheet(expense: $0) }
        .sheet(item: $editing) { EntryView(request: $0) }
        .sheet(isPresented: $batch) {
            BatchSheet(ids: selection) { selection = []; mode = .inactive }
        }
    }

    /// How many are chosen and what they add up to.
    private var selectionBar: some View {
        let totals = store.db.totals(store.db.entries(ledgerID: nil).filter { selection.contains($0.transactionID) }), base = store.db.settings.baseCurrency
        return HStack(spacing: 10) {
            Text("\(selection.count) selected").font(.subheadline.weight(.medium))
            if totals.expense != 0 { MoneyText(-totals.expense, base).font(.subheadline) }
            if totals.income != 0 { MoneyText(totals.income, base, sign: true).font(.subheadline).foregroundStyle(Color.income) }
            Spacer()
            Button(selection.count == transactions.count ? "Select none" : "Select all") {
                selection = selection.count == transactions.count ? [] : Set(transactions.map(\.id))
            }
            .font(.subheadline)
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .padding(.horizontal, 16).padding(.vertical, 10)
        .glassEffect(.regular, in: .capsule)
        .padding(.horizontal)
    }

    private func delete(_ t: Transaction) { store.change(undo: String(localized: "Record deleted")) { $0.delete([t.id]) } }

    private func row(_ t: Transaction, showsDate: Bool = false) -> some View {
        Group {
            // While selecting, a button would take the tap that should choose the row.
            if mode == .active { TransactionRow(t: t, showsDate: showsDate).contentShape(.rect) } else {
                Button { opened = t } label: { TransactionRow(t: t, showsDate: showsDate) }.buttonStyle(.plain)
            }
        }
            .tag(t.id)
            .listRowInsets(.vertical, Layout.shared.density.inset)
            .swipeActions(edge: .trailing) {
                Button("Delete", systemImage: "trash", role: .destructive) { delete(t) }
                if t.claim == .pending {
                    Button("Paid back", systemImage: "person.badge.clock") { claiming = t }.tint(.income)
                } else if t.kind == .expense {
                    Button("Refund", systemImage: "arrow.uturn.backward") { refunding = t }.tint(.gray)
                }
            }
            .swipeActions(edge: .leading) {
                if t.isEditable { Button("Edit", systemImage: "pencil") { editing = EntryRequest(transaction: t, isNew: false) }.tint(.blue) }
            }
            .contextMenu {
                if t.isEditable { Button("Edit", systemImage: "pencil") { editing = EntryRequest(transaction: t, isNew: false) } }
                if t.canBeRepeated {
                    Button("Record it again today", systemImage: "plus.square.on.square") { editing = EntryRequest(transaction: t.repeated(on: Date()), isNew: true) }
                    Button("Copy with the same date", systemImage: "doc.on.doc") { editing = EntryRequest(transaction: t.repeated(on: t.date), isNew: true) }
                }
                if t.claim == .pending {
                    Button("Mark as paid back", systemImage: "person.badge.clock") { claiming = t }
                } else if t.kind == .expense {
                    Button("Refund", systemImage: "arrow.uturn.backward") { refunding = t }
                }
                Button("Select several", systemImage: "checkmark.circle") { selection = [t.id]; mode = .active }
                Divider()
                Button("Delete", systemImage: "trash", role: .destructive) { delete(t) }
            }
    }
}

extension Transaction {
    /// Repayments and paid-back claims depend on each other, so they are deleted rather than edited.
    var isEditable: Bool { claim != .settled && claimOf == nil }
    var canBeRepeated: Bool { refundOf == nil && claimOf == nil }

    /// A fresh copy, without the links to whatever made the first one.
    func repeated(on date: Date) -> Transaction {
        var copy = self
        copy.id = UUID()
        copy.date = date
        copy.source = nil; copy.sourceID = nil; copy.sourceIndex = nil; copy.splitID = nil
        copy.accountAmount = nil; copy.claim = .none; copy.photos = []
        return copy
    }
}

struct DayHeader: View {
    @Environment(Store.self) private var store
    var day: Date
    var totals: Totals
    var isFolded = false

    var body: some View {
        let currency = store.db.settings.baseCurrency
        HStack {
            Group {
                if Calendar.current.isDateInToday(day) { Text("Today") } else if Calendar.current.isDateInYesterday(day) { Text("Yesterday") } else { Text(day.formatted(.dateTime.weekday(.wide))) }
            }
            .fontWeight(.semibold).foregroundStyle(Color.primary)
            Text(day.formatted(.dateTime.day().month()))
            Spacer()
            if totals.income != 0 { MoneyText(totals.income, currency, sign: true) }
            if totals.expense != 0 { MoneyText(-totals.expense, currency) }
            Image(systemName: "chevron.down").font(.caption2.bold()).rotationEffect(.degrees(isFolded ? -90 : 0)).foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
        .font(.footnote)
        .textCase(nil)
    }
}

struct SearchView: View {
    @Environment(Store.self) private var store
    @State var filter = SearchFilter()
    @State private var showFilters = false
    @AppStorage("keepFilters") private var keepsFilters = false
    @AppStorage("lastFilters") private var lastFilters = Data()

    private var isFiltered: Bool {
        var plain = filter
        plain.text = ""
        return plain != SearchFilter()
    }

    var body: some View {
        let results = filter == SearchFilter() ? [] : store.db.search(filter)
        RecordList(transactions: results, byDay: filter.order.isByDate) {
            Section {
                if filter == SearchFilter() {
                    EmptyNote(title: "Search your records", icon: "magnifyingglass", text: "Look for a note, payee, tag, category, account or amount, or use the filters.")
                } else {
                    let ids = Set(results.map(\.id))
                    let totals = store.db.totals(store.db.entries(ledgerID: nil).filter { ids.contains($0.transactionID) })
                    LabeledContent(recordCount(results.count)) {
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
        .onAppear {
            if keepsFilters, filter == SearchFilter(), let last = try? JSONDecoder().decode(SearchFilter.self, from: lastFilters) { filter = last }
        }
        .onChange(of: filter) { _, new in
            guard keepsFilters else { return }
            var plain = new
            plain.text = ""
            lastFilters = (try? JSONEncoder().encode(plain)) ?? Data()
        }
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
                    if filter.kind != .transfer { Toggle("Without a category", isOn: $filter.noCategory) }
                    Toggle("Without an account", isOn: $filter.noAccount)
                }
                Section {
                    NavigationLink { TagChooser(selection: $filter.tags) } label: {
                        LabeledContent("Tags", value: filter.tags.isEmpty ? String(localized: "Any") : filter.tags.sorted().map { "#\($0)" }.joined(separator: " "))
                    }
                    if filter.tags.count > 1 {
                        Picker("Match", selection: $filter.needsEveryTag) { Text("Any of these tags").tag(false); Text("All of these tags").tag(true) }
                    }
                    Picker("Payee", selection: $filter.payee) {
                        Text("Any").tag(String?.none)
                        ForEach(store.db.allPayees, id: \.self) { Text($0).tag(Optional($0)) }
                    }
                    .pickerStyle(.navigationLink)
                    Picker("Claim", selection: $filter.claim) {
                        Text("Any").tag(ClaimState?.none)
                        Text("To claim").tag(Optional(ClaimState.pending)); Text("Paid back").tag(Optional(ClaimState.settled)); Text("Not claimed").tag(Optional(ClaimState.none))
                    }
                    Picker("Currency", selection: $filter.currency) {
                        Text("Any").tag(String?.none)
                        ForEach(Set(store.db.transactions.map(\.currency)).sorted(), id: \.self) { Text($0).tag(Optional($0)) }
                    }
                    Toggle("With photos", isOn: $filter.hasPhotos)
                    Toggle("With a discount", isOn: $filter.hasDiscount)
                    Toggle("Excluded from totals or budgets", isOn: $filter.isExcluded)
                }
                Section {
                    OptionalAmountField(title: "Minimum amount", value: $filter.minAmount)
                    OptionalAmountField(title: "Maximum amount", value: $filter.maxAmount)
                }
                Picker("Sort by", selection: $filter.order) {
                    Text("Newest first").tag(RecordOrder.newest); Text("Oldest first").tag(RecordOrder.oldest)
                    Text("Largest first").tag(RecordOrder.largest); Text("Smallest first").tag(RecordOrder.smallest)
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
    @State private var change = BatchChange()
    @State private var note = ""
    @State private var payee = ""
    @State private var tag = ""

    private var chosen: [Transaction] { store.db.transactions.filter { ids.contains($0.id) } }

    var body: some View {
        let kinds = Set(chosen.map(\.kind)), tags = Set(chosen.flatMap(\.tags)).sorted()
        NavigationStack {
            Form {
                Section {
                    Picker("Ledger", selection: $change.ledgerID) {
                        Text("Keep").tag(UUID?.none)
                        ForEach(store.db.ledgers.filter { !$0.archived }) { Text($0.name).tag(Optional($0.id)) }
                    }
                    if kinds != [.transfer] { AccountPicker(title: "Account", selection: $change.accountID, none: "Keep") }
                    if kinds == [.expense] { CategoryPicker(kind: .expense, selection: $change.categoryID, none: "Keep") }
                    if kinds == [.income] { CategoryPicker(kind: .income, selection: $change.categoryID, none: "Keep") }
                    Picker("Currency", selection: $change.currency) {
                        Text("Keep").tag(String?.none)
                        ForEach(([store.db.settings.baseCurrency] + store.db.settings.rates.keys.sorted()).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }, id: \.self) { Text($0).tag(Optional($0)) }
                    }
                    Toggle("Move to another day", isOn: Binding(get: { change.day != nil }, set: { change.day = $0 ? Calendar.current.startOfDay(for: chosen.first?.date ?? Date()) : nil }))
                    if change.day != nil { DatePicker("Day", selection: Binding(get: { change.day ?? Date() }, set: { change.day = $0 }), displayedComponents: .date) }
                } footer: {
                    Text("Account changes skip transfers. Category can be changed when every record is the same type. A new currency keeps the number and only changes what it is counted in.")
                }
                Section {
                    TextField("Note", text: $note)
                    if !note.isEmpty { Picker("Note", selection: $change.addsToNote) { Text("Replace").tag(false); Text("Add to the end").tag(true) }.pickerStyle(.segmented) }
                    TextField("Payee", text: $payee)
                    TextField("Add a tag", text: $tag)
                    Suggestions(options: store.db.offeredTags, text: tag) { tag = $0 }
                    if !tags.isEmpty {
                        Picker("Remove a tag", selection: $change.removeTag) {
                            Text("None").tag(String?.none)
                            ForEach(tags, id: \.self) { Text("#\($0)").tag(Optional($0)) }
                        }
                    }
                }
                Section {
                    if kinds.contains(.expense) { choice("To claim", $change.toClaim) }
                    choice("Exclude from budget", $change.excludeFromBudget)
                    choice("Exclude from income/expense", $change.excludeFromStats)
                } footer: { Text("Refunds, claim payments and claims already paid back stay as they are.") }
            }
            .navigationTitle(ids.count == 1 ? "Change 1 record" : "Change \(ids.count) records")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save) }
            }
        }
    }

    private func choice(_ title: LocalizedStringKey, _ value: Binding<Bool?>) -> some View {
        Picker(title, selection: value) { Text("Keep").tag(Bool?.none); Text("Yes").tag(Optional(true)); Text("No").tag(Optional(false)) }
    }

    private func save() {
        var final = change
        final.note = note.isEmpty ? nil : note
        final.payee = payee.isEmpty ? nil : payee
        let newTag = tag.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        final.addTag = newTag.isEmpty ? nil : newTag
        if final != BatchChange() { store.change(undo: ids.count == 1 ? String(localized: "Changed 1 record") : String(localized: "Changed \(ids.count) records")) { $0.apply(final, to: ids) } }
        dismiss()
        done()
    }
}
