import Charts
import IRichCore
import SwiftUI

struct AccountsView: View {
    @Environment(Store.self) private var store
    @State private var adding = false
    @State private var showHidden = false

    var body: some View {
        NavigationStack {
            let db = store.db, base = db.settings.baseCurrency
            let balances = db.balances(), worth = db.netWorth()
            let visible = db.accounts.filter { !$0.archived && (showHidden || !$0.hidden) }.sorted { $0.order < $1.order }
            let groups = Dictionary(grouping: visible) { $0.group.isEmpty ? $0.type.title : $0.group }
            let order = visible.map { $0.group.isEmpty ? $0.type.title : $0.group }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            List {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Net worth").font(.subheadline).foregroundStyle(.secondary)
                        MoneyText(worth.total, base).font(.system(.largeTitle, design: .rounded).weight(.semibold))
                        HStack(spacing: 28) {
                            VStack(alignment: .leading) { Text("Assets").font(.caption).foregroundStyle(.secondary); MoneyText(worth.assets, base).font(.headline) }
                            VStack(alignment: .leading) { Text("Debts").font(.caption).foregroundStyle(.secondary); MoneyText(worth.debts, base).font(.headline) }
                        }
                    }
                    .padding(.vertical, 6)
                    NavigationLink { NetWorthView() } label: { Label("Net worth over time", systemImage: "chart.xyaxis.line") }
                }
                ForEach(order, id: \.self) { name in
                    Section(name) {
                        ForEach(groups[name] ?? []) { account in
                            NavigationLink(value: account.id) { AccountRow(account: account, balance: balances[account.id] ?? 0) }
                        }
                        .onMove { from, to in move(groups[name] ?? [], from, to) }
                    }
                }
                if db.accounts.contains(where: { $0.hidden && !$0.archived }) { Toggle("Show hidden accounts", isOn: $showHidden) }
                let archived = db.accounts.filter(\.archived)
                if !archived.isEmpty {
                    Section("Archived") {
                        ForEach(archived) { a in NavigationLink(value: a.id) { AccountRow(account: a, balance: balances[a.id] ?? 0) } }
                    }
                }
            }
            .listLook()
            .animation(Layout.shared.motion, value: visible.map(\.id))
            .navigationTitle("Accounts")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: UUID.self) { AccountDetail(id: $0) }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { EditButton() }
                ToolbarItem(placement: .primaryAction) { Button("Add account", systemImage: "plus") { adding = true } }
            }
            .sheet(isPresented: $adding) { AccountEditor(account: nil) }
        }
    }

    private func move(_ group: [Account], _ from: IndexSet, _ to: Int) {
        var ids = group.map(\.id)
        ids.move(fromOffsets: from, toOffset: to)
        let slots = group.map(\.order).sorted()
        // Accounts made before sorting can share a number, so renumber everything when that happens.
        store.change { db in
            if Set(db.accounts.map(\.order)).count != db.accounts.count {
                let rest = db.accounts.sorted { $0.order < $1.order }.map(\.id).filter { !ids.contains($0) }
                for (n, id) in (rest + ids).enumerated() { if let i = db.accounts.firstIndex(where: { $0.id == id }) { db.accounts[i].order = n } }
            } else {
                for (slot, id) in zip(slots, ids) { if let i = db.accounts.firstIndex(where: { $0.id == id }) { db.accounts[i].order = slot } }
            }
        }
    }
}

struct AccountRow: View {
    @Environment(Store.self) private var store
    var account: Account
    var balance: Decimal

    var body: some View {
        HStack(spacing: 12) {
            IconBadge(icon: account.icon, color: account.color, size: Layout.shared.density.badge)
            VStack(alignment: .leading, spacing: 2) {
                Text(account.name)
                if let credit = store.db.creditStatus(account.id), credit.statementDue > 0 {
                    HStack(spacing: 3) {
                        MoneyText(credit.statementDue, account.currency)
                        Text("due \(credit.dueDate.formatted(.dateTime.day().month()))")
                    }
                    .font(.caption).foregroundStyle(.secondary)
                } else if !account.note.isEmpty { Text(account.note).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer()
            MoneyText(balance, account.currency)
        }
    }
}

struct NetWorthView: View {
    @Environment(Store.self) private var store
    @State private var count = 12
    @State private var picked: Date?

    var body: some View {
        let history = store.db.netWorthHistory(.month, count: count), base = store.db.settings.baseCurrency
        let chosen = picked.flatMap { p in history.last { $0.date <= p } } ?? history.last
        List {
            Section {
                Picker("Range", selection: $count) { Text("6 months").tag(6); Text("1 year").tag(12); Text("3 years").tag(36) }.pickerStyle(.segmented)
                if let chosen {
                    VStack(alignment: .leading) {
                        Text(chosen.date.formatted(.dateTime.month(.wide).year())).font(.caption).foregroundStyle(.secondary)
                        MoneyText(chosen.value, base).font(.system(.title2, design: .rounded).weight(.semibold))
                    }
                }
                Chart(history) { point in
                    LineMark(x: .value("Month", point.date, unit: .month), y: .value("Net worth", point.value.double))
                        .foregroundStyle(Color.income).lineStyle(StrokeStyle(lineWidth: 2))
                    if point.date == chosen?.date {
                        PointMark(x: .value("Month", point.date, unit: .month), y: .value("Net worth", point.value.double)).foregroundStyle(Color.income).symbolSize(70)
                    }
                }
                .chartXSelection(value: $picked)
                .chartYScale(domain: .automatic(includesZero: false))
                .chartYAxis { AxisMarks(format: FloatingPointFormatStyle<Double>.number.notation(.compactName)) }
                .frame(height: 220)
                .padding(.vertical, 8)
            }
            Section("By month") {
                ForEach(history.reversed()) { point in
                    LabeledContent(point.date.formatted(.dateTime.month(.wide).year())) { MoneyText(point.value, base) }
                }
            }
        }
        .navigationTitle("Net worth")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct AccountDetail: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    var id: UUID
    @State private var editing = false
    @State private var reconciling = false
    @State private var actual: Decimal = 0
    @State private var count = false

    var body: some View {
        if let account = store.db.account(id) {
            let list = store.db.transactions.filter { $0.accountID == id || $0.toAccountID == id }.sorted { $0.date > $1.date }
            RecordList(transactions: list) {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(account.balanceTitle).font(.subheadline).foregroundStyle(.secondary)
                        MoneyText(store.db.balance(id), account.currency).font(.system(.largeTitle, design: .rounded).weight(.semibold))
                    }
                    if let credit = store.db.creditStatus(id) {
                        LabeledContent("Statement amount due") { MoneyText(credit.statementDue, account.currency) }
                        LabeledContent("Due date", value: credit.dueDate.formatted(date: .abbreviated, time: .omitted))
                        if let available = credit.available { LabeledContent("Available credit") { MoneyText(available, account.currency) } }
                    }
                    if account.loan != nil { NavigationLink("Repayment plan") { LoanPlanView(id: id) } }
                    Button("Correct the balance") { actual = store.db.balance(id); reconciling = true }
                }
                if list.isEmpty { Section { EmptyNote(title: "No records yet", icon: "tray", text: "Records that use this account appear here.") } }
            }
            .navigationTitle(account.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Edit") { editing = true } }
            .sheet(isPresented: $editing) { AccountEditor(account: account) }
            .sheet(isPresented: $reconciling) { reconcile(account) }
        } else { Color.clear.onAppear { dismiss() } }
    }

    private func reconcile(_ account: Account) -> some View {
        NavigationStack {
            Form {
                Section {
                    AmountField(title: "Actual balance (\(account.currency))", value: $actual, allowsNegative: true)
                    Toggle("Count the difference as income/expense", isOn: $count)
                } footer: { Text("If you owe money on this account, enter a minus sign. iRich records the difference as a balance adjustment.") }
            }
            .navigationTitle("Correct the balance")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { reconciling = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { store.change { $0.reconcile(id, actual: actual, countInStats: count) }; reconciling = false }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

extension Account {
    var balanceTitle: LocalizedStringKey { type == .creditCard || type == .loan || type == .payable ? "Balance (minus means you owe)" : "Balance" }
}

struct AccountEditor: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    private let isNew: Bool
    @State private var a: Account
    @State private var loan: LoanTerms?
    @State private var confirming = false

    init(account: Account?) {
        isNew = account == nil
        _a = State(initialValue: account ?? Account(name: "", type: .bank, currency: "", color: "blue"))
        _loan = State(initialValue: account?.loan)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $a.name)
                    Picker("Type", selection: $a.type) { ForEach(AccountType.allCases, id: \.self) { Label($0.title, systemImage: $0.icon).tag($0) } }
                        .disabled(!isNew && a.loan != nil)
                    if !a.currency.isEmpty { CurrencyPicker(selection: $a.currency).disabled(!isNew && store.db.isUsed(account: a.id)) }
                    if a.type != .loan {
                        AmountField(title: "Starting balance", value: $a.openingBalance, allowsNegative: true)
                    }
                } footer: { if a.type != .loan { Text("For money you owe, such as on a credit card, enter a minus sign.") } }
                if a.type == .creditCard { creditSection }
                if a.type == .loan, let terms = Binding($loan) { LoanFields(loan: terms, isNew: isNew) }
                Section {
                    TextField("Group, such as Family or Overseas", text: $a.group)
                    TextField("Note", text: $a.note)
                    Toggle("Exclude from net worth", isOn: $a.excludeFromNetWorth)
                    Toggle("Hide from account list", isOn: $a.hidden)
                    if !isNew { Toggle("Archived", isOn: $a.archived) }
                    Toggle("Default account", isOn: Binding(
                        get: { store.db.settings.defaultAccountID == a.id },
                        set: { on in store.change { $0.settings.defaultAccountID = on ? a.id : nil } })).disabled(isNew)
                }
                Section("Icon and colour") { ColorRow(selection: $a.color); IconGrid(selection: $a.icon, color: a.color) }
                if !isNew { Button("Delete account", role: .destructive) { confirming = true } }
            }
            .navigationTitle(isNew ? "New account" : "Edit account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(!isValid) }
            }
            .onAppear { if a.currency.isEmpty { a.currency = store.db.settings.baseCurrency } }
            .onChange(of: a.type) { old, new in
                if a.icon == old.icon { a.icon = new.icon }
                loan = new == .loan ? loan ?? LoanTerms(principal: 0, annualRate: 3, periods: 12, firstRepayment: Calendar.current.startOfDay(for: Date()),
                                                       method: .equalPayment, ledgerID: store.db.settings.defaultLedgerID) : nil
            }
            .confirmationDialog("Delete this account? Its records stay, but without an account. Archive it instead to keep the balance.", isPresented: $confirming, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { store.change { $0.deleteAccount(a.id) }; dismiss() }
            }
        }
    }

    private var isValid: Bool {
        guard !a.name.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
        guard a.type == .loan else { return true }
        guard let loan else { return false }
        return loan.principal > 0 && loan.paidPeriods < loan.periods
    }

    private var creditSection: some View {
        Section("Credit card") {
            OptionalAmountField(title: "Credit limit", value: $a.creditLimit)
            DayPicker(title: "Statement day", selection: $a.statementDay)
            DayPicker(title: "Payment due day", selection: $a.dueDay)
        }
    }

    private func save() {
        a.name = a.name.trimmingCharacters(in: .whitespaces)
        a.group = a.group.trimmingCharacters(in: .whitespaces)
        if a.type != .creditCard { a.creditLimit = nil; a.statementDay = nil; a.dueDay = nil }
        a.loan = a.type == .loan ? loan : nil
        store.change { db in
            if isNew { a.order = (db.accounts.map(\.order).max() ?? 0) + 1 }
            if a.loan != nil { db.saveLoan(a) }
            else if let i = db.accounts.firstIndex(where: { $0.id == a.id }) { db.accounts[i] = a }
            else { db.accounts.append(a) }
        }
        dismiss()
    }
}

struct DayPicker: View {
    var title: LocalizedStringKey
    @Binding var selection: Int?
    var body: some View {
        Picker(title, selection: $selection) {
            Text("Not set").tag(Int?.none)
            ForEach(1..<32, id: \.self) { Text("\($0)").tag(Optional($0)) }
        }
    }
}

struct LoanFields: View {
    @Binding var loan: LoanTerms
    var isNew: Bool
    var body: some View {
        Section {
            AmountField(title: "Amount borrowed", value: $loan.principal)
            AmountField(title: "Yearly interest rate (%)", value: $loan.annualRate)
            Stepper("Number of payments: \(loan.periods)", value: $loan.periods, in: 1...480)
            Stepper("Payments already made: \(loan.paidPeriods)", value: $loan.paidPeriods, in: 0...max(loan.periods - 1, 0)).disabled(!isNew)
            DatePicker("First payment", selection: $loan.firstRepayment, displayedComponents: .date).disabled(!isNew)
            Picker("Method", selection: $loan.method) { ForEach(RepaymentMethod.allCases, id: \.self) { Text($0.title).tag($0) } }.pickerStyle(.navigationLink)
        } header: { Text("Loan") }
        Section {
            AccountPicker(title: "Pay from", selection: $loan.payFromAccountID, none: "Don't record payments")
            AccountPicker(title: "Loan paid into", selection: $loan.receivingAccountID)
            CategoryPicker(title: "Interest category", kind: .expense, selection: $loan.interestCategoryID)
        } footer: { Text("With a Pay from account, iRich records each payment on its date. The interest counts as an expense.") }
    }
}

struct LoanPlanView: View {
    @Environment(Store.self) private var store
    var id: UUID
    @State private var changingRate = false
    @State private var rate: Decimal = 0
    @State private var from = Date()
    @State private var customising = false

    var body: some View {
        if let account = store.db.account(id), let loan = account.loan {
            let plan = loan.schedule(store.db.periods), done = max(loan.nextIndex, loan.paidPeriods)
            List {
                Section {
                    LabeledContent("Total interest") { MoneyText(plan.reduce(0) { $0 + $1.interest }, account.currency) }
                    LabeledContent("Method", value: loan.method.title)
                    ForEach(loan.rateChanges, id: \.self) { change in
                        LabeledContent("From \(change.effective.formatted(date: .abbreviated, time: .omitted))", value: "\(change.rate)%")
                    }
                    .onDelete { offsets in update { $0.rateChanges.remove(atOffsets: offsets) } }
                    Button("Change the interest rate") { rate = loan.rateChanges.last?.rate ?? loan.annualRate; changingRate = true }
                    Button("Set the principal in each payment") { customising = true }
                }
                Section("Payments") {
                    ForEach(plan) { part in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Image(systemName: part.index < done ? "checkmark.circle.fill" : "circle").foregroundStyle(part.index < done ? Color.income : .secondary)
                                Text("\(part.index + 1). \(part.date.formatted(date: .abbreviated, time: .omitted))")
                                Spacer()
                                MoneyText(part.total, account.currency)
                            }
                            HStack(spacing: 4) {
                                Text("Principal"); MoneyText(part.principal, account.currency)
                                Text("· Interest"); MoneyText(part.interest, account.currency)
                                Text("· Left"); MoneyText(part.remaining, account.currency)
                            }
                            .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("Repayment plan")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $changingRate) { rateSheet }
            .sheet(isPresented: $customising) {
                CustomPrincipalSheet(currency: account.currency, total: loan.principal, values: plan.map(\.principal), isCustom: loan.customPrincipal != nil) { new in
                    update { $0.customPrincipal = new }
                }
            }
        }
    }

    private func update(_ change: (inout LoanTerms) -> Void) {
        guard var account = store.db.account(id), var loan = account.loan else { return }
        change(&loan)
        account.loan = loan
        store.change { $0.saveLoan(account) }
    }

    private var rateSheet: some View {
        NavigationStack {
            Form {
                AmountField(title: "New yearly interest rate (%)", value: $rate)
                DatePicker("Starts on", selection: $from, displayedComponents: .date)
            }
            .navigationTitle("Interest rate")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { changingRate = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        update { $0.rateChanges.append(RateChange(effective: Calendar.current.startOfDay(for: from), rate: rate)); $0.rateChanges.sort { $0.effective < $1.effective } }
                        changingRate = false
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

struct CustomPrincipalSheet: View {
    @Environment(\.dismiss) private var dismiss
    var currency: String
    var total: Decimal
    @State var values: [Decimal]
    var isCustom: Bool
    var save: ([Decimal]?) -> Void

    var body: some View {
        let gap = total - values.reduce(0, +)
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Left to divide", value: gap.money(currency))
                    if isCustom { Button("Go back to the calculated plan") { save(nil); dismiss() } }
                } footer: { Text("The amounts must add up to \(total.money(currency)).") }
                Section { ForEach(values.indices, id: \.self) { i in AmountField(title: "Payment \(i + 1)", value: $values[i]) } }
            }
            .navigationTitle("Principal in each payment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save(values); dismiss() }.disabled(gap != 0) }
            }
        }
    }
}
