import IRichCore
import PhotosUI
import SwiftUI

/// The keypad screen for adding or changing one transaction.
struct EntryView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    private let original: Transaction
    private let isNew: Bool
    /// When set, the result goes back to the caller instead of into the records.
    private let onDone: ((Transaction) -> Void)?
    @State private var t: Transaction
    @State private var calculator: Calculator
    @State private var details = false
    @State private var problem: String?
    @FocusState private var noteFocused: Bool

    init(request: EntryRequest, onDone: ((Transaction) -> Void)? = nil) {
        original = request.transaction
        isNew = request.isNew
        self.onDone = onDone
        _t = State(initialValue: request.transaction)
        _calculator = State(initialValue: Calculator(value: request.transaction.amount))
    }

    private var isLinked: Bool { t.refundOf != nil || t.claimOf != nil }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !isLinked {
                    Picker("Type", selection: $t.kind) {
                        Text("Expense").tag(TransactionKind.expense)
                        Text("Income").tag(TransactionKind.income)
                        Text("Transfer").tag(TransactionKind.transfer)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal)
                }
                amount
                if t.kind == .transfer {
                    TransferPanel(t: $t)
                } else {
                    CategoryGrid(kind: t.kind == .income ? .income : .expense, selection: $t.categoryID)
                }
                controls
                if !noteFocused { Keypad(calculator: $calculator, save: save) }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(isNew ? "New record" : "Edit record")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).bold() }
            }
            .onChange(of: t.kind) { _, _ in t.categoryID = nil }
            .sheet(isPresented: $details) { EntryDetails(t: $t) }
            .alert("Can't save yet", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("OK") {}
            } message: { Text(problem ?? "") }
        }
        .interactiveDismissDisabled(!calculator.text.isEmpty && isNew)
    }

    private var amount: some View {
        VStack(spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(t.currency).font(.title3).foregroundStyle(.secondary)
                Text(calculator.text.isEmpty ? "0" : calculator.text)
                    .font(.system(size: 44, weight: .semibold, design: .rounded))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.4)
            }
            if calculator.hasOperator, let value = calculator.value {
                Text("= \(value.money(t.currency))").font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 14)
        .padding(.horizontal)
    }

    private var controls: some View {
        VStack(spacing: 10) {
            TextField("Note", text: $t.note)
                .focused($noteFocused)
                .submitLabel(.done)
                .padding(.horizontal, 12).padding(.vertical, 9)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
            HStack(spacing: 8) {
                if t.kind != .transfer { accountMenu }
                DatePicker("Date", selection: $t.date).labelsHidden()
                Spacer(minLength: 0)
                Button { details = true } label: { Label("Details", systemImage: "slider.horizontal.3") }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.bordered)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
    }

    private var accountMenu: some View {
        Menu {
            Button("No account") { t.accountID = nil }
            ForEach(store.db.accounts.filter { !$0.archived }) { a in
                Button { choose(a) } label: { Label(a.name, systemImage: a.icon) }
            }
        } label: {
            Label(store.db.account(t.accountID)?.name ?? "No account", systemImage: store.db.account(t.accountID)?.icon ?? "creditcard")
                .lineLimit(1)
        }
        .buttonStyle(.bordered)
    }

    private func choose(_ account: Account) {
        t.accountID = account.id
        if isNew { t.currency = account.currency }
    }

    private func save() {
        guard let value = calculator.value else { return problem = "You can't divide by zero." }
        t.amount = value.rounded(4)
        guard t.amount > 0 else { return problem = "Enter an amount above zero." }
        guard t.discount <= t.amount else { return problem = "The discount is larger than the amount." }
        if t.kind == .transfer {
            guard let from = t.accountID, let to = t.toAccountID else { return problem = "Choose both accounts for the transfer." }
            guard from != to else { return problem = "Choose two different accounts." }
            t.categoryID = nil
            if store.db.account(from)?.currency == store.db.account(to)?.currency { t.toAmount = nil }
        } else {
            t.toAccountID = nil
            t.toAmount = nil
            t.fee = 0
        }
        if t.kind != .expense { t.claim = .none }
        if let original = t.refundOf, let expense = store.db.transaction(original) {
            let others = store.db.refunded(original) - self.original.amount
            guard t.amount <= expense.net - others else { return problem = "The refund is larger than the expense." }
        }
        if !isNew, t.kind != .expense || t.net < store.db.refunded(t.id), store.db.refunded(t.id) > 0 {
            return problem = "This expense already has refunds. Remove them before making it smaller or changing its type."
        }
        // A plan can set its own effect on the account. That only holds while the money details are unchanged.
        if t.amount != original.amount || t.accountID != original.accountID || t.currency != original.currency
            || t.discount != original.discount || t.fee != original.fee || t.kind != original.kind { t.accountAmount = nil }
        t.note = t.note.trimmingCharacters(in: .whitespacesAndNewlines)
        t.payee = t.payee.trimmingCharacters(in: .whitespaces)
        if let onDone { onDone(t) } else { store.change { $0.save(t) } }
        dismiss()
    }
}

struct CategoryGrid: View {
    @Environment(Store.self) private var store
    var kind: CategoryKind
    @Binding var selection: UUID?

    private var openParent: UUID? {
        guard let c = store.db.category(selection) else { return nil }
        return c.parentID ?? c.id
    }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 5), spacing: 12) {
                ForEach(store.db.topCategories(kind)) { c in
                    Button { selection = c.id } label: {
                        VStack(spacing: 5) {
                            Image(systemName: c.icon)
                                .frame(width: 46, height: 46)
                                .foregroundStyle(openParent == c.id ? Color.white : Color.named(c.color))
                                .background(openParent == c.id ? Color.named(c.color) : Color.named(c.color).opacity(0.15), in: RoundedRectangle(cornerRadius: 14))
                            Text(c.name).font(.caption2).lineLimit(1).minimumScaleFactor(0.8)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(openParent == c.id ? .isSelected : [])
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 4)
        }
        .frame(maxHeight: .infinity)
        if let parent = openParent, !store.db.children(of: parent).isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(store.db.children(of: parent)) { child in
                        Button(child.name) { selection = selection == child.id ? parent : child.id }
                            .buttonStyle(.bordered)
                            .tint(selection == child.id ? Color.income : Color.secondary)
                    }
                }
                .padding(.horizontal)
            }
            .padding(.top, 6)
        }
    }
}

struct TransferPanel: View {
    @Environment(Store.self) private var store
    @Binding var t: Transaction

    private var crossCurrency: Bool {
        guard let a = store.db.account(t.accountID), let b = store.db.account(t.toAccountID) else { return false }
        return a.currency != b.currency
    }

    var body: some View {
        Form {
            Section {
                AccountPicker(title: "From", selection: $t.accountID, none: "Choose")
                AccountPicker(title: "To", selection: $t.toAccountID, none: "Choose")
                Button("Swap accounts", systemImage: "arrow.up.arrow.down") { (t.accountID, t.toAccountID) = (t.toAccountID, t.accountID) }
            }
            Section {
                AmountField(title: "Fee", value: $t.fee)
                AmountField(title: "Discount", value: $t.discount)
                if crossCurrency, let to = store.db.account(t.toAccountID) {
                    OptionalAmountField(title: "Received (\(to.currency))", value: $t.toAmount)
                }
            } footer: {
                if crossCurrency { Text("Leave Received empty to use the saved exchange rate.") }
            }
        }
        .onChange(of: t.accountID) { _, id in if let a = store.db.account(id) { t.currency = a.currency } }
    }
}

struct Keypad: View {
    @Binding var calculator: Calculator
    var save: () -> Void
    private let rows: [[Character]] = [["7", "8", "9", "÷"], ["4", "5", "6", "×"], ["1", "2", "3", "−"], [".", "0", "⌫", "+"]]

    var body: some View {
        VStack(spacing: 7) {
            ForEach(rows, id: \.self) { row in
                HStack(spacing: 7) {
                    ForEach(row, id: \.self) { key($0) }
                }
            }
            Button { calculator.hasOperator ? calculator.equals() : save() } label: {
                Text(calculator.hasOperator ? "=" : "Save").font(.headline).frame(maxWidth: .infinity, minHeight: 34)
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(.horizontal)
        .padding(.bottom, 8)
    }

    private func key(_ k: Character) -> some View {
        Button { if k == "⌫" { calculator.delete() } else { calculator.press(k) } } label: {
            Group {
                if k == "⌫" { Image(systemName: "delete.left") } else { Text(k == "." ? Locale.current.decimalMark : String(k)) }
            }
            .font(.title2)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(Color("+−×÷⌫".contains(k) ? UIColor.tertiarySystemFill : UIColor.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(k == "⌫" ? "Delete" : k == "×" ? "Times" : k == "÷" ? "Divided by" : k == "−" ? "Minus" : String(k))
    }
}

/// Everything beyond amount, category, account and date.
struct EntryDetails: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Binding var t: Transaction
    @State private var picks: [PhotosPickerItem] = []

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LedgerPicker(selection: $t.ledgerID)
                    CurrencyPicker(selection: $t.currency)
                    if t.kind != .transfer { AmountField(title: "Discount", value: $t.discount) }
                }
                Section {
                    TextField("Payee", text: $t.payee)
                    Suggestions(options: store.db.allPayees, text: t.payee) { t.payee = $0 }
                    TextField("Place", text: $t.place)
                }
                TagSection(tags: $t.tags)
                Section {
                    if t.kind == .expense, t.claim != .settled {
                        Toggle("To be reimbursed", isOn: Binding(get: { t.claim == .pending }, set: { t.claim = $0 ? .pending : .none }))
                    }
                    Toggle("Leave out of budgets", isOn: $t.excludeFromBudget)
                    Toggle("Leave out of income and expense", isOn: $t.excludeFromStats)
                }
                Section("Photos") {
                    PhotosPicker(selection: $picks, maxSelectionCount: 6, matching: .images) { Label("Add photos", systemImage: "photo.badge.plus") }
                    ForEach(t.photos, id: \.self) { name in
                        if let image = Store.photo(name) { Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 180) }
                    }
                    .onDelete { t.photos.remove(atOffsets: $0) }
                }
            }
            .navigationTitle("Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onChange(of: picks) { _, items in
                guard !items.isEmpty else { return }
                picks = []
                Task {
                    for item in items {
                        if let data = try? await item.loadTransferable(type: Data.self), let name = store.addPhoto(data) { t.photos.append(name) }
                    }
                }
            }
        }
    }
}

struct TagSection: View {
    @Environment(Store.self) private var store
    @Binding var tags: [String]
    @State private var text = ""

    var body: some View {
        Section("Tags") {
            ForEach(tags, id: \.self) { Text("#\($0)") }.onDelete { tags.remove(atOffsets: $0) }
            TextField("Add a tag", text: $text).onSubmit { add(text) }.submitLabel(.done)
                // Keep a tag that was typed but not confirmed with Return.
                .onDisappear { add(text) }
            Suggestions(options: store.db.allTags.filter { !tags.contains($0) }, text: text) { add($0) }
        }
    }

    private func add(_ raw: String) {
        let tag = raw.trimmingCharacters(in: CharacterSet(charactersIn: "# ,;"))
        text = ""
        if !tag.isEmpty, !tags.contains(tag) { tags.append(tag) }
    }
}

struct Suggestions: View {
    var options: [String]
    var text: String
    var pick: (String) -> Void

    private var matches: [String] {
        Array(options.filter { $0 != text && (text.isEmpty || $0.localizedCaseInsensitiveContains(text)) }.prefix(8))
    }

    var body: some View {
        if !matches.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack { ForEach(matches, id: \.self) { m in Button(m) { pick(m) }.buttonStyle(.bordered).font(.footnote) } }
            }
        }
    }
}
