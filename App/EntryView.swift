import IRichCore
import PhotosUI
import SwiftUI

/// The keypad screen for adding or changing one transaction.
struct EntryView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    private let isNew: Bool
    /// When set, the result goes back to the caller instead of into the records.
    private let onDone: ((Transaction) -> Void)?
    /// Templates may leave the amount open.
    private let allowsZero: Bool
    @AppStorage(Locator.key) private var findsPlace = false
    @State private var choosingAccount = false
    @State private var splitting: Transaction?
    @State private var savedCount = 0
    @State private var t: Transaction
    @State private var calculator: Calculator
    @State private var details = false
    @State private var choosingDate = false
    @State private var problem: String?
    @FocusState private var noteFocused: Bool
    @State private var repeats: RepeatChoice
    /// Set once the user picks an account, which iRich then leaves alone.
    @State private var accountPicked = false
    /// The category came from the note, so a better note may change it.
    @State private var guessed = false
    @State private var memory: PayeeMemory?
    @State private var picks: [Database.Pick] = []

    init(request: EntryRequest, allowsZero: Bool = false, repeats: RepeatChoice = .never, onDone: ((Transaction) -> Void)? = nil) {
        _repeats = State(initialValue: repeats)
        self.allowsZero = allowsZero
        isNew = request.isNew
        self.onDone = onDone
        _t = State(initialValue: request.transaction)
        _calculator = State(initialValue: Calculator(value: request.transaction.amount))
    }

    private var isLinked: Bool { t.refundOf != nil || t.claimOf != nil }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if t.kind == .transfer {
                    TransferPanel(t: $t)
                } else {
                    CategoryGrid(kind: t.kind == .income ? .income : .expense, ledger: t.ledgerID, selection: chosenCategory)
                }
                VStack(spacing: 10) {
                    // Everything that is tapped often sits down here, within reach of a thumb.
                    if !noteFocused {
                        if !picks.isEmpty { pickRow }
                        if !isLinked { typeRow }
                    }
                    amount
                    controls
                    if !noteFocused { Keypad(calculator: $calculator, save: save, next: isNew && onDone == nil ? saveAndStartNext : nil) }
                }
                // Without this, the categories above squeeze the amount until it is tiny.
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 14).padding(.bottom, 8)
                .background { UnevenRoundedRectangle(topLeadingRadius: 26, topTrailingRadius: 26).fill(Color.cardFill).ignoresSafeArea(edges: .bottom) }
            }
            .pageBackground()
            .navigationTitle(isNew ? "New record" : "Edit record")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                if !isNew, onDone == nil {
                    ToolbarItem(placement: .primaryAction) { Button("Delete record", systemImage: "trash", role: .destructive, action: delete).tint(.red) }
                }
                // The keys have their own Save. This one is for when they make way for the keyboard.
                if noteFocused { ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).bold() } }
            }
            .onAppear { loadPicks(); memory = PayeeMemory(store.db) }
            .onChange(of: t.note) { _, note in guess(from: note) }
            .onChange(of: t.ledgerID) { _, _ in loadPicks() }
            .onChange(of: t.kind) { _, kind in
                loadPicks()
                // A category of the other type no longer fits. One that came with a template does.
                if kind == .transfer || store.db.category(t.categoryID)?.kind != (kind == .income ? .income : .expense) { t.categoryID = nil }
            }
            // A typed amount for the account belongs to that account and currency only.
            .onChange(of: t.accountID) { _, _ in t.accountAmount = nil }
            .onChange(of: t.currency) { _, _ in t.accountAmount = nil }
            .sensoryFeedback(.success, trigger: savedCount)
            .task { await addPlace() }
            .sheet(isPresented: $choosingAccount) {
                AccountChooser(ledger: t.ledgerID, selection: t.accountID, split: isNew && onDone == nil && !isLinked ? { startSplit() } : nil) { choose($0) }
            }
            .sheet(item: $splitting) { whole in
                SplitSheet(whole: whole) { parts in
                    store.change { $0.saveSplit(whole, parts: parts) }
                    dismiss()
                }
            }
            .sheet(isPresented: $details) { EntryDetails(t: $t) }
            .sheet(isPresented: $choosingDate) { dateSheet }
            .alert("Can't save yet", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("OK") {}
            } message: { Text(LocalizedStringKey(problem ?? "")) }
        }
        .interactiveDismissDisabled(!calculator.text.isEmpty && isNew)
    }

    private var typeRow: some View {
        HStack(spacing: 10) {
            Picker("Type", selection: $t.kind) {
                Text("Expense").tag(TransactionKind.expense)
                Text("Income").tag(TransactionKind.income)
                Text("Transfer").tag(TransactionKind.transfer)
            }
            .pickerStyle(.segmented)
            if isNew, onDone == nil {
                Group {
                    TemplateMenu { fill(from: $0) }
                    Button("Smart entry", systemImage: "wand.and.stars", action: openSmartEntry)
                }
                .labelStyle(.iconOnly).buttonStyle(.bordered).buttonBorderShape(.circle)
            }
        }
        .padding(.horizontal)
    }

    /// What is recorded often. One tap fills it in, and Save is right below.
    private var pickRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(picks) { pick in
                    let p = pick.transaction, category = store.db.category(p.categoryID)
                    Button { use(p) } label: {
                        HStack(spacing: 5) {
                            IconImage(icon: category?.icon ?? "arrow.left.arrow.right").frame(maxWidth: 18, maxHeight: 18)
                            Text(verbatim: "\(p.payee.isEmpty ? category?.name ?? "" : p.payee) \(p.amount.money(p.currency))").font(.footnote).lineLimit(1)
                        }
                    }
                    .buttonStyle(.bordered).tint(.secondary)
                }
            }
            .padding(.horizontal)
        }
    }

    private func use(_ p: Transaction) {
        var filled = p.repeated(on: t.date)
        filled.id = t.id
        t = filled
        calculator = Calculator(value: filled.amount)
        accountPicked = true
        guessed = false
    }

    private func loadPicks() {
        picks = isNew && onDone == nil && !isLinked ? store.db.quickPicks(t.kind, ledgerID: t.ledgerID) : []
    }

    /// Tapping a category also chooses the account usually used for it.
    private var chosenCategory: Binding<UUID?> {
        Binding(get: { t.categoryID }, set: { id in
            t.categoryID = id
            guessed = false
            guard isNew, !accountPicked, let id, let usual = store.db.usualAccount(for: id, currency: t.currency, ledgerID: t.ledgerID) else { return }
            t.accountID = usual
        })
    }

    /// A note such as "netflix" chooses the category, unless the user has.
    private func guess(from note: String) {
        guard isNew, t.kind != .transfer, t.categoryID == nil || guessed, let memory,
              let found = store.db.guessCategory(for: note, kind: t.kind == .income ? .income : .expense, memory: memory) else { return }
        t.categoryID = found
        guessed = true
    }

    /// What it was for on the left and how much on the right, right above the keys.
    private var amount: some View {
        HStack(alignment: .center, spacing: 12) {
            TextField("Note", text: $t.note)
                .focused($noteFocused)
                .submitLabel(.done)
                .frame(minHeight: 44)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("note")
            VStack(alignment: .trailing, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(t.currency).font(.subheadline).foregroundStyle(.secondary)
                    Text(calculator.text.isEmpty ? "0" : calculator.text)
                        .font(.system(size: 38, weight: .semibold, design: .rounded))
                        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.4)
                        .foregroundStyle(t.kind == .income ? Color.income : Color.primary)
                        .contentTransition(.numericText())
                        .animation(Layout.shared.motion, value: calculator.text)
                }
                if calculator.hasOperator, let value = calculator.value {
                    Text("= \(value.money(t.currency))").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal)
    }

    private var controls: some View {
        VStack(spacing: 10) {
            if noteFocused { Suggestions(options: store.db.noteSuggestions(for: t.categoryID, matching: t.note), text: t.note) { t.note = $0; noteFocused = false }.padding(.horizontal) }
            if let account = store.db.account(t.accountID), t.kind != .transfer, account.currency != t.currency, let value = calculator.value, value > 0 {
                ChargedRow(t: $t, amount: value.rounded(4), account: account).padding(.horizontal)
            }
            HStack(spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        if t.kind != .transfer { accountButton }
                        dateButton
                        if onDone == nil, !isLinked, t.source == nil || t.source == .imported { repeatButton }
                        if t.kind == .expense, t.claim != .settled {
                            chip("To claim", "person.badge.clock", Binding(get: { t.claim == .pending }, set: { t.claim = $0 ? .pending : .none }))
                        }
                    }
                    .padding(.leading)
                }
                Button { details = true } label: { Label("Details", systemImage: "slider.horizontal.3") }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.bordered)
                    .padding(.trailing)
            }
        }
    }

    private var dateButton: some View {
        Button { choosingDate = true } label: {
            HStack(spacing: 6) {
                Image(systemName: "calendar")
                if Calendar.current.isDateInToday(t.date) { Text("Today") } else if Calendar.current.isDateInYesterday(t.date) { Text("Yesterday") } else {
                    Text(Calendar.current.isDate(t.date, equalTo: Date(), toGranularity: .year) ? t.date.formatted(.dateTime.day().month()) : t.date.formatted(.dateTime.day().month().year()))
                }
            }
            .font(.subheadline)
        }
        .buttonStyle(.bordered).tint(.secondary)
        .accessibilityIdentifier("date")
    }

    private var repeatButton: some View {
        Menu {
            Picker("Repeat", selection: $repeats) {
                ForEach(RepeatChoice.allCases) { Text($0.title).tag($0) }
            }
        } label: {
            // Only the sign until it is used, so the other buttons stay in view.
            HStack(spacing: 6) {
                Image(systemName: "repeat")
                if repeats != .never { Text(repeats.short) }
            }
            .font(.subheadline)
        }
        .buttonStyle(.bordered).tint(repeats == .never ? Color.secondary : Color.accentColor)
        .accessibilityLabel(repeats.short)
        .accessibilityIdentifier("repeat")
    }

    private var dateSheet: some View {
        NavigationStack {
            DatePicker("Date", selection: $t.date).datePickerStyle(.graphical).labelsHidden().padding(.horizontal)
                .frame(maxHeight: .infinity, alignment: .top)
                .navigationTitle("Date")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Today") { t.date = Date() } }
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { choosingDate = false } }
                }
        }
        .presentationDetents([.height(520)])
    }

    private func chip(_ title: LocalizedStringKey, _ icon: String, _ isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) { Label(title, systemImage: icon).font(.subheadline) }.toggleStyle(.button).buttonStyle(.bordered)
    }

    /// Fills the page in from a template, keeping the date.
    private func fill(from template: Template) {
        var filled = template.transaction
        filled.id = UUID()
        filled.date = t.date
        t = filled
        calculator = Calculator(value: filled.amount)
    }

    private func openSmartEntry() {
        dismiss()
        // This page has to close before another one can open.
        Task { @MainActor in try? await Task.sleep(for: .milliseconds(600)); store.pendingLink = .smart }
    }

    private var accountButton: some View {
        Button { choosingAccount = true } label: {
            HStack(spacing: 6) {
                IconImage(icon: store.db.account(t.accountID)?.icon ?? "creditcard").frame(maxWidth: 22, maxHeight: 22)
                Text(store.db.account(t.accountID)?.name ?? String(localized: "No account")).lineLimit(1)
            }
        }
        .buttonStyle(.bordered)
        .accessibilityIdentifier("account")
    }

    private func choose(_ id: UUID?) {
        accountPicked = true
        t.accountID = id
        if isNew, let account = store.db.account(id) { t.currency = account.currency }
    }

    /// Looks up the place for a new record when the user has turned that on.
    private func addPlace() async {
        guard findsPlace, isNew, onDone == nil, t.place.isEmpty, t.latitude == nil, !store.isDemo, let here = await Locator.here() else { return }
        let name = await Locator.name(of: here)
        // The user may have filled it in meanwhile.
        guard t.place.isEmpty, t.latitude == nil else { return }
        t.latitude = here.coordinate.latitude
        t.longitude = here.coordinate.longitude
        t.place = name
    }

    /// The record as it should be saved, or nil after telling the user what is wrong.
    private func checked() -> Transaction? {
        guard let value = calculator.value else { problem = "You can't divide by zero."; return nil }
        var draft = t
        draft.amount = value.rounded(4)
        let isOpen = allowsZero && draft.amount == 0
        if isOpen { draft.amount = 1; draft.discount = 0 }
        do {
            draft = try store.db.checked(draft)
        } catch {
            problem = (error as? EntryProblem)?.rawValue ?? error.localizedDescription
            return nil
        }
        if isOpen { draft.amount = 0 }
        return draft
    }

    private func save() {
        guard let done = checked() else { return }
        if let onDone { onDone(done) } else if repeats == .never { store.change { $0.save(done) } } else { store.repeatRecord(done, repeats) }
        dismiss()
    }

    private func delete() {
        let id = t.id
        dismiss()
        store.change(undo: String(localized: "Record deleted")) { $0.delete([id]) }
    }

    /// Saves and stays open for the next one, keeping the account, date and ledger.
    private func saveAndStartNext() {
        guard let done = checked() else { return }
        if repeats == .never { store.change { $0.save(done) } } else { store.repeatRecord(done, repeats) }
        repeats = .never
        guessed = false
        savedCount += 1
        var next = Transaction(ledgerID: done.ledgerID, kind: done.kind, amount: 0, currency: done.currency, date: done.date)
        next.accountID = done.accountID
        next.toAccountID = done.toAccountID
        (next.place, next.latitude, next.longitude) = (done.place, done.latitude, done.longitude)
        t = next
        calculator = Calculator(value: 0)
        loadPicks()
    }

    private func startSplit() {
        choosingAccount = false
        guard let whole = checked() else { return }
        // The account list has to close before another sheet can open.
        Task { try? await Task.sleep(for: .milliseconds(500)); splitting = whole }
    }
}

/// The categories to choose from: the main ones in a row, and under them each group with its subcategories.
struct CategoryGrid: View {
    @Environment(Store.self) private var store
    var kind: CategoryKind
    var ledger: UUID?
    @Binding var selection: UUID?
    @State private var editing: Category?
    @State private var managing = false
    @State private var deletion = CategoryDeletion()

    private var openParent: UUID? {
        guard let c = store.db.category(selection) else { return nil }
        return c.parentID ?? c.id
    }

    var body: some View {
        VStack(spacing: 0) {
            if Layout.shared.groupsCategories { grouped } else { compact }
        }
        .overlay(alignment: .bottom) { UndoBar().padding(.bottom, 8) }
        // The chosen one may have been deleted from here.
        .onChange(of: store.db.categories) { _, _ in
            if selection != nil, store.db.category(selection) == nil { selection = nil }
        }
        .sheet(item: $editing) { CategoryEditor(category: $0) }
        .sheet(isPresented: $managing) {
            NavigationStack {
                CategoriesView(kind: kind)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { managing = false } } }
            }
            .overlay(alignment: .bottom) { UndoBar().padding(.bottom, 72) }
        }
        .categoryDeletion($deletion)
    }

    /// Held on a category while recording, so it can be put right without leaving.
    @ViewBuilder private func changes(_ c: Category) -> some View {
        Button("Edit", systemImage: "pencil") { editing = c }
        if c.parentID == nil { Button("Add subcategory", systemImage: "plus") { editing = store.db.newCategory(inside: c) } }
        Button("Delete", systemImage: "trash", role: .destructive) { deletion.ask(c, in: store) }
        Button("Edit categories", systemImage: "square.grid.2x2") { managing = true }
    }

    private var manageButton: some View {
        Button("Edit categories", systemImage: "square.and.pencil") { managing = true }
            .font(.subheadline)
            .buttonStyle(.bordered)
            .padding(.vertical, 4)
    }

    private struct CategoryGroup: Identifiable {
        var parent: Category?
        var items: [Category]
        var id: UUID { parent?.id ?? Self.single }
        /// The group of categories that have no subcategories.
        static let single = UUID()
        /// Differs from the icon in the top row, which would otherwise be scrolled to instead.
        var place: String { "group " + id.uuidString }
    }

    private var groups: [CategoryGroup] {
        let all = store.db.topCategories(kind, in: ledger).map { CategoryGroup(parent: $0, items: store.db.children(of: $0.id, in: ledger)) }
        let alone = all.filter(\.items.isEmpty).compactMap(\.parent)
        return all.filter { !$0.items.isEmpty } + (alone.isEmpty ? [] : [CategoryGroup(parent: nil, items: alone)])
    }

    /// Categories without subcategories share the last group.
    private func place(of category: UUID, in groups: [CategoryGroup]) -> String? {
        (groups.first { $0.id == category } ?? groups.last)?.place
    }

    @ViewBuilder private var grouped: some View {
        let groups = self.groups
        if groups.contains(where: { $0.parent != nil }) {
            ScrollViewReader { scroll in
                // With only one or two groups there is nothing to jump to.
                if groups.count > 2 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 2) {
                            ForEach(store.db.topCategories(kind, in: ledger)) { c in
                                CategoryButton(category: c, isOn: openParent == c.id, size: 38, lines: 1) {
                                    selection = c.id
                                    Layout.shared.animate { scroll.scrollTo(place(of: c.id, in: groups), anchor: .top) }
                                }
                                .frame(width: 66)
                                .contextMenu { changes(c) }
                            }
                        }
                        .padding(.horizontal, 10)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 8)
                }
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(groups) { group in card(group).id(group.place) }
                        manageButton
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 10)
                }
                .onAppear {
                    // Changing a record opens on its own category.
                    if let openParent { scroll.scrollTo(place(of: openParent, in: groups), anchor: .top) }
                }
            }
            .frame(maxHeight: .infinity)
        } else { compact }
    }

    private func card(_ group: CategoryGroup) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let parent = group.parent {
                Button { Layout.shared.animate { selection = parent.id } } label: {
                    HStack(spacing: 8) {
                        IconBadge(icon: parent.icon, color: parent.color, size: 24)
                        Text(parent.name).font(.subheadline.weight(.semibold))
                        if selection == parent.id { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.named(parent.color)) }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .contextMenu { changes(parent) }
            } else {
                Text("More categories").font(.subheadline.weight(.semibold))
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4, alignment: .top), count: 5), spacing: 10) {
                ForEach(group.items) { c in
                    // A second tap on a subcategory goes back to the whole category.
                    CategoryButton(category: c, isOn: selection == c.id) { Layout.shared.animate { selection = selection == c.id ? group.parent?.id : c.id } }
                        .contextMenu { changes(c) }
                }
            }
        }
        .padding(10)
        .background(Color.cardFill, in: RoundedRectangle(cornerRadius: 20))
    }

    @ViewBuilder private var compact: some View {
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4, alignment: .top), count: 5), spacing: 12) {
                ForEach(store.db.topCategories(kind, in: ledger)) { c in
                    CategoryButton(category: c, isOn: openParent == c.id) { Layout.shared.animate { selection = c.id } }
                        .contextMenu { changes(c) }
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 4)
            manageButton
        }
        .frame(maxHeight: .infinity)
        if let parent = openParent, !store.db.children(of: parent, in: ledger).isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(store.db.children(of: parent, in: ledger)) { child in
                        Button { selection = selection == child.id ? parent : child.id } label: { IconLabel(child.name, child.icon) }
                            .buttonStyle(.bordered)
                            .tint(selection == child.id ? Color.income : Color.secondary)
                            .contextMenu { changes(child) }
                    }
                }
                .padding(.horizontal)
            }
            .padding(.vertical, 8)
        }
    }
}

/// A category's icon over its name. The chosen one is filled with its colour.
struct CategoryButton: View {
    var category: Category
    var isOn: Bool
    var size: CGFloat = 46
    var lines = 2
    var act: () -> Void

    var body: some View {
        let color = Color.named(category.color)
        Button(action: act) {
            VStack(spacing: 5) {
                IconImage(icon: category.icon)
                    .symbolVariant(.fill)
                    .font(.system(size: size * (category.icon.isEmojiIcon ? 0.55 : 0.42)))
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.3))
                    .foregroundStyle(isOn ? Color.white : color)
                    .background(isOn ? color : color.opacity(0.15), in: RoundedRectangle(cornerRadius: size * 0.3))
                Text(category.name).font(.caption2).lineLimit(lines).multilineTextAlignment(.center).minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(category.name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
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
        Form { Group {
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
        }.listRowBackground(Color.cardRow) }
        .listLook()
        .onChange(of: t.accountID) { _, id in if let a = store.db.account(id) { t.currency = a.currency } }
    }
}

struct Keypad: View {
    @Binding var calculator: Calculator
    var save: () -> Void
    var next: (() -> Void)?
    private let rows: [[Character]] = [["7", "8", "9", "÷"], ["4", "5", "6", "×"], ["1", "2", "3", "−"], [".", "0", "⌫", "+"]]

    var body: some View {
        VStack(spacing: 7) {
            ForEach(rows, id: \.self) { row in
                HStack(spacing: 7) {
                    ForEach(row, id: \.self) { key($0) }
                }
            }
            HStack(spacing: 7) {
                if let next, !calculator.hasOperator {
                    Button(action: next) { Text("Save and add another").font(.subheadline).lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity, minHeight: 34) }
                        .buttonStyle(.bordered)
                }
                Button { calculator.hasOperator ? calculator.equals() : save() } label: {
                    Text(calculator.hasOperator ? "=" : "Save").font(.headline).frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(.horizontal)
    }

    private func key(_ k: Character) -> some View {
        Button { if k == "⌫" { calculator.delete() } else { calculator.press(k) } } label: {
            Group {
                if k == "⌫" { Image(systemName: "delete.left") } else { Text(k == "." ? Locale.current.decimalMark : String(k)) }
            }
            .font(.title2)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(Color("+−×÷⌫".contains(k) ? UIColor.secondarySystemFill : UIColor.quaternarySystemFill), in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(PressStyle())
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
            Form { Group {
                Section {
                    LedgerPicker(selection: $t.ledgerID)
                    CurrencyPicker(selection: $t.currency)
                    if t.kind != .transfer { AmountField(title: "Discount", value: $t.discount) }
                }
                Section {
                    TextField("Payee", text: $t.payee)
                    Suggestions(options: store.db.allPayees, text: t.payee) { t.payee = $0 }
                    PlaceField(t: $t)
                }
                TagSection(tags: $t.tags)
                Section {
                    if t.kind == .expense, t.claim != .settled {
                        Toggle("To claim", isOn: Binding(get: { t.claim == .pending }, set: { t.claim = $0 ? .pending : .none }))
                    }
                    Toggle("Exclude from budget", isOn: $t.excludeFromBudget)
                    Toggle("Exclude from income/expense", isOn: $t.excludeFromStats)
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        if t.kind == .expense, t.claim != .settled { Text("To claim: someone will pay you back, so it isn't counted as your expense.") }
                        Text("Exclude from budget: it doesn't use up any budget.")
                        Text("Exclude from income/expense: it isn't counted in your totals, charts or budgets. Your account balance still changes.")
                    }
                }
                Section("Photos") {
                    PhotosPicker(selection: $picks, maxSelectionCount: 6, matching: .images) { Label("Add photos", systemImage: "photo.badge.plus") }
                    ForEach(t.photos, id: \.self) { name in
                        if let image = Store.photo(name) { Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 180) }
                    }
                    .onDelete { t.photos.remove(atOffsets: $0) }
                }
            }.listRowBackground(Color.cardRow) }
            .listLook()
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
            Suggestions(options: store.db.offeredTags.filter { !tags.contains($0) }, text: text) { add($0) }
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
