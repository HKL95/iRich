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
        Form {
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
                if t.kind == .expense, t.claim == .pending { Button("Record a reimbursement") { claiming = t } }
                if t.kind == .expense, t.claim == .none { Button("Mark as to be reimbursed") { store.change { $0.batch([id]) { $0.claim = .pending } } } }
                if t.kind == .expense, t.claim != .settled, store.db.refunded(id) < t.net { Button("Record a refund") { refunding = t } }
                if t.refundOf == nil, t.claimOf == nil {
                    Button("Record it again today") {
                        var copy = t
                        copy.id = UUID(); copy.date = Date(); copy.source = nil; copy.sourceID = nil; copy.sourceIndex = nil
                        copy.accountAmount = nil; copy.claim = .none; copy.photos = []
                        editing = EntryRequest(transaction: copy, isNew: true)
                    }
                    Button("Save as a template") { name = t.payee.isEmpty ? store.db.category(t.categoryID)?.name ?? "" : t.payee; naming = true }
                }
                Button("Delete", role: .destructive) { confirming = true }
            }
        }
        .navigationTitle("Record")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            ToolbarItem(placement: .primaryAction) { SharePictureButton(t: t) }
            ToolbarItem(placement: .primaryAction) { Button("Edit") { editing = EntryRequest(transaction: t, isNew: false) }.disabled(t.claim == .settled || t.claimOf != nil) }
        }
        .sheet(item: $editing) { EntryView(request: $0) }
        .sheet(item: $refunding) { RefundSheet(expense: $0) }
        .sheet(item: $claiming) { ClaimSheet(expense: $0) }
        .alert("Template name", isPresented: $naming) {
            TextField("Name", text: $name)
            Button("Save") { saveTemplate(t) }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete this record? Refunds and reimbursements linked to it are deleted too.", isPresented: $confirming, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { store.change { $0.delete([id]) }; dismiss() }
        }
    }

    private func saveTemplate(_ t: Transaction) {
        var clean = t
        clean.source = nil; clean.sourceID = nil; clean.sourceIndex = nil; clean.accountAmount = nil; clean.photos = []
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
        }
        if !(t.payee + t.note + t.place).isEmpty || !t.tags.isEmpty || t.excludeFromStats || t.excludeFromBudget {
            Section {
                if !t.payee.isEmpty { LabeledContent("Payee", value: t.payee) }
                if !t.note.isEmpty { Text(t.note) }
                if !t.tags.isEmpty { LabeledContent("Tags", value: t.tags.map { "#\($0)" }.joined(separator: " ")) }
                if !t.place.isEmpty { LabeledContent("Place", value: t.place) }
                if t.excludeFromStats { Text("Left out of income and expense").foregroundStyle(.secondary) }
                if t.excludeFromBudget { Text("Left out of budgets").foregroundStyle(.secondary) }
            }
        }
    }

    @ViewBuilder private func related(_ t: Transaction) -> some View {
        let linked = store.db.transactions.filter { $0.refundOf == id || $0.claimOf == id || ($0.source == .claimDifference && $0.sourceID == id) }
        let origin = store.db.transaction(t.refundOf ?? t.claimOf)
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

    private var most: Decimal { expense.net - store.db.refunded(expense.id) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    AmountField(title: "Refund (\(expense.currency))", value: $amount)
                    AccountPicker(title: "Paid into", selection: $account)
                    DatePicker("Date", selection: $date)
                } footer: { Text("Up to \(most.money(expense.currency)). A refund lowers the spending in the original category.") }
            }
            .navigationTitle("Refund")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        store.change { $0.refund(expense.id, amount: amount, to: account, date: date) }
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

    private var owed: Decimal { expense.net - store.db.refunded(expense.id) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    AmountField(title: "Received (\(expense.currency))", value: $amount)
                    AccountPicker(title: "Paid into", selection: $account)
                    DatePicker("Date", selection: $date, in: min(expense.date, Date())...Date())
                }
                if amount > 0, amount < owed {
                    Section {
                        Picker("The other \((owed - amount).money(expense.currency))", selection: $keep) {
                            Text("Is still to come").tag(true)
                            Text("Is my own expense").tag(false)
                        }
                        .pickerStyle(.inline)
                    }
                } else if amount > owed {
                    Section { Text("The extra \((amount - owed).money(expense.currency)) will be recorded as income.").foregroundStyle(.secondary) }
                }
            }
            .navigationTitle("Reimbursement")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        store.change { $0.settleClaim(expense.id, received: amount, to: account, shortfall: keep ? .keepPending : .recordExpense, date: max(date, expense.date)) }
                        dismiss()
                    }
                    .disabled(amount <= 0)
                }
            }
            .onAppear { amount = owed; account = expense.accountID }
        }
    }
}
