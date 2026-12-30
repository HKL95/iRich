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
            Section {
                VStack(spacing: 6) {
                    Text(t.kind.title).font(.subheadline).foregroundStyle(.secondary)
                    MoneyText(t.net, t.currency).font(.system(.largeTitle, design: .rounded).weight(.semibold))
                }
                .frame(maxWidth: .infinity)
            }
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
                    Button("Save as a template") { name = t.payee.isEmpty ? store.db.category(t.categoryID)?.name ?? "" : t.payee; naming = true }
                }
                Button("Delete", role: .destructive) { confirming = true }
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

    @ViewBuilder private func facts(_ t: Transaction) -> some View {
        let db = store.db
        Section {
            if t.kind != .transfer { LabeledContent("Category", value: db.categoryPath(t.categoryID)) }
            LabeledContent(t.kind == .transfer ? "From" : "Account", value: db.account(t.accountID)?.name ?? String(localized: "None"))
            if t.kind == .transfer { LabeledContent("To", value: db.account(t.toAccountID)?.name ?? String(localized: "None")) }
            if let received = t.toAmount, let to = db.account(t.toAccountID) { LabeledContent("Received") { MoneyText(received, to.currency) } }
            LabeledContent("Date", value: t.date.formatted(date: .long, time: .shortened))
            LabeledContent("Ledger", value: db.ledger(t.ledgerID)?.name ?? "")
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
