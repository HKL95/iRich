import IRichCore
import SwiftUI
import UniformTypeIdentifiers

/// Every page that opens from More.
enum MorePage: String, CaseIterable, Identifiable {
    case budgets, recurring, claims, savings, installments, debts
    case categories, tags, payees, ledgers, templates, currencies, map, computer
    case importing, exporting, backups, sync
    case look, panel, passcode, reminders, preferences, shortcuts, about

    static let planning: [MorePage] = [.budgets, .recurring, .claims, .savings, .installments, .debts]
    static let organising: [MorePage] = [.categories, .tags, .payees, .ledgers, .templates, .currencies, .map, .computer]
    static let data: [MorePage] = [.importing, .exporting, .backups, .sync]
    static let app: [MorePage] = [.look, .panel, .passcode, .reminders, .preferences, .shortcuts, .about]

    var id: String { rawValue }

    /// The English name, which is also the key of its translation.
    var name: String {
        switch self {
        case .budgets: "Budgets"
        case .recurring: "Recurring"
        case .claims: "Claims"
        case .savings: "Savings"
        case .installments: "Installments"
        case .debts: "Lent and borrowed"
        case .categories: "Categories"
        case .tags: "Tags"
        case .payees: "Payees"
        case .ledgers: "Ledgers"
        case .templates: "Templates"
        case .currencies: "Currencies"
        case .map: "Map"
        case .computer: "Edit on a computer"
        case .importing: "Import"
        case .exporting: "Export"
        case .backups: "Backups"
        case .sync: "Sync and family"
        case .look: "Layout and look"
        case .panel: "Live panel"
        case .passcode: "Passcode"
        case .reminders: "Reminders"
        case .preferences: "Preferences"
        case .shortcuts: "Shortcuts and links"
        case .about: "About"
        }
    }
    var title: LocalizedStringKey { LocalizedStringKey(name) }

    var icon: String {
        switch self {
        case .budgets: "gauge.with.needle"
        case .recurring: "repeat"
        case .claims: "person.badge.clock"
        case .savings: "star"
        case .installments: "square.stack.3d.up"
        case .debts: "person.2"
        case .categories: "square.grid.2x2"
        case .tags: "tag"
        case .payees: "storefront"
        case .ledgers: "books.vertical"
        case .templates: "bolt"
        case .currencies: "dollarsign.arrow.circlepath"
        case .map: "map"
        case .computer: "desktopcomputer"
        case .importing: "square.and.arrow.down"
        case .exporting: "square.and.arrow.up"
        case .backups: "icloud"
        case .sync: "arrow.triangle.2.circlepath.icloud"
        case .look: "paintbrush"
        case .panel: "rectangle.topthird.inset.filled"
        case .passcode: "lock"
        case .reminders: "bell"
        case .preferences: "slider.horizontal.3"
        case .shortcuts: "link"
        case .about: "info.circle"
        }
    }

    var color: String {
        switch self {
        case .budgets, .map, .importing: "blue"
        case .recurring, .currencies, .exporting: "green"
        case .claims, .templates, .reminders: "orange"
        case .savings, .look: "pink"
        case .panel: "indigo"
        case .installments, .categories, .shortcuts: "purple"
        case .debts, .ledgers, .sync: "teal"
        case .tags, .computer: "indigo"
        case .payees: "brown"
        case .backups: "cyan"
        case .passcode, .preferences, .about: "gray"
        }
    }

    /// Other words someone may search for, in both languages.
    private var hints: String {
        switch self {
        case .budgets: "limit spending 限额"
        case .recurring: "repeat subscription rent salary coming up 订阅 周期"
        case .claims: "reimbursement paid back 报销"
        case .savings: "goal 52 weeks challenge 目标"
        case .installments: "loan monthly 贷款"
        case .debts: "loan debt owe repay 借 欠"
        case .categories: "subcategory icon colour 图标"
        case .tags: "label"
        case .payees: "merchant shop store 商店"
        case .ledgers: "book 账簿"
        case .templates: "quick add 快捷"
        case .currencies: "exchange rate money 汇率"
        case .map: "place location 地点"
        case .computer: "pc mac browser wifi 网页"
        case .importing: "icost excel csv wechat alipay match balances 微信 支付宝"
        case .exporting: "excel csv share"
        case .backups: "icloud restore 恢复"
        case .sync: "icloud devices share 共享"
        case .look: "wallpaper background picture photo video effect 壁纸 背景 动态 theme colour font tab bar cards row size icons 主题 颜色 字体"
        case .panel: "top rotating ticker clock stock news widget 顶部 滚动 面板"
        case .passcode: "face id touch lock security 面容 安全"
        case .reminders: "notification card due 通知"
        case .preferences: "settings dark mode appearance month start week default account delete 设置 深色"
        case .shortcuts: "siri automation apple pay url 自动化"
        case .about: "version update sidestore 版本 更新"
        }
    }

    func matches(_ text: String) -> Bool {
        let words = text.split(separator: " ")
        let all = "\(name) \(tr(name)) \(hints)"
        return words.allSatisfy { all.localizedCaseInsensitiveContains($0) }
    }

    /// Where things stand, in a few words and without amounts.
    @MainActor func status(_ db: Database) -> String? {
        switch self {
        case .budgets:
            guard let budget = db.monthBudget(db.periods.interval(.month, containing: Date())) else { return nil }
            return String(localized: "\(budget.fraction.formatted(.percent.precision(.fractionLength(0)))) used")
        case .recurring:
            let next = db.recurring.filter { !$0.paused && !$0.isFinished(db.periods) }.map { ($0.date(at: $0.nextIndex, db.periods), $0.name) }.min { $0.0 < $1.0 }
            return next.map { "\($0.0.formatted(.dateTime.day().month())) · \($0.1)" }
        case .claims: return db.pendingClaims.isEmpty ? nil : String(localized: "\(db.pendingClaims.count) to claim")
        case .savings: return count(db.savings.filter { $0.archived != true }.count)
        case .installments: return count(db.installments.filter { max($0.nextIndex, $0.postedPeriods) < $0.periods }.count)
        case .debts:
            let people = db.accounts.filter { ($0.type == .receivable || $0.type == .payable) && !$0.archived }
            guard !people.isEmpty else { return nil }
            let balances = db.balances()
            return count(people.filter { balances[$0.id] != 0 }.count)
        default: return nil
        }
    }

    private func count(_ n: Int) -> String? { n == 0 ? nil : String(localized: "\(n) in progress") }

    @MainActor @ViewBuilder var page: some View {
        switch self {
        case .budgets: BudgetsView()
        case .recurring: RecurringView()
        case .claims: ClaimsView()
        case .savings: SavingsView()
        case .installments: InstallmentsView()
        case .debts: DebtsView()
        case .categories: CategoriesView()
        case .tags: TagsView()
        case .payees: PayeesView()
        case .ledgers: LedgersView()
        case .templates: TemplatesView()
        case .currencies: CurrenciesView()
        case .map: RecordsMap()
        case .computer: DeskView()
        case .importing: ImportView()
        case .exporting: ExportView()
        case .backups: BackupsView()
        case .sync: SyncView()
        case .look: LayoutView()
        case .panel: PanelView()
        case .passcode: SecurityView()
        case .reminders: RemindersView()
        case .preferences: PreferencesView()
        case .shortcuts: ShortcutsHelp()
        case .about: AboutView()
        }
    }
}

struct MoreView: View {
    @Environment(Store.self) private var store
    @AppStorage("hideAmounts") private var hidden = false
    @State private var path: [MorePage] = []
    @State private var text = ""
    @State private var choosing = false

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if text.trimmingCharacters(in: .whitespaces).isEmpty { PanelRow(); sections } else { results }
            }
            .listLook()
            .panelBar()
            .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find a page or setting")
            .navigationTitle("More")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Favourites", systemImage: "star") { choosing = true } }
            .navigationDestination(for: MorePage.self) { $0.page.navigationBarTitleDisplayMode(.inline) }
            .sheet(isPresented: $choosing) { FavouritePages() }
        }
    }

    @ViewBuilder private var results: some View {
        let found = MorePage.allCases.filter { $0.matches(text) }
        if found.isEmpty { ContentUnavailableView.search(text: text) }
        ForEach(found) { row($0) }.listRowBackground(Color.cardRow)
    }

    @ViewBuilder private var sections: some View {
        let pins = Layout.shared.pins
        if !pins.isEmpty { Section { grid("Favourites", pins) }.listRowBackground(Color.cardRow) }
        Section {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(MorePage.planning) { tile($0) }
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        }
        Section { grid("Organise", MorePage.organising) }.listRowBackground(Color.cardRow)
        Section { grid("Your data", MorePage.data) }.listRowBackground(Color.cardRow)
        Section {
            Toggle(isOn: $hidden) { label("Hide amounts", "eye.slash", "gray") }
            ForEach(MorePage.app) { row($0) }
        }
        .listRowBackground(Color.cardRow)
    }

    /// A planning page with how it stands now.
    private func tile(_ page: MorePage) -> some View {
        let status = page.status(store.db)
        return Button { path.append(page) } label: {
            HStack(spacing: 10) {
                IconBadge(icon: page.icon, color: page.color, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(page.title).font(.subheadline.weight(.semibold)).lineLimit(2).minimumScaleFactor(0.85)
                    if let status { Text(status).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 64)
            .background(Color.cardFill, in: RoundedRectangle(cornerRadius: 20))
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(page.title)
        .accessibilityValue(status ?? "")
    }

    private func grid(_ title: LocalizedStringKey, _ pages: [MorePage]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            CardTitle(title)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6, alignment: .top), count: 4), spacing: 14) {
                ForEach(pages) { page in
                    Button { path.append(page) } label: {
                        VStack(spacing: 6) {
                            IconBadge(icon: page.icon, color: page.color, size: 44)
                            Text(page.title).font(.caption).lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.85)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityLabel(page.title)
                }
            }
        }
        .padding(.vertical, 6)
    }

    private func row(_ page: MorePage) -> some View {
        NavigationLink(value: page) { label(page.title, page.icon, page.color) }
    }

    private func label(_ title: LocalizedStringKey, _ icon: String, _ color: String) -> some View {
        HStack(spacing: 12) { IconBadge(icon: icon, color: color, size: 30); Text(title) }
    }
}

/// Chooses which pages stay at the top of More, and in what order.
private struct FavouritePages: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let layout = Layout.shared
        NavigationStack {
            List {
                if !layout.pins.isEmpty {
                    Section {
                        ForEach(layout.pins) { page in row(page, "minus.circle.fill", .red) { layout.pins.removeAll { $0 == page } } }
                            .onMove { layout.pins.move(fromOffsets: $0, toOffset: $1) }
                    } footer: { Text("Touch and hold a row, then drag it to change the order.") }
                }
                Section("Add to favourites") {
                    ForEach(MorePage.allCases.filter { !layout.pins.contains($0) }) { page in row(page, "plus.circle.fill", .green) { layout.pins.append(page) } }
                }
            }
            .listLook()
            .navigationTitle("Favourites")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func row(_ page: MorePage, _ symbol: String, _ tint: Color, _ act: @escaping () -> Void) -> some View {
        Button { Layout.shared.animate(act) } label: {
            HStack(spacing: 12) {
                IconBadge(icon: page.icon, color: page.color, size: 30)
                Text(page.title).foregroundStyle(Color.primary)
                Spacer()
                Image(systemName: symbol).foregroundStyle(tint)
            }
        }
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
                        let children = db.children(of: c.id)
                        HStack(spacing: 12) {
                            IconBadge(icon: c.icon, color: c.color, size: 36)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(c.name)
                                if !children.isEmpty { HStack(spacing: 5) { ForEach(children.prefix(8)) { IconBadge(icon: $0.icon, color: $0.color, size: 22) } } }
                            }
                            Spacer()
                            if !children.isEmpty { Text("\(children.count)").foregroundStyle(.secondary) }
                        }
                    }
                }
                .onMove { from, to in reorder(db.topCategories(kind), from, to) }
            }
            if !db.categoriesToMatch.isEmpty {
                Section {
                    Button("Match icons to names", systemImage: "wand.and.stars") { store.change(undo: String(localized: "Icons changed")) { $0.matchCategoryIcons() } }
                } footer: { Text("Categories that never got an icon of their own get one that fits their name.") }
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
                    ForEach(children) { c in Button { editing = c } label: { HStack(spacing: 12) { IconBadge(icon: c.icon, color: c.color, size: 32); Text(c.name) } }.foregroundStyle(.primary) }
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
    /// The icon that iRich filled in, until the user picks another.
    @State private var filledIn: String?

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
            .onAppear { if !exists, filledIn == nil { filledIn = category.icon } }
            .onChange(of: category.name) { _, name in
                // Follows the name of a new category while it is typed.
                guard !exists, category.icon == filledIn, let icon = CategoryIcon.match(name) else { return }
                category.icon = icon
                filledIn = icon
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
    @AppStorage("ratesTurned") private var isTurned = false
    @State private var message: String?

    var body: some View {
        @Bindable var live = LiveRates.shared
        let settings = store.db.settings
        List {
            Section {
                if !base.isEmpty { CurrencyPicker(title: "Main currency", selection: $base) }
            } footer: { Text("Totals, budgets and net worth use this currency. Budget limits keep their number when you change it.") }
            Section {
                Toggle("Update rates automatically", isOn: $live.isOn).accessibilityIdentifier("live-rates")
                Button { update() } label: { HStack { Text("Update rates now"); if live.isBusy { Spacer(); ProgressView() } } }.disabled(live.isBusy)
                if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Rates are updated when you open iRich and every minute while you use it. Currencies you use come from Yahoo Finance, others from the European Central Bank through frankfurter.dev. Only the names of the currencies are sent, never your amounts.")
                    if let date = settings.ratesUpdated { Text("Last updated \(date.formatted(date: .abbreviated, time: .shortened))") }
                }
            }
            Section {
                Picker("Direction", selection: $isTurned) {
                    Text("Into \(settings.baseCurrency)").tag(false); Text("From \(settings.baseCurrency)").tag(true)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("rates-direction")
                ForEach(settings.rates.keys.filter { $0 != settings.baseCurrency }.sorted(), id: \.self) { code in
                    AmountField(title: "\(code)", value: rate(code)).id("\(code) \(isTurned)")
                }
                CurrencyPicker(title: "Add a currency", selection: $adding)
                Button("Add \(adding)") { store.change { $0.settings.rates[adding] = $0.settings.rates[adding] ?? 1 } }
            } header: {
                if isTurned { Text("What 1 \(settings.baseCurrency) buys") } else { Text("Value of 1 unit in \(settings.baseCurrency)") }
            } footer: {
                if live.isOn { Text("Automatic updates replace a rate you type. Turn them off to keep your own.") }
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

    /// A saved rate is the value of 1 unit in the main currency. Turned round, it is what 1 of the main currency buys.
    private func rate(_ code: String) -> Binding<Decimal> {
        Binding(get: {
            let saved = store.db.settings.rates[code] ?? 0
            return isTurned && saved > 0 ? (1 / saved).rounded(6) : saved
        }, set: { typed in
            if typed > 0 { store.change { $0.settings.rates[code] = isTurned ? (1 / typed).rounded(10) : typed } }
        })
    }

    private func update() {
        message = nil
        Task {
            switch await LiveRates.shared.update(store, isAsked: true) {
            case .updated: message = String(localized: "Rates updated.")
            case .missing(let codes): message = String(localized: "Rates updated, but there is none for \(codes.joined(separator: ", ")). Enter it by hand.")
            case .failed: message = String(localized: "Rates could not be updated. Check your connection, or enter them by hand. Not every currency is covered.")
            }
        }
    }
}

// MARK: Export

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
    @AppStorage("rowTime") private var showsTime = true
    @AppStorage("rowPlace") private var showsPlace = false
    @AppStorage("rowNoteFirst") private var noteFirst = false
    @AppStorage("keepFilters") private var keepsFilters = false
    @State private var deleting = false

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
            Section {
                Button("Delete all records", role: .destructive) { deleting = true }.disabled(store.db.transactions.isEmpty)
            } footer: { Text("Accounts, categories and budgets stay. You can also run Delete All Records in the Shortcuts app.") }
        }
        .navigationTitle("Preferences")
        .confirmationDialog("Delete all \(store.db.transactions.count) records in iRich?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete all records", role: .destructive) {
                do { try store.deleteAllRecords() } catch { store.notice = error.localizedDescription }
            }
        } message: {
            Text("A copy is kept on this iPhone under Backups.") + Text(verbatim: SyncFolder.url == nil ? "" : " " + String(localized: "Devices that sync with this one will change too."))
        }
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
                Text("Delete All Records empties iRich in one go. It asks first and keeps a copy under Backups.")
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
