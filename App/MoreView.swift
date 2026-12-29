import IRichCore
import SwiftUI
import UniformTypeIdentifiers

struct MoreView: View {
    @AppStorage("hideAmounts") private var hidden = false

    var body: some View {
        NavigationStack {
            List {
                Section { link("Edit on a computer", "desktopcomputer") { DeskView() } }
                Section("Plan") {
                    link("Budgets", "gauge.with.needle") { BudgetsView() }
                    link("Recurring", "repeat") { RecurringView() }
                    link("Installments", "square.stack.3d.up") { InstallmentsView() }
                    link("Savings", "star") { SavingsView() }
                    link("Lent and borrowed", "person.2") { DebtsView() }
                    link("Claims", "person.badge.clock") { ClaimsView() }
                }
                Section("Organise") {
                    link("Categories", "square.grid.2x2") { CategoriesView() }
                    link("Tags", "tag") { TagsView() }
                    link("Payees", "storefront") { PayeesView() }
                    link("Ledgers", "books.vertical") { LedgersView() }
                    link("Templates", "bolt") { TemplatesView() }
                    link("Currencies", "dollarsign.arrow.circlepath") { CurrenciesView() }
                }
                Section { link("Map", "map") { RecordsMap() } }
                Section("Data") {
                    link("Import", "square.and.arrow.down") { ImportView() }
                    link("Export", "square.and.arrow.up") { ExportView() }
                    link("Backups", "icloud") { BackupsView() }
                    link("Sync and family", "arrow.triangle.2.circlepath.icloud") { SyncView() }
                }
                Section("App") {
                    Toggle(isOn: $hidden) { Label("Hide amounts", systemImage: "eye.slash") }
                    link("Layout and look", "paintbrush") { LayoutView() }
                    link("Passcode", "lock") { SecurityView() }
                    link("Reminders", "bell") { RemindersView() }
                    link("Preferences", "slider.horizontal.3") { PreferencesView() }
                    link("Shortcuts and links", "link") { ShortcutsHelp() }
                    link("About", "info.circle") { AboutView() }
                }
            }
            .listLook()
            .navigationTitle("More")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func link<V: View>(_ title: LocalizedStringKey, _ icon: String, @ViewBuilder _ view: @escaping () -> V) -> some View {
        NavigationLink { view().navigationBarTitleDisplayMode(.inline) } label: { Label(title, systemImage: icon) }
    }
}

// MARK: Categories

struct CategoriesView: View {
    @Environment(Store.self) private var store
    @State private var kind = CategoryKind.expense
    @State private var editing: Category?

    var body: some View {
        let db = store.db
        List {
            Picker("Type", selection: $kind) { Text("Expense").tag(CategoryKind.expense); Text("Income").tag(CategoryKind.income) }.pickerStyle(.segmented)
            Section {
                ForEach(db.topCategories(kind)) { c in
                    NavigationLink { SubcategoriesView(parentID: c.id) } label: {
                        HStack(spacing: 12) {
                            IconBadge(icon: c.icon, color: c.color, size: 32)
                            Text(c.name)
                            Spacer()
                            let count = db.children(of: c.id).count
                            if count > 0 { Text("\(count)").foregroundStyle(.secondary) }
                        }
                    }
                }
                .onMove { from, to in reorder(db.topCategories(kind), from, to) }
            }
            let archived = db.categories.filter { $0.kind == kind && $0.archived }
            if !archived.isEmpty { Section("Archived") { ForEach(archived) { c in Button(c.name) { editing = c } } } }
        }
        .navigationTitle("Categories")
        .toolbar {
            EditButton()
            Button("Add category", systemImage: "plus") { editing = Category(kind: kind, name: "", icon: "tag", color: "blue", order: db.topCategories(kind).count) }
        }
        .sheet(item: $editing) { CategoryEditor(category: $0) }
    }

    private func reorder(_ list: [Category], _ from: IndexSet, _ to: Int) { store.reorder(list, from, to) }
}

extension Store {
    func reorder(_ list: [Category], _ from: IndexSet, _ to: Int) {
        var ids = list.map(\.id)
        ids.move(fromOffsets: from, toOffset: to)
        change { db in
            for (n, id) in ids.enumerated() { if let i = db.categories.firstIndex(where: { $0.id == id }) { db.categories[i].order = n } }
        }
    }
}

struct SubcategoriesView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    var parentID: UUID
    @State private var editing: Category?

    var body: some View {
        if let parent = store.db.category(parentID) {
            let children = store.db.children(of: parentID)
            List {
                Section {
                    Button("Edit \(parent.name)") { editing = parent }
                    NavigationLink("Show records") {
                        SliceRecords(slice: Slice(id: parent.id.uuidString, categoryID: parent.id, name: parent.name, amount: 0, count: 0, share: 0),
                                     entries: store.db.entries(ledgerID: nil), income: parent.kind == .income, key: .category)
                    }
                    if !children.isEmpty {
                        Menu("Give subcategories the same look") {
                            Button("Same colour") { store.change(undo: String(localized: "Colours changed")) { $0.passDownLook(of: parentID, icon: false) } }
                            Button("Same colour and icon") { store.change(undo: String(localized: "Icons changed")) { $0.passDownLook(of: parentID, icon: true) } }
                        }
                    }
                }
                Section("Subcategories") {
                    ForEach(children) { c in Button { editing = c } label: { IconLabel(c.name, c.icon) }.foregroundStyle(.primary) }
                        .onMove { from, to in store.reorder(children, from, to) }
                    Button("Add subcategory", systemImage: "plus") {
                        editing = Category(kind: parent.kind, name: "", icon: parent.icon, color: parent.color, parentID: parentID, order: children.count)
                    }
                }
            }
            .navigationTitle(parent.name)
            .toolbar { EditButton() }
            .sheet(item: $editing) { CategoryEditor(category: $0) }
        } else { Color.clear.onAppear { dismiss() } }
    }
}

struct CategoryEditor: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var category: Category
    @State private var merging = false
    @State private var target: UUID?

    private var exists: Bool { store.db.category(category.id) != nil }
    private var used: Int { store.db.transactions.filter { $0.categoryID == category.id }.count }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $category.name)
                    if store.db.children(of: category.id).isEmpty {
                        Picker("Parent category", selection: $category.parentID) {
                            Text("None (main category)").tag(UUID?.none)
                            ForEach(store.db.topCategories(category.kind).filter { $0.id != category.id }) { Text($0.name).tag(Optional($0.id)) }
                        }
                    }
                    if exists { Toggle("Archived", isOn: $category.archived) }
                }
                LedgerChoices(selection: $category.ledgerIDs)
                Section("Icon and colour") { ColorRow(selection: $category.color); IconGrid(selection: $category.icon, color: category.color) }
                if exists {
                    Section {
                        Button("Delete or merge", role: .destructive) { merging = true }
                    } footer: { Text("\(used) records use this category. You can move them to another one.") }
                }
            }
            .navigationTitle(exists ? "Edit category" : "New category")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        store.change { db in
                            if let i = db.categories.firstIndex(where: { $0.id == category.id }) { db.categories[i] = category } else { db.categories.append(category) }
                        }
                        dismiss()
                    }
                    .disabled(category.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .sheet(isPresented: $merging) { mergeSheet }
        }
    }

    private var mergeSheet: some View {
        NavigationStack {
            Form {
                Section { CategoryPicker(title: "Move records to", kind: category.kind, selection: $target, none: "No category") }
                    footer: { Text("\(category.name) and any budget for it will be deleted.") }
                Button("Move and delete", role: .destructive) {
                    store.change(undo: String(localized: "Deleted \(category.name)")) { $0.mergeCategory(category.id, into: target) }
                    merging = false
                    dismiss()
                }
                .disabled(target == category.id || store.db.category(target)?.parentID == category.id)
            }
            .navigationTitle("Delete category")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { merging = false } } }
        }
        .presentationDetents([.medium])
    }
}

// MARK: Ledgers

struct LedgersView: View {
    @Environment(Store.self) private var store
    @State private var editing: Ledger?

    var body: some View {
        let db = store.db
        List {
            Section {
                ForEach(db.ledgers.filter { !$0.archived }) { row($0) }
            } footer: { Text("Keep separate books, for example for a trip or a business. Accounts are shared between ledgers.") }
            let archived = db.ledgers.filter(\.archived)
            if !archived.isEmpty { Section("Archived") { ForEach(archived) { row($0) } } }
        }
        .navigationTitle("Ledgers")
        .toolbar { Button("Add ledger", systemImage: "plus") { editing = Ledger(name: "") } }
        .sheet(item: $editing) { LedgerEditor(ledger: $0) }
    }

    private func row(_ ledger: Ledger) -> some View {
        Button { editing = ledger } label: {
            HStack(spacing: 12) {
                IconBadge(icon: ledger.icon, color: ledger.color, size: 32)
                Text(ledger.name)
                Spacer()
                if store.db.settings.defaultLedgerID == ledger.id { Text("Current").font(.caption).foregroundStyle(.secondary) }
            }
        }
        .foregroundStyle(.primary)
    }
}

struct LedgerEditor: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var ledger: Ledger
    @State private var confirming = false

    private var exists: Bool { store.db.ledger(ledger.id) != nil }
    private var isLast: Bool { !store.db.ledgers.contains { $0.id != ledger.id && !$0.archived } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $ledger.name)
                    if exists { Toggle("Archived", isOn: $ledger.archived).disabled(isLast) }
                }
                Section("Icon and colour") { ColorRow(selection: $ledger.color); IconGrid(selection: $ledger.icon, color: ledger.color) }
                if exists {
                    Section {
                        Button("Copy with its budgets") { copy(false) }
                        Button("Copy with budgets and records") { copy(true) }
                    } footer: { Text("Copied records don't change your account balances.") }
                    Section { Button("Delete ledger and its records", role: .destructive) { confirming = true }.disabled(isLast) }
                }
            }
            .navigationTitle(exists ? "Edit ledger" : "New ledger")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(ledger.name.isEmpty) }
            }
            .confirmationDialog("Delete \(ledger.name) and every record in it?", isPresented: $confirming, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { store.change(undo: String(localized: "Deleted \(ledger.name)")) { $0.deleteLedger(ledger.id) }; dismiss() }
            }
        }
    }

    private func copy(_ records: Bool) {
        store.change { $0.copyLedger(ledger.id, name: "\(ledger.name) copy", withTransactions: records) }
        dismiss()
    }

    private func save() {
        store.change { db in
            if let i = db.ledgers.firstIndex(where: { $0.id == ledger.id }) { db.ledgers[i] = ledger } else { db.ledgers.append(ledger) }
            if ledger.archived, db.settings.defaultLedgerID == ledger.id, let open = db.ledgers.first(where: { !$0.archived }) { db.settings.defaultLedgerID = open.id }
        }
        dismiss()
    }
}

// MARK: Currencies

struct CurrenciesView: View {
    @Environment(Store.self) private var store
    @State private var base = ""
    @State private var adding = "USD"
    @State private var busy = false
    @State private var message: String?

    var body: some View {
        let settings = store.db.settings
        List {
            Section {
                if !base.isEmpty { CurrencyPicker(title: "Main currency", selection: $base) }
            } footer: { Text("Totals, budgets and net worth use this currency. Budget limits keep their number when you change it.") }
            Section {
                Button { update() } label: { HStack { Text("Update rates now"); if busy { Spacer(); ProgressView() } } }.disabled(busy)
                if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
            } footer: {
                VStack(alignment: .leading) {
                    Text("Rates come from the European Central Bank through frankfurter.dev.")
                    if let date = settings.ratesUpdated { Text("Last updated \(date.formatted(date: .abbreviated, time: .shortened))") }
                }
            }
            Section("Value of 1 unit in \(settings.baseCurrency)") {
                ForEach(settings.rates.keys.filter { $0 != settings.baseCurrency }.sorted(), id: \.self) { code in
                    AmountField(title: "\(code)", value: Binding(get: { store.db.settings.rates[code] ?? 0 }, set: { v in if v > 0 { store.change { $0.settings.rates[code] = v } } }))
                }
                CurrencyPicker(title: "Add a currency", selection: $adding)
                Button("Add \(adding)") { store.change { $0.settings.rates[adding] = $0.settings.rates[adding] ?? 1 } }
            }
        }
        .navigationTitle("Currencies")
        .onAppear { base = settings.baseCurrency }
        .onChange(of: base) { old, new in
            guard !old.isEmpty, new != store.db.settings.baseCurrency else { return }
            store.change { db in
                // Restate the saved rates in the new currency where one is known.
                let previous = db.settings.baseCurrency
                if let pivot = db.settings.rates[new], pivot > 0 {
                    var rates = db.settings.rates.mapValues { ($0 / pivot).rounded(8) }
                    rates[previous] = (1 / pivot).rounded(8)
                    rates[new] = nil
                    db.settings.rates = rates
                } else { db.settings.rates = [:] }
                db.settings.baseCurrency = new
            }
        }
    }

    private func update() {
        busy = true
        message = nil
        let base = store.db.settings.baseCurrency
        Task {
            do {
                let rates = try await Rates.fetch(base: base)
                store.change { db in
                    db.settings.rates.merge(rates) { $1 }
                    db.settings.ratesUpdated = Date()
                }
                let missing = store.db.currenciesMissingRates
                message = missing.isEmpty ? String(localized: "Rates updated.") : String(localized: "Rates updated, but there is none for \(missing.joined(separator: ", ")). Enter it by hand.")
            } catch {
                message = String(localized: "Rates could not be updated. Check your connection, or enter them by hand. Not every currency is covered.")
            }
            busy = false
        }
    }
}

// MARK: Import and export

struct ImportView: View {
    @Environment(Store.self) private var store
    @State private var choosing = false
    @State private var reading = false
    @State private var preview: ImportPreview?
    @State private var newAccounts: [String] = []
    @State private var includeDuplicates = false
    @State private var ledger: UUID?
    @State private var done: ImportResult?
    @State private var message: String?

    var body: some View {
        List {
            Section {
                Button("Choose a file", systemImage: "doc.badge.plus") { choosing = true }.disabled(reading)
                if reading { HStack { Text("Reading the file"); Spacer(); ProgressView() } }
                if let message { Text(message) }
                if let done {
                    Button("Undo this import", systemImage: "arrow.uturn.backward", role: .destructive) {
                        store.change { $0.undoImport(done) }
                        self.done = nil
                        message = String(localized: "The import was undone.")
                    }
                }
            } footer: {
                Text(done == nil ? "Works with Excel and CSV files from iCost and iRich, bills from WeChat Pay and Alipay, and any sheet that has Date and Amount headings."
                     : "Check your account balances. If one is wrong, open the account and tap Correct the balance.")
            }
            if preview == nil, done == nil {
                Section("Moving from iCost") {
                    Text("1. In iCost, open Settings, then Bill Export, and export all your records.")
                    Text("2. Save the file to the Files app.")
                    Text("3. Choose it here. You can look through the records before anything is saved.")
                }
            }
            if let preview { summary(preview) }
        }
        .navigationTitle("Import")
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.spreadsheet, UTType(filenameExtension: "xlsx") ?? .spreadsheet, .commaSeparatedText, .tabSeparatedText, .plainText]) { result in
            message = nil
            preview = nil
            done = nil
            switch result {
            case .success(let url): read(url)
            case .failure(let error): message = error.localizedDescription
            }
        }
    }

    @ViewBuilder private func summary(_ preview: ImportPreview) -> some View {
        let duplicates = preview.rows.filter(\.isDuplicate).count
        let rows = preview.rows.filter { includeDuplicates || !$0.isDuplicate }
        Section {
            LabeledContent("Records found", value: "\(preview.rows.count)")
            if duplicates > 0 { Toggle("Include \(duplicates) you already have", isOn: $includeDuplicates) }
            if !newAccounts.isEmpty { LabeledContent("New accounts", value: newAccounts.joined(separator: ", ")) }
            if store.db.ledgers.filter({ !$0.archived }).count > 1, preview.rows.contains(where: \.ledgerName.isEmpty) {
                Picker("Ledger", selection: $ledger) {
                    ForEach(store.db.ledgers.filter { !$0.archived }) { Text($0.name).tag(Optional($0.id)) }
                }
            }
            if !preview.skipped.isEmpty {
                NavigationLink { SkippedLinesView(lines: preview.skipped) } label: { LabeledContent("Lines skipped", value: "\(preview.skipped.count)") }
            }
            Button("Import \(rows.count) records") {
                store.change { done = $0.importRows(rows, into: ledger) }
                message = String(localized: "\(rows.count) records imported.")
                self.preview = nil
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

    private func read(_ url: URL) {
        reading = true
        let db = store.db
        ledger = db.settings.defaultLedgerID
        Task {
            do {
                // Years of records take a moment, so keep the screen responsive meanwhile.
                let found = try await Task.detached(priority: .userInitiated) {
                    let ok = url.startAccessingSecurityScopedResource()
                    defer { if ok { url.stopAccessingSecurityScopedResource() } }
                    let data = try Data(contentsOf: url)
                    if XLSX.isWorkbook(data) { return try db.previewImport(sheets: XLSX.read(data)) }
                    // Alipay saves its bills in an older Chinese encoding.
                    let gb18030 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
                    guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: gb18030) else { throw CocoaError(.fileReadInapplicableStringEncoding) }
                    return try db.previewImport(text)
                }.value
                newAccounts = db.newAccounts(in: found.rows)
                preview = found
            } catch { message = error.localizedDescription }
            reading = false
        }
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

struct ExportView: View {
    @Environment(Store.self) private var store
    @State private var ledger: UUID?
    @State private var all = true
    @State private var filter = SearchFilter()
    @State private var filtering = false
    @State private var interval = DateInterval(start: Calendar.current.startOfDay(for: Date().addingTimeInterval(-30 * 86400)), end: Calendar.current.startOfDay(for: Date().addingTimeInterval(86400)))
    @State private var file: ShareFile?

    private var records: [Transaction] {
        (filter == SearchFilter() ? store.db.transactions : store.db.search(filter)).filter { t in
            (ledger == nil || t.ledgerID == ledger) && (all || (t.date >= interval.start && t.date < interval.end))
        }
    }

    var body: some View {
        List {
            Section {
                Picker("Ledger", selection: $ledger) {
                    Text("All ledgers").tag(UUID?.none)
                    ForEach(store.db.ledgers) { Text($0.name).tag(Optional($0.id)) }
                }
                Toggle("All dates", isOn: $all)
                if !all { DateRangeRows(interval: $interval) }
                Button(filter == SearchFilter() ? "More filters" : "More filters (on)", systemImage: "line.3.horizontal.decrease.circle") { filtering = true }
                LabeledContent("Records", value: "\(records.count)")
            }
            Section {
                Button("Export to Excel", systemImage: "tablecells") {
                    file = .make("iRich-\(Store.stamp("yyyy-MM-dd")).xlsx", XLSX.write(store.db.exportRows(records), numberColumns: [2, 4, 5, 10]))
                }
                Button("Export to CSV", systemImage: "doc.text") {
                    // The mark at the start tells Excel the file is UTF-8.
                    file = .make("iRich-\(Store.stamp("yyyy-MM-dd")).csv", Data(("\u{FEFF}" + CSV.write(store.db.exportRows(records))).utf8))
                }
            }
            .disabled(records.isEmpty)
        }
        .navigationTitle("Export")
        .sheet(isPresented: $filtering) { FilterSheet(filter: $filter) }
        .sheet(item: $file) { ShareSheet(url: $0.url) }
    }
}

// MARK: Security, reminders and preferences

struct SecurityView: View {
    @AppStorage("lockDelay") private var delay = 0
    @AppStorage("useBiometrics") private var biometrics = true
    @State private var isOn = Passcode.isSet
    @State private var setting = false
    @State private var code = ""
    @State private var first: String?
    @State private var message: LocalizedStringKey = "Choose a 6-digit passcode"

    var body: some View {
        List {
            Section {
                Toggle("Passcode", isOn: Binding(get: { isOn }, set: { on in
                    if on { start() } else { _ = Passcode.set(nil); isOn = false }
                }))
                if isOn {
                    Button("Change passcode") { start() }
                    Toggle("Face ID or Touch ID", isOn: $biometrics)
                    Picker("Ask for passcode", selection: $delay) {
                        Text("Right away").tag(0); Text("After 1 minute").tag(60); Text("After 5 minutes").tag(300); Text("After 15 minutes").tag(900)
                    }
                }
            } footer: { Text("If you forget the passcode, the only way back in is to reinstall iRich and restore a backup.") }
        }
        .navigationTitle("Passcode")
        .sheet(isPresented: $setting) {
            VStack(spacing: 28) { Text(message).font(.headline); PinPad(code: $code) { next() } }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func start() { code = ""; first = nil; message = "Choose a 6-digit passcode"; setting = true }

    private func next() {
        defer { code = "" }
        guard let chosen = first else { first = code; message = "Enter it again"; return }
        guard chosen == code else { first = nil; message = "Those didn't match. Choose a passcode"; return }
        if Passcode.set(code) { isOn = true; setting = false } else { first = nil; message = "The passcode could not be saved" }
    }
}

struct RemindersView: View {
    @Environment(Store.self) private var store
    @AppStorage(Reminders.dailyKey) private var daily = false
    @AppStorage(Reminders.timeKey) private var minutes = 21 * 60
    @AppStorage(Reminders.cardKey) private var card = false
    @State private var denied = false

    var body: some View {
        List {
            Section {
                Toggle("Remind me every day to add records", isOn: $daily)
                if daily {
                    DatePicker("Time", selection: Binding(
                        get: { Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date())! },
                        set: { let c = Calendar.current.dateComponents([.hour, .minute], from: $0); minutes = c.hour! * 60 + c.minute! }), displayedComponents: .hourAndMinute)
                }
                Toggle("Remind me 2 days before a card is due", isOn: $card)
            } footer: { if denied { Text("Notifications are off for iRich. Turn them on in the iPhone's Settings app.") } }
        }
        .navigationTitle("Reminders")
        .onChange(of: daily) { _, on in apply(on) }
        .onChange(of: card) { _, on in apply(on) }
        .onChange(of: minutes) { _, _ in Reminders.schedule(store.db) }
    }

    private func apply(_ on: Bool) {
        Task {
            if on { denied = !(await Reminders.allow()) }
            Reminders.schedule(store.db)
        }
    }
}

struct PreferencesView: View {
    @Environment(Store.self) private var store
    @AppStorage("appearance") private var appearance = "system"
    @AppStorage("quickOpen") private var quickOpen = false
    @AppStorage(Locator.key) private var findsPlace = false
    @AppStorage("rowTime") private var showsTime = false
    @AppStorage("rowPlace") private var showsPlace = false
    @AppStorage("rowNoteFirst") private var noteFirst = false
    @AppStorage("keepFilters") private var keepsFilters = false

    var body: some View {
        Form {
            Picker("Appearance", selection: $appearance) { Text("Same as iPhone").tag("system"); Text("Light").tag("light"); Text("Dark").tag("dark") }
            Toggle("Open straight to a new record", isOn: $quickOpen)
            Section {
                Picker("Month starts on day", selection: setting(\.monthStartDay)) { ForEach(1..<29, id: \.self) { Text("\($0)").tag($0) } }
                Picker("Week starts on", selection: setting(\.weekStart)) { Text("Sunday").tag(1); Text("Monday").tag(2); Text("Saturday").tag(7) }
            } footer: { Text("Set the month to start on payday to budget from one salary to the next.") }
            Section {
                AccountPicker(title: "Default account", selection: setting(\.defaultAccountID))
                Toggle("Fill in the place by itself", isOn: $findsPlace)
            } footer: { Text("iRich looks up where you are when you start a new record. Apple Maps turns the position into a name.") }
            Section("In the list of records") {
                Toggle("Show the time", isOn: $showsTime)
                Toggle("Show the place", isOn: $showsPlace)
                Toggle("Show the note before the category", isOn: $noteFirst)
            }
            Section { Toggle("Keep search filters", isOn: $keepsFilters) } footer: { Text("Search opens with the filters you used last time.") }
        }
        .navigationTitle("Preferences")
    }

    private func setting<T>(_ path: WritableKeyPath<Settings, T>) -> Binding<T> {
        Binding(get: { store.db.settings[keyPath: path] }, set: { v in store.change { $0.settings[keyPath: path] = v } })
    }
}

struct ShortcutsHelp: View {
    var body: some View {
        List {
            Section("Shortcuts app and Siri") {
                Text("Search for iRich in the Shortcuts app. Every action has more details under its arrow, such as tags, ledger and currency.")
                Text("Under How to save, choose whether iRich saves right away, asks you first, or opens the filled-in record.")
                Text("Find Record filters and sorts your records. Pass what it finds to Change Records, Delete Records or Export Records.")
            }
            Section("Ideas for automations") {
                Text("Every evening: Get Summary, then Show Notification.")
                Text("Every Sunday: Make Backup File, then Save File.")
                Text("On the first of the month: Export Records for last month, then Send Email.")
                Text("When you arrive at work: Switch Ledger.")
                Text("When a bank message arrives: Record from Text with the message.")
            }
            Section("Record Apple Pay by itself") {
                Text("1. In the Shortcuts app, open Automation, tap +, and choose Transaction.")
                Text("2. Pick your cards, choose Run Immediately, and create a new blank automation.")
                Text("3. Add Record Apple Pay Payment from iRich. Set its Amount, Merchant and Card to the matching parts of the Shortcut Input.")
                Text("4. Name your iRich account like the card in Wallet, so each payment goes to the right account.")
            }
            Section("Record what is on screen") {
                Text("Make a shortcut with Take Screenshot followed by Record from Picture. Then set Back Tap to run it, in Settings, Accessibility, Touch.")
            }
            Section {
                example("irich://add")
                example("irich://expense?amount=12.5&category=Taxi&account=Cash&remark=Airport")
                example("irich://income?amount=500&category=Bonus")
                example("irich://transfer?amount=200&from_account=Cash&to_account=Bank")
                example("irich://smart")
                example("irich://computer")
                example("irich://stats")
            } header: { Text("Links") } footer: {
                Text("Links open the entry screen filled in, for you to check and save. You can also give currency, date (2026.01.31), time (18:30), payee, tag (one#two), discount, fee, book, claim=1 (to claim), noBudget=1 (exclude from budget) and noCount=1 (exclude from income/expense).")
            }
        }
        .navigationTitle("Shortcuts and links")
    }

    private func example(_ text: String) -> some View { Text(text).font(.footnote.monospaced()).textSelection(.enabled) }
}
