import IRichCore
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct ImportView: View {
    @Environment(Store.self) private var store
    @State private var choosing = false
    /// The file being chosen is a statement or a picture, not a sheet of records.
    @State private var statementFile = false
    @State private var choosingPhoto = false
    @State private var photo: PhotosPickerItem?
    @State private var pasting = false
    @State private var statement: Statement?
    @State private var statementNote: String?
    /// A locked PDF waiting for its password.
    @State private var locked: Data?
    @State private var password = ""
    @State private var reading = false
    @State private var preview: ImportPreview?
    @State private var options = ImportOptions()
    @State private var missing: [MissingCategory] = []
    @State private var includeDuplicates = false
    @State private var completeEarlier = true
    @State private var confirming = false
    @State private var done: ImportResult?
    @State private var message: String?
    @State private var warning: String?
    /// Opens the balances page once an import is saved, because totals are wrong until then.
    @State private var matching = false

    var body: some View {
        List { Group {
            Section {
                Button("Choose a file", systemImage: "doc.badge.plus") {
                    statementFile = false
                    choosing = true
                }
                .disabled(reading)
                if reading { HStack { Text("Reading the file"); Spacer(); ProgressView() } }
                if let message { Text(message) }
                if let warning { Label(warning, systemImage: "exclamationmark.triangle").font(.footnote) }
                if let done {
                    Button("Undo this import", systemImage: "arrow.uturn.backward", role: .destructive) {
                        store.change { $0.undoImport(done) }
                        self.done = nil
                        message = String(localized: "The import was undone.")
                    }
                }
            } footer: {
                if done == nil { Text("Works with OFX, QFX and QIF files from banks, and Excel, CSV and TSV files from iCost, Money Manager, Wallet, Spendee, MoneyWiz, YNAB, Qianji, Suishouji and iRich, bills from WeChat Pay and Alipay, bank statements, and any sheet that has Date and Amount headings.") }
            }
            if preview == nil, done == nil {
                Section {
                    Button("Choose a PDF or picture", systemImage: "doc.text.viewfinder") {
                        statementFile = true
                        choosing = true
                    }
                    Button("Choose a photo or screenshot", systemImage: "photo") { choosingPhoto = true }
                    Button("Paste text", systemImage: "doc.on.clipboard") { pasting = true }
                    if let statementNote { Text(statementNote) }
                } header: { Text("Statements, receipts and messages") } footer: {
                    Text("iRich reads bank and card statements, app screenshots, bank messages and receipts on your device and suggests records. You check them before anything is saved.")
                }
                .disabled(reading)
            }
            if let preview { summary(preview) } else {
                Section {
                    NavigationLink { MatchBalancesView(names: done == nil ? nil : importedAccounts) } label: { Label("Match account balances", systemImage: "equal.circle") }
                } footer: {
                    Text("Do this after importing from another app. Most files leave balances out, so account totals can be wrong until you type them in.")
                }
                if done == nil {
                    Section("Moving from another app") {
                        Text("1. In the other app, export all your records as Excel or CSV.")
                        Text("2. Save the file to the Files app.")
                        Text("3. Choose it here. You can look through the records before anything is saved.")
                    }
                    Section("Where to export") {
                        LabeledContent("iCost", value: String(localized: "Settings, Bill Export"))
                        LabeledContent("Money Manager", value: String(localized: "More, Backup, export to Excel"))
                        LabeledContent("YNAB", value: String(localized: "Export the budget, then use the Register file"))
                        LabeledContent("MoneyWiz", value: String(localized: "Export to CSV"))
                        Text("In other apps, look for Export in the settings.")
                    }
                }
            }
        }.listRowBackground(Color.cardRow) }
        .listLook()
        .navigationTitle("Import")
        .navigationDestination(isPresented: $matching) { MatchBalancesView(names: importedAccounts) }
        .task {
            // Lets the walkthrough import a file without the system's file browser.
            let arguments = UserDefaults.standard
            if arguments.bool(forKey: "importTest"), let path = arguments.string(forKey: "importFile"), preview == nil, done == nil { read(URL(fileURLWithPath: path)) }
            if arguments.bool(forKey: "importTest"), let path = arguments.string(forKey: "statementFile"), statement == nil, statementNote == nil,
               let data = try? Data(contentsOf: URL(fileURLWithPath: path)) { readStatement(data) }
        }
        .sheet(item: $statement) { found in
            StatementReviewView(preview: found.preview) { count in statementNote = String(localized: "\(count) records imported.") }
        }
        .sheet(isPresented: $pasting) { PasteStatementView { show($0) } }
        .photosPicker(isPresented: $choosingPhoto, selection: $photo, matching: .images)
        .onChange(of: photo) { _, item in
            guard let item else { return }
            photo = nil
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) { readStatement(data) } else { statementNote = StatementFile.Failure.unreadable.localizedDescription }
            }
        }
        .alert("PDF password", isPresented: Binding(get: { locked != nil }, set: { if !$0 { locked = nil } })) {
            SecureField("Password", text: $password)
            Button("Open") { if let data = locked { readStatement(data, password: password) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text(StatementFile.Failure.locked.localizedDescription) }
        .fileImporter(isPresented: $choosing, allowedContentTypes: statementFile ? [.pdf, .image]
                      : Self.sheetTypes) { result in
            if statementFile {
                statementNote = nil
                guard case .success(let url) = result else { return }
                let ok = url.startAccessingSecurityScopedResource()
                defer { if ok { url.stopAccessingSecurityScopedResource() } }
                do { readStatement(try Data(contentsOf: url)) } catch { statementNote = error.localizedDescription }
                return
            }
            message = nil
            warning = nil
            preview = nil
            done = nil
            switch result {
            case .success(let url): read(url)
            case .failure(let error): message = error.localizedDescription
            }
        }
        .confirmationDialog("Create what's missing?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Create and import") { save() }
            Button("Look through the list first", role: .cancel) {}
        } message: { Text("iRich doesn't have these yet: \(whatIsNew).") }
    }

    /// Spreadsheets, and the OFX, QFX and QIF files banks offer for money apps.
    private static let sheetTypes: [UTType] = [.spreadsheet, .commaSeparatedText, .tabSeparatedText, .plainText]
        + ["xlsx", "ofx", "qfx", "qif"].compactMap { UTType(filenameExtension: $0) }

    private struct Statement: Identifiable {
        let id = UUID()
        var preview: StatementPreview
    }

    private func readStatement(_ data: Data, password: String = "") {
        reading = true
        statementNote = nil
        Task {
            do { show(try await StatementFile.lines(in: data, password: password)) }
            catch StatementFile.Failure.locked {
                self.password = ""
                // The alert for the first try has to close before it can show again.
                try? await Task.sleep(for: .milliseconds(600))
                locked = data
            } catch { statementNote = error.localizedDescription }
            reading = false
        }
    }

    private func show(_ lines: [String]) {
        let found = store.db.previewStatement(lines)
        if found.rows.isEmpty { statementNote = String(localized: "No records were found. A clearer picture or the PDF from your bank may work better.") }
        else { statement = Statement(preview: found) }
    }

    /// The rows to save, given the switches.
    private var chosen: [ImportPreview.Row] {
        (preview?.rows ?? []).compactMap { row in
            var row = row
            if !row.isDuplicate { return row }
            if includeDuplicates { row.completes = nil; return row }
            return completeEarlier && row.completes != nil ? row : nil
        }
    }

    private var importedAccounts: Set<String> { Set(options.accounts.map(\.id)) }

    private var toCreate: [MissingCategory] { missing.filter { options.categories[$0.id] == nil } }

    private var whatIsNew: String {
        let accounts = options.accounts.filter(\.isNew).count
        let first = toCreate.count == 1 ? String(localized: "1 category") : String(localized: "\(toCreate.count) categories")
        let second = accounts == 1 ? String(localized: "1 account") : String(localized: "\(accounts) accounts")
        if toCreate.isEmpty { return second }
        return accounts == 0 ? first : String(localized: "\(first) and \(second)")
    }

    @ViewBuilder private func summary(_ preview: ImportPreview) -> some View {
        let duplicates = preview.rows.filter(\.isDuplicate).count
        let lacking = preview.rows.filter { $0.completes != nil }.count
        let rows = chosen
        Section {
            LabeledContent("Records found", value: "\(preview.rows.count)")
            if !missing.isEmpty {
                NavigationLink { MissingCategoriesView(missing: missing, choices: $options.categories) } label: { LabeledContent("New categories", value: "\(toCreate.count)") }
            }
            if !options.accounts.isEmpty {
                NavigationLink { ImportAccountsView(accounts: $options.accounts) } label: {
                    LabeledContent("Accounts", value: String(localized: "\(options.accounts.filter(\.isNew).count) new"))
                }
            }
            if store.db.ledgers.filter({ !$0.archived }).count > 1, preview.rows.contains(where: \.ledgerName.isEmpty) {
                Picker("Ledger", selection: $options.ledgerID) {
                    ForEach(store.db.ledgers.filter { !$0.archived }) { Text($0.name).tag(Optional($0.id)) }
                }
            }
            if !preview.skipped.isEmpty {
                NavigationLink { SkippedLinesView(lines: preview.skipped) } label: { LabeledContent("Lines skipped", value: "\(preview.skipped.count)") }
            }
        }
        if duplicates > 0 {
            Section {
                if lacking > 0 { Toggle("Update \(lacking) you already have", isOn: $completeEarlier).disabled(includeDuplicates) }
                Toggle("Include \(duplicates) you already have", isOn: $includeDuplicates)
            } footer: {
                if lacking > 0 { Text("Adds the categories, places and converted amounts that an earlier import left out. Your own changes stay.") }
            }
        }
        Section {
            Button("Import \(rows.count) records") {
                if toCreate.isEmpty, !options.accounts.contains(where: \.isNew) { save() } else { confirming = true }
            }
            .disabled(rows.isEmpty)
        }
        Section("Preview") {
            ForEach(rows.prefix(50)) { row in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(row.categoryName.isEmpty ? tr(row.transaction.kind.rawValue.capitalized) : row.categoryName)
                        Spacer()
                        MoneyText(row.transaction.kind == .expense ? -row.transaction.net : row.transaction.net, row.transaction.currency)
                    }
                    Text([row.transaction.date.formatted(date: .abbreviated, time: .omitted),
                          row.toAccountName.isEmpty || row.transaction.kind != .transfer ? row.accountName : "\(row.accountName) → \(row.toAccountName)",
                          row.transaction.payee, row.transaction.note].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
    }

    private func save() {
        let rows = chosen
        store.change { done = $0.importRows(rows, options) }
        let updated = rows.filter { $0.completes != nil }.count
        message = String(localized: "\(rows.count - updated) records imported.") + (updated > 0 ? " " + String(localized: "\(updated) records updated.") : "")
        // Balances that came with the file need no typing.
        let known = !options.balances.isEmpty && options.accounts.allSatisfy { options.balances[$0.id] != nil }
        preview = nil
        matching = !options.accounts.isEmpty && !known
    }

    private func read(_ url: URL) {
        reading = true
        includeDuplicates = false
        completeEarlier = true
        let db = store.db
        Task {
            do {
                // Years of records take a moment, so keep the screen responsive meanwhile.
                let (found, missing, accounts) = try await Task.detached(priority: .userInitiated) {
                    let ok = url.startAccessingSecurityScopedResource()
                    defer { if ok { url.stopAccessingSecurityScopedResource() } }
                    let found = try Self.preview(Data(contentsOf: url), db)
                    return (found, db.missingCategories(in: found.rows), db.importAccounts(in: found.rows))
                }.value
                var options = ImportOptions()
                options.ledgerID = db.settings.defaultLedgerID
                options.accounts = accounts
                options.balances = found.balances
                let base = db.settings.baseCurrency
                let foreign = Set(found.rows.map(\.transaction.currency) + accounts.map(\.currency)).subtracting([base]).sorted()
                if !foreign.isEmpty, let first = found.rows.map(\.transaction.date).min() {
                    do {
                        options.rates = try await Rates.history(base: base, currencies: foreign, since: first)
                        // Totals need today's rates as well.
                        if !Set(foreign).isSubset(of: db.settings.rates.keys) {
                            let latest = try await Rates.fetch(base: base)
                            store.change { $0.settings.rates.merge(latest) { old, _ in old } }
                        }
                    } catch { warning = String(localized: "Exchange rates could not be loaded, so records in another currency may be off. Check your connection and choose the file again.") }
                }
                self.missing = missing
                self.options = options
                preview = found
            } catch { message = error.localizedDescription }
            reading = false
        }
    }

    private nonisolated static func preview(_ data: Data, _ db: Database) throws -> ImportPreview {
        if XLSX.isWorkbook(data) { return try db.previewImport(sheets: XLSX.read(data)) }
        // Alipay saves its bills in an older Chinese encoding.
        let gb18030 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        // Excel saves "Unicode text" as UTF-16, which starts with a mark of its own.
        let wide = data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF])
        // OFX and QIF files that aren't UTF-8 are in the Western encoding of Windows.
        let bank = ["OFXHEADER", "<OFX", "!Type", "!Account", "!Option"].contains { data.starts(with: Array($0.utf8)) }
        guard let text = (wide ? String(data: data, encoding: .utf16) : nil) ?? String(data: data, encoding: .utf8)
                ?? (bank ? String(data: data, encoding: .windowsCP1252) : nil) ?? String(data: data, encoding: gb18030) else { throw CocoaError(.fileReadInapplicableStringEncoding) }
        return try db.previewImport(text)
    }
}

/// Lets the user agree to each new category, or point it at one they have.
struct MissingCategoriesView: View {
    var missing: [MissingCategory]
    @Binding var choices: [String: UUID]

    var body: some View {
        List { Group {
            section("Expense", .expense)
            section("Income", .income)
        }.listRowBackground(Color.cardRow) }
        .listLook()
        .navigationTitle("New categories")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private func section(_ title: LocalizedStringKey, _ kind: CategoryKind) -> some View {
        let items = missing.filter { $0.kind == kind }
        if !items.isEmpty {
            Section {
                ForEach(items) { item in
                    CategoryPicker(title: "\(item.parentName.isEmpty ? item.name : "\(item.parentName) › \(item.name)")", kind: kind,
                                   selection: Binding(get: { choices[item.id] }, set: { choices[item.id] = $0 }), none: "Create new")
                }
            } header: { Text(title) } footer: {
                Text("iRich creates these when you import. To use a category you already have instead, tap one and choose it.")
            }
        }
    }
}

struct ImportAccountsView: View {
    @Binding var accounts: [ImportAccount]

    var body: some View {
        Form { Group {
            Section {} footer: { Text("iRich guessed the type and currency of each new account from the file. Check them before you import.") }
            ForEach($accounts) { $account in
                Section(account.name) {
                    if account.isNew {
                        Picker("Type", selection: $account.type) { ForEach(AccountType.allCases, id: \.self) { Text($0.title).tag($0) } }
                    }
                    if account.canChangeCurrency { CurrencyPicker(selection: $account.currency) } else { LabeledContent("Currency", value: account.currency) }
                }
            }
        }.listRowBackground(Color.cardRow) }
        .listLook()
        .navigationTitle("Accounts")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Sets each account to the balance it really has, by correcting what it started with.
struct MatchBalancesView: View {
    @Environment(Store.self) private var store
    /// Lower-case names of the accounts to show. nil shows all.
    var names: Set<String>?
    @State private var entered: [UUID: String] = [:]
    @State private var saved: Set<UUID> = []
    @State private var leavesOutOlder = false
    @State private var start = Date()

    var body: some View {
        let db = store.db, balances = db.balances()
        let accounts = db.accounts.filter { !$0.archived && $0.type != .allowance && names?.contains($0.name.lowercased()) ?? true }.sorted { $0.order < $1.order }
        Form { Group {
            Section {} footer: {
                Text("Type the balance your old app shows for each account today. Its file leaves balances out, so iRich can't know them.")
            }
            Section {
                ForEach(accounts) { account in
                    let value = amount(entered[account.id] ?? "", account)
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(account.name)
                            if let value {
                                Text("Will be \(value.money(account.currency))").font(.caption).foregroundStyle(Color.accentColor)
                            } else {
                                Text("Now \((balances[account.id] ?? 0).money(account.currency))").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if saved.contains(account.id), value == nil { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("Balance matched") }
                        TextField(isDebt(account) ? "Amount owed" : "Balance today", text: Binding(get: { entered[account.id] ?? "" }, set: { entered[account.id] = $0 }))
                            .keyboardType(.numbersAndPunctuation)
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 140)
                    }
                }
            } header: { Text("\(saved.count) of \(accounts.count) matched") } footer: {
                Text("For cards and loans, type what you owe. If the bank owes you instead, start with a plus, such as +20.")
            }
            Section {
                Toggle("Leave older records out of balances", isOn: $leavesOutOlder)
                if leavesOutOlder { DatePicker("Started using the old app", selection: $start, in: ...Date(), displayedComponents: .date) }
            } footer: {
                Text("In iCost, records added for days before you started using it, such as old salaries, don't change the balance. iRich keeps them in your statistics and can leave them out of the balance too.")
            }
        }.listRowBackground(Color.cardRow) }
        .listLook()
        .navigationTitle("Match account balances")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("Save") { save(accounts) }.disabled(!accounts.contains { amount(entered[$0.id] ?? "", $0) != nil }) }
        .onAppear {
            guard let day = db.suggestedStart, entered.isEmpty, saved.isEmpty else { return }
            leavesOutOlder = true
            start = day
        }
    }

    private func save(_ accounts: [Account]) {
        var values: [UUID: Decimal] = [:]
        for account in accounts { values[account.id] = amount(entered[account.id] ?? "", account) }
        let day = leavesOutOlder ? Calendar.current.startOfDay(for: start) : nil
        store.change { db in for (id, value) in values { db.matchBalance(id, to: value, countingFrom: day) } }
        entered = entered.filter { values[$0.key] == nil }
        saved.formUnion(values.keys)
    }

    private func isDebt(_ account: Account) -> Bool { [.creditCard, .loan, .payable].contains(account.type) }

    /// Reads "-1,234.50". Returns nil for anything that isn't a whole number or amount.
    private func amount(_ text: String, _ account: Account) -> Decimal? {
        let mark = Locale.current.decimalSeparator ?? "."
        let plain = text.replacingOccurrences(of: "−", with: "-").filter { !$0.isWhitespace && (String($0) == mark || !",.'’".contains($0)) }
            .replacingOccurrences(of: mark, with: ".")
        guard plain.wholeMatch(of: #/[-+]?(\d+\.?\d*|\.\d+)/#) != nil, let value = Decimal(string: plain) else { return nil }
        return isDebt(account) && !plain.hasPrefix("+") ? -abs(value) : value
    }
}

/// The lines an import leaves out, so nothing goes missing without the user knowing.
struct SkippedLinesView: View {
    var lines: [ImportPreview.Skipped]

    var body: some View {
        List(lines) { line in
            VStack(alignment: .leading, spacing: 2) {
                Text("Line \(line.line): \(line.reason)")
                Text(line.text).font(.caption).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Lines skipped")
        .navigationBarTitleDisplayMode(.inline)
    }
}
