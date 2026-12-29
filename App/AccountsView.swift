import Charts
import IRichCore
import SwiftUI

struct AccountsView: View {
    @Environment(Store.self) private var store
    @State private var path = NavigationPath()
    @State private var adding = false
    @State private var arranging = false
    @State private var showHidden = false
    @State private var text = ""
    @State private var editing: Account?
    @AppStorage("hideAmounts") private var hidesAmounts = false
    /// Headings the user folded away, one per line.
    @AppStorage("foldedGroups") private var folded = ""
    /// How many accounts iRich sorted by itself, until the user has seen it.
    @AppStorage("sortedCount") private var sortedCount = 0

    var body: some View {
        NavigationStack(path: $path) {
            let db = store.db, base = db.settings.baseCurrency, layout = AccountsLayout.shared
            let balances = db.balances()
            let searching = !text.isEmpty
            let visible = db.accounts.filter { !$0.archived && (showHidden || searching || !$0.hidden) && (!searching || $0.name.localizedCaseInsensitiveContains(text) || $0.heading.localizedCaseInsensitiveContains(text) || $0.note.localizedCaseInsensitiveContains(text)) }.sorted { $0.order < $1.order }
            let groups = Dictionary(grouping: visible, by: \.heading), closed = Set(folded.split(separator: "\n").map(String.init))
            let order = visible.map(\.heading).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            List {
                if !searching {
                    if sortedCount > 0 { sortedNote }
                    ForEach(layout.rows, id: \.first!.id) { row in Section { widgets(row) } }
                }
                ForEach(order, id: \.self) { name in
                    let isClosed = closed.contains(name) && !searching, list = groups[name] ?? []
                    Section {
                        header(name, list, isClosed: isClosed, total: list.reduce(0) { $0 + ($1.type == .allowance ? 0 : db.toBase(balances[$1.id] ?? 0, $1.currency)) }, base) { fold(name, closed) }
                        if !isClosed {
                            if layout.tiles { tiles(list, balances) } else {
                                ForEach(list) { account in
                                    NavigationLink(value: AccountsPage.account(account.id)) { AccountRow(account: account, balance: balances[account.id] ?? 0) }
                                        .swipeActions(edge: .trailing) { actions(account) }
                                }
                                .onMove { from, to in move(list, from, to) }
                            }
                        }
                    }
                }
                if visible.isEmpty, searching { ContentUnavailableView.search(text: text) }
                if db.accounts.contains(where: { $0.hidden && !$0.archived }) { Toggle("Show hidden accounts", isOn: $showHidden) }
                let archived = db.accounts.filter(\.archived)
                if !archived.isEmpty {
                    Section("Archived") {
                        ForEach(archived) { a in NavigationLink(value: AccountsPage.account(a.id)) { AccountRow(account: a, balance: balances[a.id] ?? 0) } }
                    }
                }
            }
            .listLook()
            .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Search accounts")
            .animation(Layout.shared.motion, value: visible.map(\.id))
            .navigationTitle("Accounts")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: AccountsPage.self) { page in
                switch page {
                case .account(let id): AccountDetail(id: id)
                case .widget(let widget): WidgetPage(widget: widget)
                case .sort: SortAccountsView().onDisappear { sortedCount = 0 }
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(hidesAmounts ? "Show amounts" : "Hide amounts", systemImage: hidesAmounts ? "eye.slash" : "eye") { hidesAmounts.toggle() }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button("Arrange accounts", systemImage: "square.grid.2x2") { arranging = true }
                    Button("Add account", systemImage: "plus") { adding = true }
                }
            }
            .sheet(isPresented: $adding) { AccountEditor(account: nil) }
            .sheet(isPresented: $arranging) { AccountsLayoutSheet() }
            .sheet(item: $editing) { AccountEditor(account: $0) }
        }
    }

    private var sortedNote: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Label("iRich sorted \(sortedCount) imported accounts into groups and gave them icons.", systemImage: "wand.and.stars").font(.subheadline)
                HStack(spacing: 20) {
                    Button("Check them") { path.append(AccountsPage.sort) }
                    Button("Looks right") { Layout.shared.animate { sortedCount = 0 } }
                }
                .buttonStyle(.borderless).font(.subheadline.weight(.semibold))
            }
        }
    }

    /// One wide widget, or two narrow ones side by side.
    @ViewBuilder private func widgets(_ row: [AccountWidget]) -> some View {
        if let first = row.first, !first.isSmall {
            WidgetCard(widget: first) { path.append($0) }
                .padding(.vertical, 6)
                .listRowBackground(first.kind == .worth ? AnyView(HeroFill()) : nil)
        } else {
            HStack(spacing: 12) {
                ForEach(row) { widget in
                    WidgetCard(widget: widget) { path.append($0) }
                        .padding(14)
                        .frame(maxWidth: .infinity, minHeight: 150, maxHeight: .infinity, alignment: .topLeading)
                        .background { if widget.kind == .worth { HeroFill() } else { Color(.secondarySystemGroupedBackground) } }
                        .clipShape(RoundedRectangle(cornerRadius: 26))
                }
                if row.count == 1 { Color.clear.frame(maxWidth: .infinity).accessibilityHidden(true) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        }
    }

    private func header(_ name: String, _ list: [Account], isClosed: Bool, total: Decimal, _ base: String, fold: @escaping () -> Void) -> some View {
        Button(action: fold) {
            HStack(spacing: 6) {
                Text(verbatim: name).font(.headline)
                Text(verbatim: "\(list.count)").font(.caption).foregroundStyle(.secondary)
                Image(systemName: "chevron.down").font(.caption2.bold()).foregroundStyle(.secondary).rotationEffect(.degrees(isClosed ? -90 : 0))
                Spacer()
                MoneyText(total, base).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(isClosed ? "Opens the group" : "Folds the group")
    }

    private func tiles(_ list: [Account], _ balances: [UUID: Decimal]) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
            ForEach(list) { account in
                Button { path.append(AccountsPage.account(account.id)) } label: { AccountTile(account: account, balance: balances[account.id] ?? 0) }
                    .buttonStyle(PressStyle())
                    .contextMenu { actions(account) }
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder private func actions(_ account: Account) -> some View {
        Button("Edit", systemImage: "pencil") { editing = account }.tint(.blue)
        Button(account.hidden ? "Show" : "Hide", systemImage: account.hidden ? "eye" : "eye.slash") { set(account) { $0.hidden.toggle() } }.tint(.gray)
        Button("Archive", systemImage: "archivebox") { set(account) { $0.archived = true } }.tint(.orange)
    }

    private func set(_ account: Account, _ change: (inout Account) -> Void) {
        store.change { db in if let i = db.accounts.firstIndex(where: { $0.id == account.id }) { change(&db.accounts[i]) } }
    }

    private func fold(_ name: String, _ closed: Set<String>) {
        Layout.shared.animate { folded = closed.symmetricDifference([name]).sorted().joined(separator: "\n") }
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
                if let shared = store.db.allowance(account.id) {
                    Text("Starts again on \(shared.resets.formatted(.dateTime.day().month()))").font(.caption).foregroundStyle(.secondary)
                } else if let credit = store.db.creditStatus(account.id), credit.statementDue > 0 {
                    HStack(spacing: 3) {
                        MoneyText(credit.statementDue, account.currency)
                        Text("due \(credit.dueDate.formatted(.dateTime.day().month()))")
                    }
                    .font(.caption).foregroundStyle(.secondary)
                } else if !account.note.isEmpty { Text(account.note).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer()
            AccountAmount(account: account, balance: balance, alignment: .trailing)
        }
    }
}

/// What an account holds, and what that is worth in the main currency.
struct AccountAmount: View {
    @Environment(Store.self) private var store
    var account: Account
    var balance: Decimal
    var alignment: HorizontalAlignment

    var body: some View {
        let db = store.db, base = db.settings.baseCurrency
        VStack(alignment: alignment, spacing: 2) {
            // A shared card has no balance of its own, only what is left to spend.
            if let left = db.allowance(account.id)?.left {
                MoneyText(left, account.currency)
                Text("left to spend").font(.caption2).foregroundStyle(.secondary)
            } else {
                MoneyText(balance, account.currency)
                if account.currency != base, balance != 0, db.rate(account.currency) != nil {
                    HStack(spacing: 2) { Text(verbatim: "≈"); MoneyText(db.toBase(balance, account.currency), base) }.font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct AccountTile: View {
    var account: Account
    var balance: Decimal

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            IconBadge(icon: account.icon, color: account.color, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: account.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                AccountAmount(account: account, balance: balance, alignment: .leading).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
        .padding(12)
        .background(Color.named(account.color).opacity(0.10), in: RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }
}

struct NetWorthView: View {
    @Environment(Store.self) private var store
    @State var count = 12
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
    @State private var entry: EntryRequest?
    @State private var plan: InstallmentPlan?
    @State private var repaying = false
    @State private var forgiving = false

    var body: some View {
        if let account = store.db.account(id) {
            let list = store.db.transactions.filter { $0.accountID == id || $0.toAccountID == id }.sorted { $0.date > $1.date }
            RecordList(transactions: list) {
                Section {
                    if let shared = store.db.allowance(id) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Left to spend").font(.subheadline).foregroundStyle(.secondary)
                            if let left = shared.left { MoneyText(left, account.currency).font(.system(.largeTitle, design: .rounded).weight(.semibold)) }
                            if let limit = account.creditLimit, limit > 0 { ProgressView(value: min(max((shared.spent / limit).double, 0), 1)) }
                        }
                        LabeledContent("Spent since it started again") { MoneyText(shared.spent, account.currency) }
                        LabeledContent("Starts again on", value: shared.resets.formatted(date: .abbreviated, time: .omitted))
                    } else { VStack(alignment: .leading, spacing: 4) {
                        Text(account.balanceTitle).font(.subheadline).foregroundStyle(.secondary)
                        MoneyText(store.db.balance(id), account.currency).font(.system(.largeTitle, design: .rounded).weight(.semibold))
                    } }
                    if let credit = store.db.creditStatus(id) {
                        LabeledContent("Statement amount due") { MoneyText(credit.statementDue, account.currency) }
                        LabeledContent("Due date", value: credit.dueDate.formatted(date: .abbreviated, time: .omitted))
                        if let available = credit.available { LabeledContent("Available credit") { MoneyText(available, account.currency) } }
                        if let limit = account.creditLimit, limit > 0 {
                            ProgressView(value: min((credit.outstanding / limit).double, 1)) { Text("\((credit.outstanding / limit).double.formatted(.percent.precision(.fractionLength(0)))) of your limit used").font(.caption) }
                        }
                    }
                    if account.loan != nil { NavigationLink("Repayment plan") { LoanPlanView(id: id) } }
                    if account.type != .allowance { Button("Correct the balance") { actual = store.db.balance(id); reconciling = true } }
                }
                Section {
                    NavigationLink { AccountPeriodsView(id: id) } label: { Label(account.statementDay == nil ? "By month" : "Statements", systemImage: "list.bullet.rectangle.portrait") }
                    if account.type == .creditCard {
                        Button("Pay this card", systemImage: "arrow.down.to.line") { pay(account) }
                        Button("Pay it off in installments", systemImage: "square.stack.3d.up") { startPlan(account) }
                    }
                    if account.type == .receivable || account.type == .payable, store.db.balance(id) != 0 {
                        if let day = account.settleBy { LabeledContent("Pay back by", value: day.formatted(date: .abbreviated, time: .omitted)) }
                        Button("Record a repayment", systemImage: "arrow.left.arrow.right") { repaying = true }
                        Button("Write off the rest", systemImage: "xmark.circle", role: .destructive) { forgiving = true }
                    }
                    Button("Add a record here", systemImage: "plus") { add(account) }
                }
                if list.isEmpty { Section { EmptyNote(title: "No records yet", icon: "tray", text: "Records that use this account appear here.") } }
            }
            .navigationTitle(account.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Edit") { editing = true } }
            .sheet(isPresented: $editing) { AccountEditor(account: account) }
            .sheet(isPresented: $reconciling) { reconcile(account) }
            .sheet(item: $entry) { EntryView(request: $0) }
            .sheet(item: $plan) { InstallmentEditor(plan: $0) }
            .sheet(isPresented: $repaying) { RepaySheet(debt: account) }
            .confirmationDialog(account.type == .payable ? "Write off what you still owe? It counts as income." : "Write off what is still owed to you? It counts as an expense.", isPresented: $forgiving, titleVisibility: .visible) {
                Button("Write off", role: .destructive) { store.change(undo: String(localized: "Debt written off")) { $0.forgive(id) } }
            }
        } else { Color.clear.onAppear { dismiss() } }
    }

    /// Opens a transfer to the card, filled in with what is due.
    private func pay(_ card: Account) {
        let db = store.db, credit = db.creditStatus(id)
        let due = credit.map { $0.statementDue > 0 ? $0.statementDue : $0.outstanding } ?? max(0, -db.balance(id))
        let source = db.account(db.settings.defaultAccountID).flatMap { $0.id == id || $0.archived ? nil : $0 }
            ?? db.openAccounts().first { $0.type == .bank && $0.id != id }
        var t = Transaction(ledgerID: db.settings.defaultLedgerID, kind: .transfer, amount: due, currency: card.currency, date: Date())
        t.accountID = source?.id
        t.toAccountID = id
        t.note = String(localized: "Card payment")
        // A transfer is written in the sender's currency.
        if let source, source.currency != card.currency { t.amount = db.convert(due, from: card.currency, to: source.currency); t.currency = source.currency; t.toAmount = due }
        entry = EntryRequest(transaction: t, isNew: true)
    }

    private func startPlan(_ card: Account) {
        let db = store.db, credit = db.creditStatus(id)
        var new = InstallmentPlan(name: card.name, ledgerID: db.settings.defaultLedgerID, currency: card.currency,
                                  principal: credit?.statementDue ?? max(0, -db.balance(id)), periods: 12, firstDate: Calendar.current.startOfDay(for: Date()))
        new.accountID = id
        new.isCardBill = true
        new.categoryID = db.category(Database.starterID("Interest & fees", .expense))?.id
        plan = new
    }

    private func add(_ account: Account) {
        var t = Transaction(ledgerID: account.ledgerIDs?.first ?? store.db.settings.defaultLedgerID, kind: .expense, amount: 0, currency: account.currency, date: Date())
        t.accountID = id
        entry = EntryRequest(transaction: t, isNew: true)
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
    /// What the name last suggested. Anything the user picks instead stays.
    @State private var guess = AccountGuess("")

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
                    if a.type != .loan, a.type != .allowance {
                        AmountField(title: "Starting balance", value: $a.openingBalance, allowsNegative: true)
                    }
                } footer: { if a.type == .allowance { Text("For a card someone shares with you and pays for. You see what is left of its allowance, and it stays out of your net worth.") } else if a.type != .loan { Text("For money you owe, such as on a credit card, enter a minus sign.") } }
                if a.type == .creditCard { creditSection }
                if a.type == .allowance {
                    Section("Allowance") {
                        OptionalAmountField(title: "Each month", value: $a.creditLimit)
                        DayPicker(title: "Starts again on day", selection: $a.statementDay)
                    }
                }
                if a.type == .receivable || a.type == .payable {
                    Section {
                        Toggle("Pay back by a date", isOn: Binding(get: { a.settleBy != nil }, set: { a.settleBy = $0 ? Calendar.current.startOfDay(for: Date().addingTimeInterval(30 * 86400)) : nil }))
                        if a.settleBy != nil { DatePicker("Pay back by", selection: Binding(get: { a.settleBy ?? Date() }, set: { a.settleBy = Calendar.current.startOfDay(for: $0) }), displayedComponents: .date) }
                    }
                }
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
                LedgerChoices(selection: $a.ledgerIDs)
                Section("Icon and colour") { ColorRow(selection: $a.color); IconGrid(selection: $a.icon, color: a.color, name: a.name) }
                if !isNew { Button("Delete account", role: .destructive) { confirming = true } }
            }
            .navigationTitle(isNew ? "New account" : "Edit account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(!isValid) }
            }
            .onAppear { if a.currency.isEmpty { a.currency = store.db.settings.baseCurrency } }
            .onChange(of: a.name) { _, name in if isNew { follow(name) } }
            .onChange(of: a.type) { old, new in
                if a.icon == old.icon { a.icon = new.icon }
                loan = new == .loan ? loan ?? LoanTerms(principal: 0, annualRate: 3, periods: 12, firstRepayment: Calendar.current.startOfDay(for: Date()),
                                                       method: .equalPayment, ledgerID: store.db.settings.defaultLedgerID) : nil
            }
            .confirmationDialog("Delete this account? Its records stay, but without an account. Archive it instead to keep the balance.", isPresented: $confirming, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { store.change(undo: String(localized: "Deleted \(a.name)")) { $0.deleteAccount(a.id) }; dismiss() }
            }
        }
    }

    /// Fills in the type, icon and colour of a new account as its name is typed.
    private func follow(_ name: String) {
        let new = AccountGuess(name), type = guess.type ?? .bank
        if a.type == type { a.type = new.type ?? .bank }
        if a.icon == guess.icon || a.icon == type.icon || a.icon == a.type.icon { a.icon = new.icon.iconBrand != nil || new.type == a.type ? new.icon : a.type.icon }
        if a.color == guess.color || a.color == "blue" { a.color = new.icon.iconBrand != nil || new.type != nil ? new.color : "blue" }
        if a.group == guess.group { a.group = new.group }
        guess = new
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
        if a.type != .creditCard { a.dueDay = nil; if a.type != .allowance { a.creditLimit = nil; a.statementDay = nil } }
        if a.type != .receivable, a.type != .payable { a.settleBy = nil }
        if a.type == .allowance { a.openingBalance = 0 }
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
