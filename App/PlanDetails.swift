import Charts
import IRichCore
import SwiftUI

/// One budget: where it stands, what is left for each day, and how earlier periods went.
struct BudgetDetail: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    var id: UUID
    @State private var editing: Budget?

    var body: some View {
        if let budget = store.db.budgets.first(where: { $0.id == id }) {
            let db = store.db, base = db.settings.baseCurrency
            let history = db.budgetHistory(budget, count: budget.period == .year ? 4 : 12), now = history[0]
            let entries = db.entries(ledgerID: budget.ledgerID, in: now.interval).filter { counts($0, budget) }
            List { Group {
                Section {
                    BudgetRow(budget: budget)
                    if let days = now.daysLeft() { LabeledContent("Days left", value: "\(days)") }
                    if let daily = now.perDay() { LabeledContent("You can spend each day") { MoneyText(daily, base) } }
                }
                Section("Earlier periods") {
                    Chart(history.reversed(), id: \.interval) { status in
                        BarMark(x: .value("Period", status.interval.start, unit: component(budget.period)), y: .value("Spent", status.spent.double))
                            .foregroundStyle(status.remaining < 0 ? Color.expense : Layout.shared.accentColor).cornerRadius(3)
                        if status.interval == now.interval {
                            RuleMark(y: .value("Limit", budget.amount.double)).foregroundStyle(.secondary).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        }
                    }
                    .chartYAxis { AxisMarks(format: FloatingPointFormatStyle<Double>.number.notation(.compactName)) }
                    .frame(height: 170)
                    .padding(.vertical, 6)
                    ForEach(history.dropFirst().filter { $0.spent != 0 }, id: \.interval) { status in
                        LabeledContent {
                            VStack(alignment: .trailing, spacing: 2) {
                                MoneyText(status.spent, base).foregroundStyle(Color.primary)
                                HStack(spacing: 3) {
                                    MoneyText(abs(status.remaining), base)
                                    Text(status.remaining < 0 ? "over budget" : "left")
                                }
                                .font(.caption).foregroundStyle(status.remaining < 0 ? Color.expense : .secondary)
                            }
                        } label: { Text(PeriodTitle.text(budget.period, status.interval, db.settings)) }
                    }
                }
                let parts = db.slices(entries, income: false, by: budget.categoryID == nil ? .category : .subcategory)
                if !parts.isEmpty {
                    Section("Where it went") {
                        ForEach(parts) { slice in
                            NavigationLink { SliceRecords(slice: slice, entries: entries, income: false, key: budget.categoryID == nil ? .category : .subcategory) } label: { SliceRow(slice: slice, before: nil, tint: .expense) }
                        }
                    }
                }
                Section {
                    Button("Delete budget", role: .destructive) {
                        store.change(undo: String(localized: "Budget deleted")) { $0.budgets.removeAll { $0.id == id } }
                        dismiss()
                    }
                }
            }.listRowBackground(Color.cardRow) }
            .listLook()
            .navigationTitle(budget.categoryID == nil ? String(localized: "All categories") : db.categoryPath(budget.categoryID))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Edit") { editing = budget } }
            .sheet(item: $editing) { BudgetEditor(budget: $0) }
        } else { Color.clear.onAppear { dismiss() } }
    }

    private func component(_ unit: PeriodUnit) -> Calendar.Component { unit == .week ? .weekOfYear : unit == .year ? .year : .month }

    private func counts(_ entry: StatEntry, _ budget: Budget) -> Bool {
        guard !entry.isIncome, entry.countsInBudget else { return false }
        guard let id = budget.categoryID else { return true }
        return entry.categoryID == id || store.db.category(entry.categoryID)?.parentID == id
    }
}

/// One repeating record: what comes next and what it has recorded so far.
struct RecurringDetail: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    var id: UUID
    @State private var editing: Recurring?

    var body: some View {
        if let rule = store.db.recurring.first(where: { $0.id == id }) {
            let db = store.db, p = db.periods
            let made = db.transactions.filter { $0.source == .recurring && $0.sourceID == id }.sorted { $0.date > $1.date }
            let isOpen = !rule.isFinished(p) && db.canPost(rule.template)
            RecordList(transactions: made) {
                Section {
                    TransactionRow(t: rule.template)
                    LabeledContent("Repeats") { Text(rule.repeats) }
                    if isOpen, !rule.paused { LabeledContent("Next", value: rule.date(at: rule.nextIndex, p).formatted(date: .long, time: .shortened)) }
                    LabeledContent("Recorded so far") { made.count == 1 ? Text("1 time") : Text("\(made.count) times") }
                    if !made.isEmpty { LabeledContent("Total") { MoneyText(made.reduce(0) { $0 + $1.net }, rule.template.currency) } }
                }
                Section {
                    if isOpen {
                        Button("Record the next one now", systemImage: "checkmark.circle") { store.change(undo: String(localized: "Recorded \(rule.name)")) { $0.postNow(id) } }
                        Button("Skip the next one", systemImage: "forward") { store.change(undo: String(localized: "Skipped one")) { $0.skipNext(id) } }
                    }
                    Button(rule.paused ? "Start again" : "Pause", systemImage: rule.paused ? "play" : "pause") { toggle(rule) }
                    Button("Delete", systemImage: "trash", role: .destructive) {
                        store.change(undo: String(localized: "Deleted \(rule.name)")) { $0.recurring.removeAll { $0.id == id } }
                        dismiss()
                    }
                } footer: { Text("Deleting stops it. Records it already made stay.") }
            }
            .navigationTitle(rule.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .primaryAction) { Button("Edit") { editing = rule } } }
            .sheet(item: $editing) { RecurringEditor(rule: $0) }
        } else { Color.clear.onAppear { dismiss() } }
    }

    private func toggle(_ rule: Recurring) {
        let p = store.db.periods
        store.change { db in
            guard let i = db.recurring.firstIndex(where: { $0.id == rule.id }) else { return }
            db.recurring[i].paused.toggle()
            // Nothing is owed for the time it was paused.
            if !db.recurring[i].paused { while db.recurring[i].date(at: db.recurring[i].nextIndex, p) <= Date() { db.recurring[i].nextIndex += 1 } }
        }
    }
}

/// Everything known to be coming, by date.
struct UpcomingView: View {
    @Environment(Store.self) private var store
    @State private var days = 30

    var body: some View {
        let db = store.db, base = db.settings.baseCurrency
        let list = db.upcoming(until: Calendar.current.date(byAdding: .day, value: days, to: Date())!)
        let out = list.filter { $0.kind == .expense || $0.source == .loan || $0.source == .card }.reduce(Decimal(0)) { $0 + db.toBase($1.amount, $1.currency) }
        let into = list.filter { $0.kind == .income }.reduce(Decimal(0)) { $0 + db.toBase($1.amount, $1.currency) }
        List { Group {
            Section {
                Picker("Range", selection: $days) { Text("30 days").tag(30); Text("90 days").tag(90); Text("1 year").tag(365) }.pickerStyle(.segmented)
                LabeledContent("Going out") { MoneyText(out, base) }
                LabeledContent("Coming in") { MoneyText(into, base) }
            } footer: { Text("From recurring records, installments, loans, cards to pay, and money lent or borrowed with a date.") }
            if list.isEmpty { EmptyNote(title: "Nothing coming up", icon: "calendar", text: "Recurring records and payments with a date appear here.") }
            ForEach(list) { item in
                HStack(spacing: 12) {
                    IconBadge(icon: icon(item.source), color: item.kind == .income ? "blue" : "gray", size: 32)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name).lineLimit(1)
                        Text(item.date < Calendar.current.startOfDay(for: Date()) ? "Overdue since \(item.date.formatted(date: .abbreviated, time: .omitted))" : "\(item.date.formatted(.dateTime.weekday().day().month()))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    MoneyText(item.kind == .income ? item.amount : -item.amount, item.currency, sign: true)
                }
                .accessibilityElement(children: .combine)
            }
        }.listRowBackground(Color.cardRow) }
        .listLook()
        .navigationTitle("Coming up")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func icon(_ source: Upcoming.Source) -> String {
        switch source {
        case .recurring: "repeat"
        case .installment: "square.stack.3d.up"
        case .loan: "house"
        case .card: "creditcard"
        case .debt: "person.2"
        }
    }
}

/// Settles several claims with one payment.
struct ClaimManySheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    var claims: [Transaction]
    var done: () -> Void
    @State private var amount: Decimal = 0
    @State private var account: UUID?
    @State private var date = Date()

    var body: some View {
        let currency = claims.first?.currency ?? "", owed = claims.reduce(Decimal(0)) { $0 + $1.net - store.db.refunded($1.id) }
        NavigationStack {
            Form { Group {
                Section {
                    ForEach(claims) { ClaimRow(t: $0) }
                } header: { Text("Selected") }
                Section {
                    LabeledContent(claims.count == 1 ? "1 expense" : "\(claims.count) expenses", value: owed.money(currency))
                    AmountField(title: "Received (\(currency))", value: $amount)
                    AccountPicker(title: "Received into", selection: $account)
                    DatePicker("Date", selection: $date, in: ...Date())
                } footer: {
                    if amount < owed { Text("This pays the oldest expenses first. The other \((owed - amount).money(currency)) stays under To claim.") }
                    else if amount > owed { Text("The extra \((amount - owed).money(currency)) will be recorded as income.") }
                }
            }.listRowBackground(Color.cardRow) }
            .listLook()
            .navigationTitle("Claim received")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        store.change(undo: String(localized: "Payment recorded")) { $0.settleClaims(Set(claims.map(\.id)), received: amount, to: account, date: date) }
                        dismiss()
                        done()
                    }
                    .disabled(amount <= 0)
                }
            }
            .onAppear { amount = owed; account = store.db.settings.defaultAccountID }
        }
        .presentationDetents([.large])
    }
}
