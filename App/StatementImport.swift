import IRichCore
import PDFKit
import SwiftUI
import Vision

/// Gets the printed rows out of a PDF or a picture, on the device.
enum StatementFile {
    enum Failure: LocalizedError {
        case locked, unreadable
        var errorDescription: String? {
            switch self {
            case .locked: String(localized: "This PDF is locked. Type its password, which your bank usually explains in the email that came with it.")
            case .unreadable: String(localized: "The file could not be read. Choose a PDF or a picture.")
            }
        }
    }

    static func lines(in data: Data, password: String = "") async throws -> [String] {
        try await Task.detached(priority: .userInitiated) {
            guard data.starts(with: Array("%PDF".utf8)) else {
                guard let image = UIImage(data: data) else { throw Failure.unreadable }
                return read(VNImageRequestHandler(data: data), size: image.size)
            }
            guard let document = PDFDocument(data: data) else { throw Failure.unreadable }
            if document.isLocked, !document.unlock(withPassword: password) { throw Failure.locked }
            var lines: [String] = []
            for i in 0..<document.pageCount {
                guard let page = document.page(at: i) else { continue }
                let box = page.bounds(for: .cropBox)
                let pieces = page.selection(for: box)?.selectionsByLine() ?? []
                let words = pieces.compactMap { piece -> StatementWord? in
                    guard let text = piece.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
                    let at = piece.bounds(for: page)
                    return StatementWord(text, x: at.minX, y: box.maxY - at.maxY, width: at.width, height: at.height)
                }
                if words.reduce(0, { $0 + $1.text.count }) > 20 {
                    lines += StatementWord.lines(words)
                } else {
                    // A scanned page is only a picture.
                    let size = CGSize(width: box.width * 2.5, height: box.height * 2.5)
                    if let picture = page.thumbnail(of: size, for: .cropBox).cgImage {
                        lines += read(VNImageRequestHandler(cgImage: picture), size: CGSize(width: picture.width, height: picture.height))
                    }
                }
            }
            return lines
        }.value
    }

    private static func read(_ handler: VNImageRequestHandler, size: CGSize) -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["en-US", "zh-Hans"]
        request.usesLanguageCorrection = false
        try? handler.perform([request])
        return StatementWord.lines((request.results ?? []).compactMap { found in
            guard let text = found.topCandidates(1).first?.string else { return nil }
            let box = found.boundingBox
            return StatementWord(text, x: box.minX * size.width, y: (1 - box.maxY) * size.height, width: box.width * size.width, height: box.height * size.height)
        })
    }
}

/// Text copied from a bank message, an email or an app.
struct PasteStatementView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    var read: ([String]) -> Void

    var body: some View {
        NavigationStack {
            Form { Group {
                Section {
                    TextEditor(text: $text).frame(minHeight: 180).accessibilityLabel("Text to read")
                    PasteButton(payloadType: String.self) { strings in
                        Task { @MainActor in text += strings.joined(separator: "\n") }
                    }
                } footer: { Text("Paste bank messages, one to a line, or the transaction list copied from a statement or an app.") }
            }.listRowBackground(Color.cardRow) }
            .listLook()
            .navigationTitle("Paste text")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Read") {
                        read(text.components(separatedBy: .newlines))
                        dismiss()
                    }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

/// The records suggested from a statement, to check and change before saving.
struct StatementReviewView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var preview: StatementPreview
    var saved: (Int) -> Void

    @State private var chosen = Set<Int>()
    /// nil makes a new account.
    @State private var accountID: UUID?
    @State private var newName = ""
    @State private var newType = AccountType.bank
    @State private var payingFrom: UUID?
    @State private var ledgerID: UUID?
    @State private var editing: StatementPreview.Row?
    @State private var saving = false
    @State private var ready = false
    /// Saved with the records.
    @State private var rules: [CategoryRule] = []

    private var accounts: [Account] { store.db.accounts.filter { !$0.archived && $0.type != .allowance }.sorted { $0.order < $1.order } }
    private var picked: [StatementPreview.Row] { preview.rows.filter { chosen.contains($0.id) } }

    var body: some View {
        NavigationStack {
            List { Group {
                Section {
                    Picker("Account", selection: $accountID) {
                        Text("New account").tag(UUID?.none)
                        ForEach(accounts) { Text($0.name).tag(Optional($0.id)) }
                    }
                    if accountID == nil {
                        TextField("Name", text: $newName)
                        Picker("Type", selection: $newType) { ForEach(AccountType.allCases, id: \.self) { Text($0.title).tag($0) } }
                    }
                    if preview.rows.contains(where: \.isCardPayment) {
                        Picker("Card paid from", selection: $payingFrom) {
                            Text("Leave out of statistics").tag(UUID?.none)
                            ForEach(accounts.filter { $0.id != accountID }) { Text($0.name).tag(Optional($0.id)) }
                        }
                    }
                    // For a statement that doesn't print its currency.
                    CurrencyPicker(selection: currency)
                    if store.db.ledgers.filter({ !$0.archived }).count > 1 {
                        Picker("Ledger", selection: $ledgerID) {
                            ForEach(store.db.ledgers.filter { !$0.archived }) { Text($0.name).tag(Optional($0.id)) }
                        }
                    }
                }
                Section {
                    let totals = preview.totals(picked)
                    let currency = picked.first?.transaction.currency ?? store.db.settings.baseCurrency
                    LabeledContent("Money out") { MoneyText(-totals.out, currency) }
                    LabeledContent("Money in") { MoneyText(totals.in, currency) }
                    Button("Import \(picked.count) records") { save() }
                        .disabled(picked.isEmpty || saving || accountID == nil && newName.trimmingCharacters(in: .whitespaces).isEmpty)
                } footer: { Text("Compare with the totals on your statement. Tap a line to correct it, or its circle to leave it out.") }
                Section {
                    ForEach(preview.rows) { row in line(row) }
                } header: {
                    HStack {
                        Text("\(preview.rows.count) found")
                        Spacer()
                        Button(chosen.count == preview.rows.count ? "Select none" : "Select all") {
                            chosen = chosen.count == preview.rows.count ? [] : Set(preview.rows.map(\.id))
                        }
                        .font(.footnote)
                    }
                    .textCase(nil)
                }
                if !preview.skipped.isEmpty {
                    NavigationLink { SkippedLinesView(lines: preview.skipped) } label: { LabeledContent("Lines skipped", value: "\(preview.skipped.count)") }
                }
            }.listRowBackground(Color.cardRow) }
            .listLook()
            .navigationTitle("Check the records")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .sheet(item: $editing) { row in
                StatementRowEditor(row: row) { changed, rule in
                    if let i = preview.rows.firstIndex(where: { $0.id == changed.id }) { preview.rows[i] = changed }
                    chosen.insert(changed.id)
                    guard let rule else { return }
                    rules.removeAll { $0.text.caseInsensitiveCompare(rule.text) == .orderedSame }
                    rules.append(rule)
                    // The other lines from the same place follow at once.
                    for i in preview.rows.indices where preview.rows[i].transaction.kind == changed.transaction.kind
                        && preview.rows[i].transaction.payee.localizedCaseInsensitiveContains(rule.text) {
                        preview.rows[i].transaction.categoryID = rule.categoryID
                    }
                }
            }
            .onAppear(perform: start)
        }
    }

    /// One currency for every line.
    private var currency: Binding<String> {
        Binding(get: { preview.rows.first?.transaction.currency ?? store.db.settings.baseCurrency },
                set: { code in for i in preview.rows.indices { preview.rows[i].transaction.currency = code } })
    }

    private func line(_ row: StatementPreview.Row) -> some View {
        let t = row.transaction, on = chosen.contains(row.id)
        let category = store.db.category(t.categoryID)?.name
        return HStack(spacing: 10) {
            Button {
                if chosen.remove(row.id) == nil { chosen.insert(row.id) }
            } label: {
                Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(on ? Color.accentColor : .secondary)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(on ? String(localized: "Leave out \(t.payee)") : String(localized: "Include \(t.payee)"))
            Button { editing = row } label: {
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(t.payee.isEmpty ? String(localized: "No description") : t.payee).lineLimit(1)
                        Spacer()
                        MoneyText(t.kind == .income ? t.amount : -t.amount, t.currency)
                    }
                    Text([t.date.formatted(date: .abbreviated, time: .omitted),
                          row.isCardPayment ? String(localized: "Card payment") : category ?? String(localized: "No category"),
                          row.isDuplicate ? String(localized: "Already in iRich") : ""].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(row.isDuplicate ? Color.orange : .secondary).lineLimit(1)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func start() {
        guard !ready else { return }
        ready = true
        chosen = Set(preview.rows.filter { !$0.isDuplicate }.map(\.id))
        ledgerID = store.db.settings.defaultLedgerID
        newName = preview.accountName
        newType = preview.isCreditCard ? .creditCard : .bank
        // An account with the card's last four digits, or the same bank and kind.
        let digits = preview.accountName.split(separator: " ").last.flatMap { $0.count == 4 && Int($0) != nil ? String($0) : nil }
        let brand = Brand.match(preview.accountName)
        accountID = accounts.first { digits != nil && $0.name.contains(digits!) }?.id
            ?? accounts.first { brand != nil && Brand.match($0.name) == brand && ($0.type == .creditCard) == preview.isCreditCard }?.id
        // A message or a receipt names no account, so it goes where new records usually go.
        if accountID == nil, preview.accountName.isEmpty { accountID = accounts.first { $0.id == store.db.settings.defaultAccountID }?.id }
    }

    private func save() {
        saving = true
        let rows = picked, db = store.db
        let account = db.account(accountID)?.name ?? newName.trimmingCharacters(in: .whitespaces)
        let from = db.account(payingFrom)?.name ?? ""
        let type = accountID == nil ? newType : nil
        let ledger = ledgerID, new = rules
        Task {
            var rates = RateHistory()
            let base = db.settings.baseCurrency
            let foreign = Set(rows.map(\.transaction.currency)).subtracting([base]).sorted()
            if !foreign.isEmpty, let first = rows.map(\.transaction.date).min() {
                rates = (try? await Rates.history(base: base, currencies: foreign, since: first)) ?? rates
                if !Set(foreign).isSubset(of: db.settings.rates.keys), let latest = try? await Rates.fetch(base: base) {
                    store.change { $0.settings.rates.merge(latest) { old, _ in old } }
                }
            }
            store.change(undo: String(localized: "\(rows.count) records imported.")) { db in
                db.importStatement(rows, into: account, type: type, ledgerID: ledger, payingFrom: from, rates: rates)
                new.forEach { db.saveRule($0) }
            }
            saved(rows.count)
            dismiss()
        }
    }
}

private struct StatementRowEditor: View {
    @Environment(\.dismiss) private var dismiss
    /// The record is held apart, because `$row.transaction` would mean SwiftUI's own animation transaction.
    @State private var record: IRichCore.Transaction
    @State private var row: StatementPreview.Row
    @State private var always = false
    @State private var words: String
    var keep: (StatementPreview.Row, CategoryRule?) -> Void

    init(row: StatementPreview.Row, keep: @escaping (StatementPreview.Row, CategoryRule?) -> Void) {
        _words = State(initialValue: PayeeMemory.name(row.transaction.payee) ?? "")
        _row = State(initialValue: row)
        _record = State(initialValue: row.transaction)
        self.keep = keep
    }

    private var isIncome: Bool { record.kind == .income }

    var body: some View {
        NavigationStack {
            Form { Group {
                Section { fields }
                if record.categoryID != nil {
                    Section {
                        Toggle("Always use this category", isOn: $always)
                        if always { TextField("Description contains", text: $words).textInputAutocapitalization(.never).autocorrectionDisabled() }
                    }
                }
            }.listRowBackground(Color.cardRow) }
            .listLook()
            .onChange(of: record.kind) { _, _ in
                record.categoryID = nil
                row.isCardPayment = false
            }
            .navigationTitle("Edit record")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { done }
            }
        }
    }

    @ViewBuilder private var fields: some View {
        Picker("Type", selection: $record.kind) {
            Text("Expense").tag(TransactionKind.expense)
            Text("Income").tag(TransactionKind.income)
        }
        .pickerStyle(.segmented)
        AmountField(title: "Amount", value: $record.amount)
        CurrencyPicker(selection: $record.currency)
        TextField("Payee", text: $record.payee)
        DatePicker("Date", selection: $record.date, displayedComponents: .date)
        CategoryPicker(kind: isIncome ? CategoryKind.income : CategoryKind.expense, selection: $record.categoryID, none: "No category")
        if isIncome { Toggle("Card payment", isOn: $row.isCardPayment) }
    }

    private var done: some View {
        Button("Done") {
            var changed = row
            changed.transaction = record
            let text = words.trimmingCharacters(in: .whitespaces)
            keep(changed, always && !text.isEmpty ? record.categoryID.map { CategoryRule(text: text, categoryID: $0) } : nil)
            dismiss()
        }
        .disabled(record.amount <= 0)
    }
}
