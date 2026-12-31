import Charts
import IRichCore
import SwiftUI

private struct LedgerPick: Identifiable { var id: UUID }

private enum AccountsPage: Hashable { case account(UUID), group(String, [UUID]), types }

struct AccountsView: View {
    @Environment(Store.self) private var store
    @State private var page: AccountsPage?
    @State private var adding = false
    @State private var showHidden = false
    @State private var text = ""
    @State private var editing: Account?
    @State private var arranging = false
    @AppStorage("hideAmounts") private var hidesAmounts = false
    /// Headings the user folded away, one per line.
    @AppStorage("foldedGroups") private var folded = ""
    /// How many accounts iRich sorted by itself, until the user has seen it.
    @AppStorage("sortedCount") private var sortedCount = 0
    @AppStorage("accountsStyle") private var style = AccountsStyle.compact
    @AppStorage("accountsGroupedBy") private var grouping = AssetGrouping.heading
    @AppStorage("accountsSortedBy") private var sort = AssetSort.own
    @State private var problem: String?
    @State private var choosingStyle = false
    @AppStorage("accountsAllLedgers") private var allLedgers = false
    /// The ledger whose tick list is open. The sheet is built from it, so it is never empty.
    @State private var choosing: LedgerPick?

    /// The page follows the ledger chosen for records, unless the user asked for all. With one ledger there is nothing to choose.
    private var ledger: UUID? {
        allLedgers || store.db.ledgers.filter { !$0.archived }.count < 2 ? nil : store.db.settings.defaultLedgerID
    }

    var body: some View {
        NavigationStack {
            let db = store.db.scoped(to: ledger), base = db.settings.baseCurrency
            let balances = db.balances()
            let searching = !text.isEmpty
            let visible = db.accounts.filter { !$0.archived && (showHidden || searching || !$0.hidden) && (!searching || $0.name.localizedCaseInsensitiveContains(text) || $0.heading.localizedCaseInsensitiveContains(text) || $0.note.localizedCaseInsensitiveContains(text)) }.sorted { $0.order < $1.order }
            let groups = AccountGroup.all(visible, by: grouping, sort: sort, balances, in: db), closed = Set(folded.split(separator: "\n").map(String.init))
            let trends = style != .tiles && style != .wallet ? [:] : db.accountTrends(months: 6)
            List { Group {
                if !searching {
                    PanelRow()
                    if sortedCount > 0 { sortedNote }
                    CardRows(board: .accounts)
                }
                if !visible.isEmpty {
                    Section { AccountsBar(style: style, grouping: $grouping, sort: $sort, chooseStyle: { choosingStyle = true }, arrange: arrange).listRowInsets(EdgeInsets()).listRowBackground(Color.clear) }
                }
                if style == .pie || style == .blocks, !visible.isEmpty {
                    AccountsSplitSection(accounts: visible, grouping: grouping, balances: balances, isPie: style == .pie) { page = .account($0) }
                        .listRowBackground(Color.cardRow)
                }
                if style == .pies, !visible.isEmpty { pies(groups, visible, balances) }
                let most = style != .bars ? 0 : visible.map { $0.type == .allowance || db.rate($0.currency) == nil ? 0 : abs(db.toBase(balances[$0.id] ?? 0, $0.currency)) }.max() ?? 0
                ForEach(style == .compact ? groups : []) { group in
                    Section {
                        CompactGroup(group: group, balances: balances, isClosed: closed.contains(group.name) && !searching, fold: { fold(group.name, closed) },
                                     open: { page = .account($0) }) { menu($0) }
                    }
                }
                ForEach(style.isOnePicture || style == .compact ? [] : groups) { group in
                    let isRows = style == .list || style == .bars
                    let isClosed = closed.contains(group.name) && !searching
                    Section {
                        GroupHeader(group: group, currency: base, isClosed: isClosed) { fold(group.name, closed) }
                            .listRowBackground(isRows ? Color.cardRow : Color.clear)
                            .listRowInsets(isRows ? nil : EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
                            .listRowSeparator(isRows ? .automatic : .hidden)
                        if !isClosed {
                            Group {
                                switch style {
                                case .tiles: tiles(group.accounts, balances, trends)
                                case .wallet: wallet(group.accounts, balances, trends)
                                case .bars: bars(group.accounts, balances, most).listRowBackground(Color.cardRow)
                                default: rows(group.accounts, balances).listRowBackground(Color.cardRow)
                                }
                            }
                        }
                    }
                }
                if let ledger, db.accounts.allSatisfy(\.archived), !searching {
                    ContentUnavailableView {
                        Label("No accounts in this ledger", systemImage: "book.closed")
                    } actions: { Button("Choose accounts") { choosing = LedgerPick(id: ledger) } }
                }
                if visible.isEmpty, searching { ContentUnavailableView.search(text: text) }
                if db.accounts.contains(where: { $0.hidden && !$0.archived }) { Toggle("Show hidden accounts", isOn: $showHidden).listRowBackground(Color.cardRow) }
                let archived = db.accounts.filter(\.archived)
                if !archived.isEmpty {
                    Section("Archived") {
                        ForEach(archived) { a in NavigationLink { AccountDetail(id: a.id) } label: { AccountRow(account: a, balance: balances[a.id] ?? 0) } }
                    }
                    .listRowBackground(Color.cardRow)
                }
            }.listRowBackground(Color.cardRow) }
            .listLook()
            .panelBar()
            .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Search accounts")
            .animation(Layout.shared.motion, value: visible.map(\.id))
            .navigationTitle("Accounts")
            .navigationBarTitleDisplayMode(.inline)
            .cardBoard(.accounts)
            .navigationDestination(item: $page) { page in
                switch page {
                case .account(let id): AccountDetail(id: id)
                case .group(let name, let ids): AccountGroupPage(name: name, ids: ids)
                case .types: AccountTypesView().onDisappear { sortedCount = 0 }
                }
            }
            .toolbar {
                if store.db.ledgers.filter({ !$0.archived }).count > 1 { ToolbarItem(placement: .principal) { ledgerMenu } }
                ToolbarItem(placement: .topBarLeading) {
                    Button(hidesAmounts ? "Show amounts" : "Hide amounts", systemImage: hidesAmounts ? "eye.slash" : "eye") { hidesAmounts.toggle() }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    AddCardButton(board: .accounts)
                    Button("Add account", systemImage: "plus") { adding = true }
                }
            }
            .sheet(item: $choosing) { LedgerAccountsView(ledger: $0.id) }
            .sheet(isPresented: $arranging) { AccountArrangeView(ledger: ledger) }
            .sheet(isPresented: $choosingStyle) { AccountsStylePicker(style: $style, accounts: visible, grouping: grouping) }
            .sheet(isPresented: $adding) { AccountEditor(account: nil) }
            .sheet(item: $editing) { AccountEditor(account: $0) }
            .alert("Not moved", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) { Button("OK") {} } message: { Text(problem ?? "") }
            .task(id: db.brandsInUse) { await Logos.shared.want(db.brandsInUse) }
        }
        .environment(\.accountLedger, ledger)
    }

    /// The page then shows what was arranged: the user's types, in the user's order.
    private func arrange() {
        grouping = .heading
        sort = .own
        arranging = true
    }

    private var ledgerMenu: some View {
        let current = store.db.ledger(ledger)
        return Menu {
            Picker("Ledger", selection: Binding(get: { ledger }, set: { id in
                allLedgers = id == nil
                if let id { store.change { $0.settings.defaultLedgerID = id } }
            })) {
                Label("All ledgers", systemImage: "books.vertical").tag(UUID?.none)
                ForEach(store.db.ledgers.filter { !$0.archived }) { IconLabel($0.name, $0.icon).tag(Optional($0.id)) }
            }
            if let ledger {
                Divider()
                Button("Choose accounts", systemImage: "checklist") { choosing = LedgerPick(id: ledger) }
            }
        } label: {
            HStack(spacing: 6) {
                IconImage(icon: current?.icon ?? "books.vertical").frame(maxWidth: 20, maxHeight: 20)
                Text(verbatim: current?.name ?? String(localized: "All ledgers")).fontWeight(.semibold).lineLimit(1).frame(maxWidth: 140)
                Image(systemName: "chevron.down").font(.caption2.bold())
            }
            .fixedSize()
        }
        .accessibilityIdentifier("accounts-ledger")
    }

    private var sortedNote: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Label("iRich sorted \(sortedCount) imported accounts into groups and gave them icons.", systemImage: "wand.and.stars").font(.subheadline)
                HStack(spacing: 20) {
                    Button("Check them") { page = .types }
                    Button("Looks right") { Layout.shared.animate { sortedCount = 0 } }
                }
                .buttonStyle(.borderless).font(.subheadline.weight(.semibold))
            }
        }
        .listRowBackground(Color.cardRow)
    }

    private func rows(_ list: [Account], _ balances: [UUID: Decimal]) -> some View {
        // Any other order comes from the accounts themselves, so dragging would do nothing.
        let reorder: ((IndexSet, Int) -> Void)? = grouping != .heading || sort != .own ? nil : { from, to in
            var ids = list.map(\.id)
            ids.move(fromOffsets: from, toOffset: to)
            store.change { $0.arrange(ids, in: ledger) }
        }
        return ForEach(list) { account in
            NavigationLink { AccountDetail(id: account.id) } label: { AccountRow(account: account, balance: balances[account.id] ?? 0) }
                .accessibilityIdentifier("account-\(account.name)")
                .swipeActions(edge: .trailing) { actions(account) }
                .contextMenu { menu(account) }
        }
        .onMove(perform: reorder)
    }

    private func bars(_ list: [Account], _ balances: [UUID: Decimal], _ most: Decimal) -> some View {
        ForEach(list) { account in
            NavigationLink { AccountDetail(id: account.id) } label: { AccountBar(account: account, balance: balances[account.id] ?? 0, most: most) }
                .accessibilityIdentifier("account-\(account.name)")
                .swipeActions(edge: .trailing) { actions(account) }
                .contextMenu { menu(account) }
        }
    }

    private func pies(_ groups: [AccountGroup], _ visible: [Account], _ balances: [UUID: Decimal]) -> some View {
        Section {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                // Cards someone else pays hold no money of the user's own.
                ForEach(groups.filter { !$0.accounts.allSatisfy { $0.type == .allowance } }) { group in
                    Button { page = .group(group.name, group.accounts.map(\.id)) } label: { GroupPie(group: group, balances: balances) }
                        .buttonStyle(PressStyle())
                        .accessibilityIdentifier("pie-\(group.name)")
                }
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        } footer: {
            let db = store.db, owned = db.split(visible, by: .account, balances: balances), owed = db.split(visible, by: .account, side: .owed, balances: balances)
            SplitNote(split: AccountSplit(parts: owned.parts + owed.parts, unrated: owned.unrated + owed.unrated, uncounted: owned.uncounted + owed.uncounted))
        }
    }

    private func tiles(_ list: [Account], _ balances: [UUID: Decimal], _ trends: [UUID: [Double]]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
            ForEach(list) { account in
                Button { page = .account(account.id) } label: { AccountTile(account: account, balance: balances[account.id] ?? 0, trend: trends[account.id] ?? []) }
                    .buttonStyle(PressStyle())
                    .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 22))
                    .contextMenu { menu(account) }
                    .accessibilityIdentifier("account-\(account.name)")
            }
        }
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
    }

    private func wallet(_ list: [Account], _ balances: [UUID: Decimal], _ trends: [UUID: [Double]]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 12) {
                ForEach(list) { account in
                    Button { page = .account(account.id) } label: { WalletCard(account: account, balance: balances[account.id] ?? 0, trend: trends[account.id] ?? []) }
                        .buttonStyle(PressStyle())
                        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 20))
                        .contextMenu { menu(account) }
                        .accessibilityIdentifier("account-\(account.name)")
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollClipDisabled()
        .frame(height: 162)
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
    }

    @ViewBuilder private func menu(_ account: Account) -> some View {
        Button("Arrange", systemImage: "arrow.up.arrow.down", action: arrange)
        Menu("Move to…", systemImage: "folder") { HomeChoices { home in Layout.shared.animate { problem = moveAccounts([account.id], to: home, in: store) } } }
        actions(account)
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
    /// On a coloured card everything stays white.
    var isOnColor = false

    var body: some View {
        let db = store.db, base = db.settings.baseCurrency
        VStack(alignment: alignment, spacing: 2) {
            // A shared card has no balance of its own, only what is left to spend.
            if let left = db.allowance(account.id)?.left {
                MoneyText(left, account.currency)
                Text("left to spend").font(.caption2).foregroundStyle(isOnColor ? AnyShapeStyle(.white.opacity(0.85)) : AnyShapeStyle(.secondary))
            } else {
                MoneyText(balance, account.currency)
                if account.currency != base, balance != 0, db.rate(account.currency) != nil {
                    HStack(spacing: 2) { Text(verbatim: "≈"); MoneyText(db.toBase(balance, account.currency), base) }.font(.caption2).foregroundStyle(isOnColor ? AnyShapeStyle(.white.opacity(0.85)) : AnyShapeStyle(.secondary))
                }
                // A wallet card has a fixed height, so it has room for one price.
                if account.tracksPrices { HoldingTicks(account: account, alignment: alignment, isOnColor: isOnColor, limit: isOnColor ? 1 : 2) }
            }
        }
    }
}

struct NetWorthView: View {
    @ScopedData private var scoped
    @State var count = 12
    @State private var picked: Date?

    var body: some View {
        let history = scoped.netWorthHistory(.month, count: count), base = scoped.settings.baseCurrency
        let chosen = picked.flatMap { p in history.last { $0.date <= p } } ?? history.last
        List { Group {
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
        }.listRowBackground(Color.cardRow) }
        .listLook()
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
                        MoneyText(store.db.balance(id) + store.db.liveHoldingsValue(id), account.currency).font(.system(.largeTitle, design: .rounded).weight(.semibold))
                        if account.tracksPrices { HStack(spacing: 4) { Text("Recorded balance"); MoneyText(store.db.balance(id), account.currency) }.font(.caption).foregroundStyle(.secondary) }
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
                if account.tracksPrices { HoldingsSection(account: account) }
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
            Form { Group {
                Section {
                    AmountField(title: "Actual balance (\(account.currency))", value: $actual, allowsNegative: true)
                    Toggle("Count the difference as income/expense", isOn: $count)
                } footer: { Text("If you owe money on this account, enter a minus sign. iRich records the difference as a balance adjustment.") }
            }.listRowBackground(Color.cardRow) }
            .listLook()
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
    @State private var tracks: Bool
    @State private var holdings: [Holding]
    @State private var confirming = false
    /// What the name last suggested. Anything the user picks instead stays.
    @State private var guess = AccountGuess("")
    @State private var naming = false
    @State private var newType = ""

    /// The type the account sits under, whether iRich's or the user's own.
    private var home: Binding<AccountHome> {
        Binding(get: { a.home }, set: { new in
            switch new {
            case .type(let type): a.group = ""; a.type = type
            case .kind(let name):
                a.group = name
                if !a.hasTerms, let type = store.db.kind(name)?.worksLike { a.type = type }
            }
        })
    }

    init(account: Account?) {
        isNew = account == nil
        _a = State(initialValue: account ?? Account(name: "", type: .bank, currency: "", color: "blue"))
        _loan = State(initialValue: account?.loan)
        _tracks = State(initialValue: account?.tracksPrices ?? false)
        _holdings = State(initialValue: account?.holdingList ?? [])
    }

    var body: some View {
        NavigationStack {
            Form { Group {
                Section {
                    TextField("Name", text: $a.name)
                    Picker("Type", selection: home) {
                        let kinds = store.db.kinds, extra = !a.group.isEmpty && !kinds.contains { $0.name == a.group }
                        if !kinds.isEmpty || extra {
                            Section("My types") {
                                ForEach(kinds) { IconLabel($0.name, $0.icon).tag(AccountHome.kind($0.name)) }
                                if extra { Text(verbatim: a.group).tag(AccountHome.kind(a.group)) }
                            }
                        }
                        Section("Types") {
                            // The type of a loan is fixed once it has terms, but it can still move under a type of the user's own.
                            ForEach(AccountType.allCases.filter { isNew || a.loan == nil || $0 == .loan }, id: \.self) { Label($0.title, systemImage: $0.icon).tag(AccountHome.type($0)) }
                        }
                    }
                    if !a.group.isEmpty {
                        Picker("Works like", selection: $a.type) { ForEach(AccountType.allCases, id: \.self) { Label($0.title, systemImage: $0.icon).tag($0) } }.disabled(!isNew && a.loan != nil)
                    }
                    Button("New type", systemImage: "plus") { newType = ""; naming = true }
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
                if a.type == .investment { HoldingsFields(tracks: $tracks, holdings: $holdings, currency: a.currency) }
                Section {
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
            }.listRowBackground(Color.cardRow) }
            .listLook()
            .navigationTitle(isNew ? "New account" : "Edit account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(!isValid) }
            }
            .alert("New type", isPresented: $naming) {
                TextField("Name of the type", text: $newType)
                Button("Cancel", role: .cancel) {}
                Button("Add") { let name = newType.trimmingCharacters(in: .whitespaces); if !name.isEmpty { a.group = name } }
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
        if a.type == .investment {
            a.holdings = holdings.map { Holding(symbol: $0.symbol, quantity: $0.quantity, costPerUnit: $0.costPerUnit) }.filter { !$0.symbol.isEmpty }
            a.livePrices = tracks ? true : nil
        } else { a.holdings = nil; a.livePrices = nil }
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
            List { Group {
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
            }.listRowBackground(Color.cardRow) }
            .listLook()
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
            Form { Group {
                AmountField(title: "New yearly interest rate (%)", value: $rate)
                DatePicker("Starts on", selection: $from, displayedComponents: .date)
            }.listRowBackground(Color.cardRow) }
            .listLook()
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
            Form { Group {
                Section {
                    LabeledContent("Left to divide", value: gap.money(currency))
                    if isCustom { Button("Go back to the calculated plan") { save(nil); dismiss() } }
                } footer: { Text("The amounts must add up to \(total.money(currency)).") }
                Section { ForEach(values.indices, id: \.self) { i in AmountField(title: "Payment \(i + 1)", value: $values[i]) } }
            }.listRowBackground(Color.cardRow) }
            .listLook()
            .navigationTitle("Principal in each payment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save(values); dismiss() }.disabled(gap != 0) }
            }
        }
    }
}
