import Charts
import IRichCore
import SwiftUI

struct TransactionDetail: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    var id: UUID
    @State private var editing: EntryRequest?
    @State private var refunding: Transaction?
    @State private var claiming: Transaction?
    @State private var naming = false
    @State private var name = ""
    @State private var confirming = false

    var body: some View {
        NavigationStack {
            if let t = store.db.transaction(id) { content(t) } else { Color.clear.onAppear { dismiss() } }
        }
    }

    private func content(_ t: Transaction) -> some View {
        Form { Group {
            header(t)
            compare(t)
            tiles(t)
            facts(t)
            if !t.photos.isEmpty {
                Section("Photos") {
                    ForEach(t.photos, id: \.self) { name in
                        if let image = Store.photo(name) { Image(uiImage: image).resizable().scaledToFit() }
                    }
                }
            }
            related(t)
            Section {
                if t.kind == .expense, t.claim == .pending { Button("Mark as paid back") { claiming = t } }
                if t.kind == .expense, t.claim == .none { Button("Add to claims") { store.change { $0.batch([id]) { $0.claim = .pending } } } }
                if t.kind == .expense, t.claim != .settled, store.db.refunded(id) < t.net { Button("Record a refund") { refunding = t } }
                if t.refundOf == nil, t.claimOf == nil {
                    Button("Record it again today") { editing = EntryRequest(transaction: t.repeated(on: Date()), isNew: true) }
                    Button("Copy with the same date") { editing = EntryRequest(transaction: t.repeated(on: t.date), isNew: true) }
                    RepeatMenu(t: t)
                    Button("Save as a template") { name = t.payee.isEmpty ? store.db.category(t.categoryID)?.name ?? "" : t.payee; naming = true }
                }
                Button("Delete", role: .destructive) {
                    // Undo puts it back, so only ask when other records would go with it.
                    if store.db.otherParts(of: t).isEmpty, !store.db.transactions.contains(where: { $0.refundOf == id || $0.claimOf == id }) {
                        store.change(undo: String(localized: "Record deleted")) { $0.delete([id]) }
                        dismiss()
                    } else { confirming = true }
                }
            }
        }.listRowBackground(Color.cardRow) }
        .listLook()
        .navigationTitle("Record")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            ToolbarItem(placement: .primaryAction) { SharePictureButton(t: t) }
            ToolbarItem(placement: .primaryAction) { Button("Edit") { editing = EntryRequest(transaction: t, isNew: false) }.disabled(t.isLocked) }
        }
        .sheet(item: $editing) { EntryView(request: $0) }
        .sheet(item: $refunding) { RefundSheet(expense: $0) }
        .sheet(item: $claiming) { ClaimSheet(expense: $0) }
        .alert("Template name", isPresented: $naming) {
            TextField("Name", text: $name)
            Button("Save") { saveTemplate(t) }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete this record? Its refunds and claim payments are deleted too.", isPresented: $confirming, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { store.change(undo: String(localized: "Record deleted")) { $0.delete([id]) }; dismiss() }
            let others = store.db.otherParts(of: t)
            if !others.isEmpty {
                Button("Delete every part of this payment", role: .destructive) {
                    store.change(undo: String(localized: "Payment deleted")) { $0.delete(Set(others.map(\.id) + [id])) }
                    dismiss()
                }
            }
        }
    }

    private func saveTemplate(_ t: Transaction) {
        var clean = t
        clean.splitID = nil; clean.source = nil; clean.sourceID = nil; clean.sourceIndex = nil; clean.accountAmount = nil; clean.photos = []
        if clean.claim == .settled { clean.claim = .none }
        var template = Template(name: name.isEmpty ? "Template" : name, transaction: clean)
        template.order = store.db.templates.count
        store.change { $0.templates.append(template) }
    }

    /// The card at the top: the icon, what it is, the amount and its marks, on the page's accent colour.
    @ViewBuilder private func header(_ t: Transaction) -> some View {
        let db = store.db
        let mark = badge(t)
        let name = t.kind == .transfer ? "\(db.account(t.accountID)?.name ?? "") → \(db.account(t.toAccountID)?.name ?? "")" : db.categoryPath(t.categoryID)
        Section {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    IconBadge(icon: mark.0, color: mark.1, size: 50, style: .solid)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t.kind.title).font(.subheadline).opacity(0.85)
                        Text(verbatim: name).font(.title3.weight(.semibold)).lineLimit(2)
                    }
                }
                MoneyText(t.net, t.currency)
                    .font(.system(size: 40, weight: .semibold, design: .rounded))
                    .lineLimit(1).minimumScaleFactor(0.5)
                if t.claim == .pending || t.claim == .settled || t.excludeFromStats || t.excludeFromBudget {
                    HStack(spacing: 6) {
                        if t.claim == .pending { chip("To claim") }
                        if t.claim == .settled { chip("Paid back") }
                        if t.excludeFromStats { chip("Excluded from income/expense") }
                        if t.excludeFromBudget { chip("Excluded from budget") }
                    }
                }
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 6)
            .listRowBackground(HeroFill())
        }
    }

    private func chip(_ key: LocalizedStringKey) -> some View {
        Text(key)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(.white.opacity(0.22), in: Capsule())
    }

    private func badge(_ t: Transaction) -> (String, String) {
        if t.kind == .transfer { return ("arrow.left.arrow.right", "gray") }
        if t.refundOf != nil { return ("arrow.uturn.backward", "gray") }
        if t.claimOf != nil { return ("person.badge.clock", "gray") }
        let category = store.db.category(t.categoryID)
        return (category?.icon ?? "questionmark", category?.color ?? "gray")
    }

    /// Other records in the same category, with this one shown among them.
    private func peers(_ t: Transaction) -> [Transaction] {
        guard t.kind != .transfer, t.categoryID != nil else { return [] }
        return store.db.transactions
            .filter { $0.categoryID == t.categoryID && $0.kind == t.kind && $0.refundOf == nil && $0.claimOf == nil }
            .sorted { $0.date < $1.date }
    }

    /// A small chart of the last records in this category, with their average, and the figures beside it.
    @ViewBuilder private func compare(_ t: Transaction) -> some View {
        let db = store.db
        let base = db.settings.baseCurrency
        let all = peers(t)
        let others = all.filter { $0.id != t.id }
        let mine = db.toBase(t.net, t.currency)
        let average = others.isEmpty ? Decimal(0) : others.reduce(Decimal(0)) { $0 + db.toBase($1.net, $1.currency) } / Decimal(others.count)
        let largest = all.map { db.toBase($0.net, $0.currency) }.max() ?? 0
        let month = all.filter { Calendar.current.isDate($0.date, equalTo: t.date, toGranularity: .month) }.reduce(Decimal(0)) { $0 + db.toBase($1.net, $1.currency) }
        if t.kind != .transfer, t.categoryID != nil {
            Section("Same category") {
                VStack(alignment: .leading, spacing: 14) {
                    if others.isEmpty {
                        Text("No other records in this category yet.").font(.footnote).foregroundStyle(.secondary)
                    } else {
                        HStack(alignment: .top) {
                            Figure("Average", average, base)
                            Spacer(minLength: 8)
                            Figure("Largest", largest, base)
                            Spacer(minLength: 8)
                            Figure("This month", month, base)
                        }
                        if average > 0 {
                            let share = abs(mine / average - 1).double.formatted(.percent.precision(.fractionLength(0)))
                            if mine > average {
                                Text("\(share) above average").font(.footnote).foregroundStyle(.secondary)
                            } else if mine < average {
                                Text("\(share) below average").font(.footnote).foregroundStyle(.secondary)
                            } else {
                                Text("Same as average").font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        Chart {
                            ForEach(Array(all.suffix(12))) { r in
                                BarMark(x: .value("Date", r.date, unit: .day), y: .value("Amount", db.toBase(r.net, r.currency).double))
                                    .foregroundStyle(r.id == t.id ? Layout.shared.accentColor : Color.secondary.opacity(0.35))
                                    .cornerRadius(4)
                            }
                            if average > 0 {
                                RuleMark(y: .value("Average", average.double))
                                    .foregroundStyle(.secondary)
                                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                            }
                        }
                        .chartXAxis(.hidden)
                        .frame(height: 120)
                    }
                }
                .padding(.vertical, 6)
            }
        }
    }

    private struct Tile: Identifiable {
        var id: Int
        var title: LocalizedStringKey
        var value: String
        var symbol: String
    }

    /// The main facts as tiles, two to a row.
    private func tileItems(_ t: Transaction) -> [Tile] {
        let db = store.db
        var items: [Tile] = [
            Tile(id: 0, title: t.kind == .transfer ? "From" : "Account", value: db.account(t.accountID)?.name ?? String(localized: "None"), symbol: "creditcard"),
        ]
        if t.kind == .transfer {
            items.append(Tile(id: 1, title: "To", value: db.account(t.toAccountID)?.name ?? String(localized: "None"), symbol: "arrow.right.circle"))
        } else {
            items.append(Tile(id: 1, title: "Category", value: db.categoryPath(t.categoryID), symbol: "tag"))
        }
        items += [
            Tile(id: 2, title: "Date", value: t.date.formatted(date: .abbreviated, time: .omitted), symbol: "calendar"),
            Tile(id: 3, title: "Time", value: t.date.formatted(date: .omitted, time: .shortened), symbol: "clock"),
            Tile(id: 4, title: "Ledger", value: db.ledger(t.ledgerID)?.name ?? "", symbol: "book.closed"),
        ]
        return items
    }

    @ViewBuilder private func tiles(_ t: Transaction) -> some View {
        let items = tileItems(t)
        Section {
            VStack(spacing: 10) {
                ForEach(0..<(items.count + 1) / 2, id: \.self) { row in
                    HStack(spacing: 10) {
                        tile(items[row * 2])
                        if row * 2 + 1 < items.count { tile(items[row * 2 + 1]) } else { Color.clear.frame(maxWidth: .infinity) }
                    }
                }
            }
            .padding(.vertical, 4)
            .listRowBackground(Color.clear)
        }
    }

    private func tile(_ item: Tile) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: item.symbol).font(.subheadline).foregroundStyle(Layout.shared.accentColor)
            Text(item.title).font(.caption).foregroundStyle(.secondary)
            Text(verbatim: item.value).font(.subheadline.weight(.semibold)).lineLimit(2).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.cardFill, in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func facts(_ t: Transaction) -> some View {
        let db = store.db
        Section {
            if let received = t.toAmount, let to = db.account(t.toAccountID) { LabeledContent("Received") { MoneyText(received, to.currency) } }
            if t.discount > 0 { LabeledContent("Discount") { MoneyText(t.discount, t.currency) } }
            if t.fee > 0 { LabeledContent("Fee") { MoneyText(t.fee, t.currency) } }
            let early = [db.account(t.accountID), db.account(t.toAccountID)].compactMap { $0 }.filter { a in a.startDate.map { t.date < $0 } ?? false }
            if !early.isEmpty { Text("From before the starting day of \(early.map(\.name).joined(separator: ", ")), so it doesn't change that balance.").font(.footnote).foregroundStyle(.secondary) }
            if let account = db.account(t.accountID), account.currency != t.currency, let moved = db.movements(of: t).first?.amount {
                LabeledContent("Amount in \(account.currency)") { MoneyText(abs(moved), account.currency) }
            }
        }
        if !(t.payee + t.note + t.place).isEmpty || !t.tags.isEmpty || t.excludeFromStats || t.excludeFromBudget {
            Section {
                if !t.payee.isEmpty { LabeledContent("Payee", value: t.payee) }
                if !t.note.isEmpty { Text(t.note) }
                if !t.tags.isEmpty { LabeledContent("Tags", value: t.tags.map { "#\($0)" }.joined(separator: " ")) }
                if !t.place.isEmpty {
                    if let link = t.mapsLink { Link(destination: link) { LabeledContent("Place") { HStack { Text(t.place); Image(systemName: "map") } } } } else { LabeledContent("Place", value: t.place) }
                }
                if t.excludeFromStats { Text("Excluded from income/expense").foregroundStyle(.secondary) }
                if t.excludeFromBudget { Text("Excluded from budget").foregroundStyle(.secondary) }
            }
        }
    }

    @ViewBuilder private func related(_ t: Transaction) -> some View {
        let linked = store.db.transactions.filter { $0.refundOf == id || $0.claimOf == id || ($0.source == .claimDifference && $0.sourceID == id) }
        let origin = store.db.transaction(t.refundOf ?? t.claimOf)
        let parts = store.db.otherParts(of: t)
        if !parts.isEmpty {
            Section("Paid together") {
                ForEach(parts) { TransactionRow(t: $0, showsDate: true) }
                LabeledContent("Total") { MoneyText(parts.reduce(t.net) { $0 + $1.net }, t.currency) }
            }
        }
        if !linked.isEmpty || origin != nil {
            Section("Linked records") {
                if let origin { TransactionRow(t: origin, showsDate: true) }
                ForEach(linked) { TransactionRow(t: $0, showsDate: true) }
            }
        }
    }
}

struct RefundSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    var expense: Transaction
    @State private var amount: Decimal = 0
    @State private var account: UUID?
    @State private var date = Date()
    @State private var arrived: Decimal?

    private var most: Decimal { expense.net - store.db.refunded(expense.id) }

    var body: some View {
        NavigationStack {
            Form { Group {
                Section {
                    AmountField(title: "Refund (\(expense.currency))", value: $amount)
                    AccountPicker(title: "Received into", selection: $account)
                    ForeignAmountField(currency: expense.currency, account: account, value: $arrived)
                    DatePicker("Date", selection: $date, in: expense.date...max(Date(), expense.date))
                } footer: { Text("Up to \(most.money(expense.currency)). A refund lowers the spending in the original category.") }
            }.listRowBackground(Color.cardRow) }
            .listLook()
            .navigationTitle("Refund")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        store.change { $0.refund(expense.id, amount: amount, to: account, date: date, accountAmount: store.db.account(account)?.currency == expense.currency ? nil : arrived) }
                        dismiss()
                    }
                    .disabled(amount <= 0 || amount > most)
                }
            }
            .onAppear { amount = most; account = expense.accountID }
        }
        .presentationDetents([.medium, .large])
    }
}

struct ClaimSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    var expense: Transaction
    @State private var amount: Decimal = 0
    @State private var account: UUID?
    @State private var date = Date()
    @State private var keep = true
    @State private var arrived: Decimal?

    private var owed: Decimal { expense.net - store.db.refunded(expense.id) }

    var body: some View {
        NavigationStack {
            Form { Group {
                ClaimFacts(expense: expense)
                Section {
                    AmountField(title: "Received (\(expense.currency))", value: $amount)
                    AccountPicker(title: "Received into", selection: $account)
                    ForeignAmountField(currency: expense.currency, account: account, value: $arrived)
                    DatePicker("Date", selection: $date, in: min(expense.date, Date())...Date())
                }
                if amount > 0, amount < owed {
                    Section {
                        Picker("The other \((owed - amount).money(expense.currency))", selection: $keep) {
                            Text("Still to claim").tag(true)
                            Text("Count as my expense").tag(false)
                        }
                        .pickerStyle(.inline)
                    }
                } else if amount > owed {
                    Section { Text("The extra \((amount - owed).money(expense.currency)) will be recorded as income.").foregroundStyle(.secondary) }
                }
            }.listRowBackground(Color.cardRow) }
            .listLook()
            .navigationTitle("Claim received")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        store.change { $0.settleClaim(expense.id, received: amount, to: account, shortfall: keep ? .keepPending : .recordExpense, date: max(date, expense.date), accountAmount: store.db.account(account)?.currency == expense.currency ? nil : arrived) }
                        dismiss()
                    }
                    .disabled(amount <= 0)
                }
            }
            .onAppear { amount = owed; account = expense.accountID }
        }
        .presentationDetents([.large])
    }
}

/// Asks what really arrived when money comes back in another currency than the account's.
struct ForeignAmountField: View {
    @Environment(Store.self) private var store
    var currency: String
    var account: UUID?
    @Binding var value: Decimal?

    var body: some View {
        if let account = store.db.account(account), account.currency != currency {
            OptionalAmountField(title: "Arrived in \(account.currency), if you know", value: $value)
        }
    }
}
