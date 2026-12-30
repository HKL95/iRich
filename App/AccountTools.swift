import Charts
import IRichCore
import SwiftUI

/// Picks the account for a record, with balances and a search box.
struct AccountChooser: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    var ledger: UUID
    var selection: UUID?
    var split: (() -> Void)?
    var pick: (UUID?) -> Void
    @State private var text = ""

    var body: some View {
        let db = store.db, balances = db.balances()
        let all = db.ordered(for: ledger).openAccounts().filter { text.isEmpty || $0.name.localizedCaseInsensitiveContains(text) || $0.heading.localizedCaseInsensitiveContains(text) }
        let own = all.filter { $0.isOffered(in: ledger) && !$0.hidden }, others = all.filter { !$0.isOffered(in: ledger) || $0.hidden }
        let headings = own.map(\.heading).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        NavigationStack {
            List { Group {
                if text.isEmpty {
                    Section {
                        if let split { Button("Pay with several accounts", systemImage: "square.split.2x1", action: split) }
                        row(nil, 0)
                    }
                }
                ForEach(headings, id: \.self) { name in
                    Section(name) { ForEach(own.filter { $0.heading == name }) { row($0, balances[$0.id] ?? 0) } }
                }
                if !others.isEmpty { Section("Hidden or from other ledgers") { ForEach(others) { row($0, balances[$0.id] ?? 0) } } }
            }.listRowBackground(Color.cardRow) }
            .listLook()
            .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always))
            .navigationTitle("Account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }

    private func row(_ account: Account?, _ balance: Decimal) -> some View {
        Button { pick(account?.id); dismiss() } label: {
            HStack(spacing: 12) {
                IconBadge(icon: account?.icon ?? "xmark", color: account?.color ?? "gray", size: 30)
                Text(account?.name ?? String(localized: "No account")).foregroundStyle(Color.primary)
                Spacer()
                if let account { MoneyText(balance, account.currency).font(.callout).foregroundStyle(.secondary) }
                if selection == account?.id { Image(systemName: "checkmark").foregroundStyle(Layout.shared.accentColor) }
            }
        }
    }
}

/// Divides one payment between accounts.
struct SplitSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    var whole: Transaction
    var save: ([(account: UUID, amount: Decimal)]) -> Void

    private struct Part: Identifiable { let id = UUID(); var account: UUID?; var amount: Decimal = 0 }
    @State private var parts: [Part] = []

    var body: some View {
        let left = whole.net - parts.reduce(Decimal(0)) { $0 + $1.amount }
        NavigationStack {
            Form { Group {
                Section {
                    LabeledContent("Total", value: whole.net.money(whole.currency))
                    LabeledContent("Left to divide", value: left.money(whole.currency)).foregroundStyle(left == 0 ? Color.secondary : Color.expense)
                }
                ForEach($parts) { $part in
                    Section {
                        AccountPicker(title: "Account", selection: $part.account, none: "Choose")
                        AmountField(title: "Amount (\(whole.currency))", value: $part.amount)
                        if left > 0 { Button("Put the rest here") { part.amount += left } }
                    }
                }
                Section { Button("Add another account", systemImage: "plus") { parts.append(Part()) } }
                    footer: { Text("Each account gets its own record. They stay linked, and together they count as one purchase.") }
            }.listRowBackground(Color.cardRow) }
            .listLook()
            .navigationTitle("Split payment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save(parts.compactMap { part in part.account.map { ($0, part.amount) } }); dismiss() }
                        .disabled(left != 0 || parts.filter { $0.amount > 0 && $0.account != nil }.count < 2 || parts.contains { $0.amount > 0 && $0.account == nil }
                            || Set(parts.compactMap(\.account)).count != parts.compactMap(\.account).count)
                }
            }
            .onAppear { if parts.isEmpty { parts = [Part(account: whole.accountID, amount: 0), Part()] } }
        }
    }
}

/// Shows what a foreign payment costs in the account's own currency, and lets the user type the bank's real figure.
struct ChargedRow: View {
    @Environment(Store.self) private var store
    @Binding var t: Transaction
    var amount: Decimal
    var account: Account
    @State private var editing = false
    @State private var typed: Decimal = 0

    private var worked: Decimal { store.db.convert(max(0, amount - t.discount), from: t.currency, to: account.currency) }

    var body: some View {
        Button { typed = t.accountAmount ?? worked; editing = true } label: {
            HStack(spacing: 4) {
                Image(systemName: "arrow.left.arrow.right")
                Text(t.accountAmount == nil ? "About \(worked.money(account.currency)) from \(account.name)" : "\(t.accountAmount!.money(account.currency)) from \(account.name)")
                Image(systemName: "pencil")
                Spacer()
            }
            .font(.footnote)
        }
        .sheet(isPresented: $editing) {
            NavigationStack {
                Form { Group {
                    Section {
                        AmountField(title: "Amount in \(account.currency)", value: $typed)
                        if typed > 0, amount > t.discount {
                            LabeledContent("Exchange rate", value: "1 \(t.currency) = \((typed / (amount - t.discount)).rounded(6)) \(account.currency)")
                        }
                        if t.accountAmount != nil { Button("Use the saved rate") { t.accountAmount = nil; editing = false } }
                    } footer: { Text("Enter what your bank really took or paid in.") }
                }.listRowBackground(Color.cardRow) }
                .listLook()
                .navigationTitle(account.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { editing = false } }
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { t.accountAmount = typed > 0 ? typed : nil; editing = false } }
                }
            }
            .presentationDetents([.medium])
        }
    }
}

/// Chooses which ledgers offer an account or a category.
struct LedgerChoices: View {
    @Environment(Store.self) private var store
    @Binding var selection: [UUID]?

    var body: some View {
        let ledgers = store.db.ledgers.filter { !$0.archived }
        if ledgers.count > 1 {
            Section {
                Toggle("Show in every ledger", isOn: Binding(get: { selection == nil }, set: { selection = $0 ? nil : [store.db.settings.defaultLedgerID] }))
                if let chosen = selection {
                    ForEach(ledgers) { ledger in
                        Toggle(isOn: Binding(get: { chosen.contains(ledger.id) }, set: { on in
                            let next = on ? chosen + [ledger.id] : chosen.filter { $0 != ledger.id }
                            if !next.isEmpty { selection = next }
                        })) { IconLabel(ledger.name, ledger.icon) }
                    }
                }
            } header: { Text("Ledgers") } footer: { Text("Ledgers that show this offer it for new records. Nothing already recorded changes.") }
        }
    }
}

// MARK: Statements and balance

struct AccountPeriodsView: View {
    @Environment(Store.self) private var store
    var id: UUID
    @State private var picked: Date?

    var body: some View {
        if let account = store.db.account(id) {
            let periods = store.db.accountPeriods(id), shown = Array(periods.prefix(12).reversed())
            let chosen = picked.flatMap { p in shown.last { $0.interval.start <= p } } ?? shown.last
            List { Group {
                if periods.isEmpty { EmptyNote(title: "No records yet", icon: "tray", text: "Records that use this account appear here.") } else {
                    Section {
                        if let chosen {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(name(chosen, account)).font(.caption).foregroundStyle(.secondary)
                                MoneyText(chosen.closing, account.currency).font(.system(.title2, design: .rounded).weight(.semibold))
                            }
                        }
                        Chart(shown) { period in
                            LineMark(x: .value("Month", period.interval.start), y: .value("Balance", period.closing.double))
                                .foregroundStyle(Layout.shared.accentColor).lineStyle(StrokeStyle(lineWidth: 2))
                            PointMark(x: .value("Month", period.interval.start), y: .value("Balance", period.closing.double))
                                .foregroundStyle(Layout.shared.accentColor).symbolSize(period.id == chosen?.id ? 70 : 20)
                        }
                        .chartXSelection(value: $picked)
                        .chartYScale(domain: .automatic(includesZero: false))
                        .chartYAxis { AxisMarks(format: FloatingPointFormatStyle<Double>.number.notation(.compactName)) }
                        .frame(height: 180)
                        .padding(.vertical, 6)
                    } header: { Text("Balance at the end") }
                    Section {
                        ForEach(periods) { period in
                            NavigationLink { records(period, account) } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack { Text(name(period, account)); Spacer(); MoneyText(period.closing, account.currency) }
                                    HStack(spacing: 4) {
                                        Text("In"); MoneyText(period.moneyIn, account.currency)
                                        Text("· Out"); MoneyText(period.moneyOut, account.currency)
                                        Spacer()
                                        Text(recordCount(period.count))
                                    }
                                    .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }.listRowBackground(Color.cardRow) }
            .listLook()
            .navigationTitle(account.statementDay == nil ? "By month" : "Statements")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func name(_ period: AccountPeriod, _ account: Account) -> String {
        guard account.statementDay != nil else { return PeriodTitle.text(.month, period.interval, store.db.settings) }
        let last = period.interval.end.addingTimeInterval(-1)
        return "\(period.interval.start.formatted(.dateTime.day().month())) – \(last.formatted(.dateTime.day().month().year()))"
    }

    private func records(_ period: AccountPeriod, _ account: Account) -> some View {
        RecordList(transactions: store.db.transactions.filter {
            ($0.accountID == id || $0.toAccountID == id) && $0.date >= period.interval.start && $0.date < period.interval.end
        }.sorted { $0.date > $1.date }) {
            Section {
                LabeledContent("In") { MoneyText(period.moneyIn, account.currency) }
                LabeledContent("Out") { MoneyText(period.moneyOut, account.currency) }
                LabeledContent("Balance at the end") { MoneyText(period.closing, account.currency) }
            }
        }
        .navigationTitle(name(period, account))
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: Lending and borrowing

struct DebtsView: View {
    @Environment(Store.self) private var store
    @State private var adding = false

    var body: some View {
        let db = store.db, balances = db.balances(), base = db.settings.baseCurrency
        let people = db.accounts.filter { ($0.type == .receivable || $0.type == .payable) && !$0.archived }
        let open = people.filter { balances[$0.id] != 0 }, done = people.filter { balances[$0.id] == 0 }
        List { Group {
            if people.isEmpty {
                EmptyNote(title: "Nothing lent or borrowed", icon: "person.2", text: "Record money you lend or borrow, and iRich keeps track of who owes what.")
            } else {
                Section {
                    LabeledContent("Owed to you") { MoneyText(total(open, .receivable, balances), base) }
                    LabeledContent("You owe") { MoneyText(-total(open, .payable, balances), base) }
                } footer: { Text("Lending and borrowing move money between accounts. They don't count as spending or income, but interest does.") }
            }
            ForEach([AccountType.receivable, .payable], id: \.self) { type in
                let rows = open.filter { $0.type == type }
                if !rows.isEmpty { Section(type == .receivable ? "Owed to you" : "You owe") { ForEach(rows) { row($0, balances) } } }
            }
            if !done.isEmpty { Section("Settled") { ForEach(done) { row($0, balances) } } }
        }.listRowBackground(Color.cardRow) }
        .listLook()
        .navigationTitle("Lent and borrowed")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("Add", systemImage: "plus") { adding = true } }
        .sheet(isPresented: $adding) { LendSheet() }
    }

    private func total(_ list: [Account], _ type: AccountType, _ balances: [UUID: Decimal]) -> Decimal {
        list.filter { $0.type == type }.reduce(0) { $0 + store.db.toBase(balances[$1.id] ?? 0, $1.currency) }
    }

    private func row(_ account: Account, _ balances: [UUID: Decimal]) -> some View {
        NavigationLink { AccountDetail(id: account.id) } label: {
            HStack(spacing: 12) {
                IconBadge(icon: account.icon, color: account.color)
                VStack(alignment: .leading, spacing: 2) {
                    Text(account.name)
                    if let day = account.settleBy {
                        Text("By \(day.formatted(date: .abbreviated, time: .omitted))").font(.caption).foregroundStyle(day < Calendar.current.startOfDay(for: Date()) ? Color.expense : .secondary)
                    }
                }
                Spacer()
                MoneyText(abs(balances[account.id] ?? 0), account.currency)
            }
        }
    }
}

struct LendSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var borrowed = false
    @State private var person = ""
    @State private var amount: Decimal = 0
    @State private var account: UUID?
    @State private var date = Date()
    @State private var hasEnd = false
    @State private var end = Date().addingTimeInterval(30 * 86400)
    @State private var note = ""

    var body: some View {
        let people = store.db.accounts.filter { $0.type == .receivable || $0.type == .payable }.map(\.name)
        NavigationStack {
            Form { Group {
                Picker("Type", selection: $borrowed) { Text("I lend").tag(false); Text("I borrow").tag(true) }.pickerStyle(.segmented)
                Section {
                    TextField("Who", text: $person)
                    Suggestions(options: Set(people).sorted(), text: person) { person = $0 }
                    AmountField(title: "Amount (\(store.db.account(account)?.currency ?? store.db.settings.baseCurrency))", value: $amount)
                    AccountPicker(title: borrowed ? "Received into" : "Paid from", selection: $account, none: "Choose")
                    DatePicker("Date", selection: $date)
                }
                Section {
                    Toggle("Pay back by a date", isOn: $hasEnd)
                    if hasEnd { DatePicker("Pay back by", selection: $end, displayedComponents: .date) }
                    TextField("Note", text: $note)
                }
            }.listRowBackground(Color.cardRow) }
            .listLook()
            .navigationTitle("Lend or borrow")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let account else { return }
                        store.change { $0.lend(amount, isBorrowed: borrowed, person: person, account: account, date: date, settleBy: hasEnd ? Calendar.current.startOfDay(for: end) : nil, note: note) }
                        dismiss()
                    }
                    .disabled(amount <= 0 || account == nil || person.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear { if account == nil { account = store.db.settings.defaultAccountID } }
        }
    }
}

struct RepaySheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    var debt: Account
    @State private var amount: Decimal = 0
    @State private var interest: Decimal = 0
    @State private var account: UUID?
    @State private var date = Date()

    var body: some View {
        NavigationStack {
            Form { Group {
                AmountField(title: "Paid back (\(debt.currency))", value: $amount)
                AmountField(title: "Interest on top", value: $interest)
                AccountPicker(title: debt.type == .payable ? "Paid from" : "Received into", selection: $account, none: "Choose")
                DatePicker("Date", selection: $date)
            }.listRowBackground(Color.cardRow) }
            .listLook()
            .navigationTitle("Repayment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let account else { return }
                        store.change { $0.repay(debt.id, amount: amount, interest: interest, account: account, date: date) }
                        dismiss()
                    }
                    .disabled(amount <= 0 || account == nil || account == debt.id)
                }
            }
            .onAppear { amount = abs(store.db.balance(debt.id)); account = store.db.settings.defaultAccountID }
        }
        .presentationDetents([.medium])
    }
}

// MARK: Accounts by ledger

extension EnvironmentValues {
    /// The ledger whose accounts the page shows. nil shows every account.
    @Entry var accountLedger: UUID?
}

/// The data with only the accounts of the page's ledger.
@propertyWrapper
struct ScopedData: DynamicProperty {
    @Environment(Store.self) private var store
    @Environment(\.accountLedger) private var ledger
    @MainActor var wrappedValue: Database { store.db.scoped(to: ledger) }
}

/// Ticks the accounts that one ledger shows.
struct LedgerAccountsView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    var ledger: UUID

    var body: some View {
        let db = store.db.ordered(for: ledger), list = db.accounts.filter { !$0.archived }.sorted { $0.order < $1.order }
        let headings = list.map(\.heading).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        NavigationStack {
            List { Group {
                ForEach(headings, id: \.self) { heading in
                    Section(heading) {
                        ForEach(list.filter { $0.heading == heading }) { account in
                            Toggle(isOn: Binding(get: { account.isOffered(in: ledger) }, set: { on in store.change { $0.show(account: account.id, in: ledger, on) } })) {
                                HStack(spacing: 10) {
                                    IconBadge(icon: account.icon, color: account.color, size: 30)
                                    Text(verbatim: account.name)
                                }
                            }
                            .accessibilityIdentifier("in-ledger-\(account.name)")
                        }
                    }
                }
            }.listRowBackground(Color.cardRow) }
            .listLook()
            .navigationTitle(db.ledger(ledger)?.name ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
