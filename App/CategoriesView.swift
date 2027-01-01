import IRichCore
import SwiftUI

/// Every category on one page. Swipe to delete or move, drag to reorder, or select many at once.
struct CategoriesView: View {
    @Environment(Store.self) private var store
    @State private var kind: CategoryKind
    /// Main categories whose subcategories are showing.
    @State private var open = Set<UUID>()
    @State private var search = ""
    @State private var selection = Set<UUID>()
    @State private var mode = EditMode.inactive
    @State private var editing: Category?
    @State private var deletion = CategoryDeletion()
    @State private var deletingChosen = false

    init(kind: CategoryKind = .expense) { _kind = State(initialValue: kind) }

    private enum Row: Identifiable {
        case category(Category)
        /// The button under a main category's subcategories.
        case add(Category)

        var categoryID: UUID? {
            if case .category(let c) = self { c.id } else { nil }
        }

        var id: String {
            switch self {
            case .category(let c): c.id.uuidString
            case .add(let c): "add " + c.id.uuidString
            }
        }
    }

    private var isSelecting: Bool { mode == .active }

    private var rows: [Row] {
        let db = store.db
        if !search.isEmpty {
            return db.topCategories(kind).flatMap { [$0] + db.children(of: $0.id) }
                .filter { $0.name.localizedCaseInsensitiveContains(search) }.map { .category($0) }
        }
        return db.topCategories(kind).flatMap { main -> [Row] in
            guard isSelecting || open.contains(main.id) else { return [.category(main)] }
            let inside = db.children(of: main.id).map { Row.category($0) }
            return [.category(main)] + inside + (isSelecting ? [] : [.add(main)])
        }
    }

    var body: some View {
        let db = store.db, rows = self.rows
        List(selection: $selection) { Group {
            Section {
                Picker("Type", selection: $kind) { Text("Expense").tag(CategoryKind.expense); Text("Income").tag(CategoryKind.income) }.pickerStyle(.segmented)
                    .selectionDisabled()
            }
            Section {
                ForEach(rows) { row in
                    switch row {
                    case .category(let c): line(c).tag(c.id).moveDisabled(!search.isEmpty)
                    case .add(let parent):
                        Button("Add subcategory", systemImage: "plus") { editing = db.newCategory(inside: parent) }
                            .padding(.leading, 34)
                            .selectionDisabled()
                            .moveDisabled(true)
                    }
                }
                .onMove { from, to in drag(rows, from, to) }
            } header: {
                if search.isEmpty, !isSelecting {
                    let all = Set(db.topCategories(kind).map(\.id))
                    HStack {
                        Text("Swipe a category to delete or move it")
                        Spacer()
                        Button(open.isSuperset(of: all) ? "Collapse all" : "Expand all") {
                            Layout.shared.animate { if open.isSuperset(of: all) { open.subtract(all) } else { open.formUnion(all) } }
                        }
                        .font(.footnote)
                    }
                    .textCase(nil)
                }
            }
            if search.isEmpty, !isSelecting {
                Section {
                    NavigationLink { CategoryRulesView() } label: { LabeledContent("Category rules", value: "\(db.categoryRules?.count ?? 0)") }
                }
            }
            if !db.categoriesToMatch.isEmpty, !isSelecting {
                Section {
                    Button("Match icons to names", systemImage: "wand.and.stars") { store.change(undo: String(localized: "Icons changed")) { $0.matchCategoryIcons() } }
                } footer: { Text("Categories that never got an icon of their own get one that fits their name.") }
            }
            let archived = db.categories.filter { $0.kind == kind && $0.archived }
            if !archived.isEmpty, !isSelecting {
                Section("Archived") {
                    ForEach(archived) { c in
                        Button(c.name) { editing = c }
                            .swipeActions(edge: .trailing) {
                                Button("Delete", systemImage: "trash") { deletion.ask(c, in: store) }.tint(.red)
                                Button("Restore", systemImage: "arrow.uturn.up") { archive(c, false) }.tint(.blue)
                            }
                            .selectionDisabled()
                    }
                }
            }
        }.listRowBackground(Color.cardRow) }
        .listLook()
        .environment(\.editMode, $mode)
        .searchable(text: $search, prompt: Text("Find a category"))
        .navigationTitle("Categories")
        .toolbar {
            Button(isSelecting ? "Done" : "Select") {
                Layout.shared.animate { mode = isSelecting ? .inactive : .active }
                selection = []
            }
            Button("Add category", systemImage: "plus") { editing = Category(kind: kind, name: "", icon: "tag", color: "blue", order: db.topCategories(kind).count) }
        }
        .safeAreaInset(edge: .bottom) { if isSelecting { actions } }
        .onChange(of: kind) { _, _ in selection = [] }
        // Choosing a main category chooses what is in it too, where it can be seen.
        .onChange(of: selection) { old, new in
            let added = new.subtracting(old).flatMap { store.db.children(of: $0).map(\.id) }
            let removed = old.subtracting(new).flatMap { store.db.children(of: $0).map(\.id) }
            let result = new.union(added).subtracting(removed)
            if result != new { selection = result }
        }
        .sheet(item: $editing) { CategoryEditor(category: $0) }
        .categoryDeletion($deletion)
    }

    private func line(_ c: Category) -> some View {
        let db = store.db, children = db.children(of: c.id), isMain = c.parentID == nil, isOpen = open.contains(c.id)
        return HStack(spacing: 12) {
            // While selecting, a button would take the tap that should choose the row.
            if isSelecting { name(c) } else {
                Button { editing = c } label: { name(c) }.buttonStyle(.plain)
            }
            if isMain, search.isEmpty, !isSelecting {
                Button { Layout.shared.animate { if open.remove(c.id) == nil { open.insert(c.id) } } } label: {
                    HStack(spacing: 6) {
                        if !children.isEmpty { Text("\(children.count)") }
                        Image(systemName: "chevron.down").font(.caption.bold()).rotationEffect(.degrees(isOpen ? 0 : -90))
                    }
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 44, minHeight: 36, alignment: .trailing)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(isOpen ? String(localized: "Hide subcategories of \(c.name)") : String(localized: "Show subcategories of \(c.name)"))
            }
        }
        .padding(.leading, isMain || !search.isEmpty ? 0 : 34)
        .swipeActions(edge: .trailing) {
            Button("Delete", systemImage: "trash") { deletion.ask(c, in: store) }.tint(.red)
            Button("Archive", systemImage: "archivebox") { archive(c, true) }.tint(.gray)
        }
        .swipeActions(edge: .leading) {
            if isMain { Button("Add subcategory", systemImage: "plus") { editing = db.newCategory(inside: c) }.tint(.blue) }
            Button("Delete or merge", systemImage: "arrow.triangle.merge") { deletion.deleting = c }.tint(.indigo)
        }
    }

    private func name(_ c: Category) -> some View {
        HStack(spacing: 12) {
            IconBadge(icon: c.icon, color: c.color, size: c.parentID == nil ? 36 : 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(c.name)
                if !search.isEmpty, let parent = store.db.category(c.parentID) { Text(parent.name).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }

    /// What can be done with the chosen ones.
    private var actions: some View {
        let db = store.db, shown = rows.compactMap(\.categoryID)
        return ActionBar {
            Button(selection.isSuperset(of: shown) && !shown.isEmpty ? "Select none" : "Select all") {
                selection = selection.isSuperset(of: shown) ? [] : Set(shown)
            }
            Spacer()
            Menu("Move") {
                Button("Make main categories") { move(under: nil) }
                Divider()
                ForEach(db.topCategories(kind).filter { !selection.contains($0.id) }) { main in Button(main.name) { move(under: main.id) } }
            }
            .disabled(selection.isEmpty)
            Spacer()
            Button("Delete \(selection.count)", role: .destructive) {
                if db.records(inCategories: selection) == 0 { deleteChosen() } else { deletingChosen = true }
            }
            .foregroundStyle(selection.isEmpty ? Color.secondary : .red)
            .disabled(selection.isEmpty)
            .confirmationDialog("\(db.records(inCategories: selection)) records are filed in these categories.", isPresented: $deletingChosen, titleVisibility: .visible) {
                Button("Delete \(selection.count)", role: .destructive) { deleteChosen() }
            } message: { Text("The records stay. Those of a deleted subcategory move to its main category, the others have no category.") }
        }
    }

    private func deleteChosen() {
        let ids = selection
        store.change(undo: String(localized: "Deleted \(ids.count) categories")) { $0.removeCategories(ids) }
        selection = []
        mode = .inactive
    }

    private func move(under parent: UUID?) {
        let ids = selection
        store.change(undo: String(localized: "Categories moved")) { $0.moveCategories(ids, under: parent) }
        if let parent { open.insert(parent) }
        selection = []
        mode = .inactive
    }

    private func archive(_ c: Category, _ archived: Bool) {
        store.change(undo: archived ? String(localized: "Archived \(c.name)") : String(localized: "Restored \(c.name)")) { db in
            if let i = db.categories.firstIndex(where: { $0.id == c.id }) { db.categories[i].archived = archived }
        }
    }

    private func drag(_ rows: [Row], _ from: IndexSet, _ to: Int) {
        var after = rows
        after.move(fromOffsets: from, toOffset: to)
        let shown = after.compactMap(\.categoryID)
        let moved = from.compactMap { rows[$0].categoryID }
        store.change { db in
            for id in moved { db.arrangeCategories(shown, moved: id) }
        }
    }
}

extension Database {
    /// A blank subcategory with its main category's look.
    func newCategory(inside parent: Category) -> Category {
        Category(kind: parent.kind, name: "", icon: parent.icon, color: parent.color, parentID: parent.id, order: children(of: parent.id).count)
    }
}

/// A category that is about to be deleted, once the user has said where its records go.
struct CategoryDeletion {
    var deleting: Category?

    /// Deletes at once, with Undo, when nothing is lost. A main category with records or subcategories asks first.
    @MainActor mutating func ask(_ c: Category, in store: Store) {
        let db = store.db, inside = db.categories.filter { $0.parentID == c.id }
        if c.parentID != nil {
            let parent = db.category(c.parentID)?.name ?? ""
            let title = db.records(inCategories: [c.id]) > 0 ? String(localized: "Deleted \(c.name), records moved to \(parent)") : String(localized: "Deleted \(c.name)")
            store.change(undo: title) { $0.removeCategories([c.id]) }
        } else if inside.isEmpty, db.records(inCategories: [c.id]) == 0 {
            store.change(undo: String(localized: "Deleted \(c.name)")) { $0.removeCategories([c.id]) }
        } else {
            deleting = c
        }
    }
}

extension View {
    // One screen holds the whole question. A screen opened from a question box closed again as the box did.
    func categoryDeletion(_ state: Binding<CategoryDeletion>) -> some View {
        sheet(item: state.deleting) { DeleteCategorySheet(category: $0) }
    }
}

/// Deletes a category after moving its records to another one.
struct DeleteCategorySheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    var category: Category
    @State private var target: UUID?
    @State private var keepsSubcategories = false

    var body: some View {
        let db = store.db
        let inside = db.categories.filter { $0.parentID == category.id }
        // The ones that will be gone can't take the records.
        let going = Set([category.id] + (keepsSubcategories ? [] : inside.map(\.id)))
        let count = db.records(inCategories: going)
        let choices = db.topCategories(category.kind).flatMap { [$0] + db.children(of: $0.id) }.filter { !going.contains($0.id) }
        NavigationStack {
            List { Group {
                Section {
                    if !inside.isEmpty { Toggle("Keep the subcategories", isOn: $keepsSubcategories) }
                    Button(count > 0 && target != nil ? "Move and delete" : "Delete", role: .destructive) {
                        store.change(undo: String(localized: "Deleted \(category.name)")) {
                            $0.deleteCategory(category.id, movingRecordsTo: target, keepingSubcategories: keepsSubcategories)
                        }
                        dismiss()
                    }
                } footer: { Text("\(count) records are filed here. Choose below where they go. \(category.name) and any budget for it will be deleted.") }
                if count > 0 {
                    Section("Move records to") {
                        choice(nil, Label("No category", systemImage: "minus.circle"), indented: false)
                        ForEach(choices) { c in choice(c.id, IconLabel(c.name, c.icon), indented: c.parentID != nil && !going.contains(c.parentID!)) }
                    }
                }
            }.listRowBackground(Color.cardRow) }
            .listLook()
            .navigationTitle(Text("Delete \(category.name)?"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .onChange(of: keepsSubcategories) { _, keeps in
                if !keeps, let target, store.db.category(target)?.parentID == category.id { self.target = nil }
            }
        }
    }

    private func choice(_ id: UUID?, _ label: some View, indented: Bool) -> some View {
        Button { target = id } label: {
            HStack {
                label.foregroundStyle(Color.primary).padding(.leading, indented ? 24 : 0)
                Spacer()
                if target == id { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
            }
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(target == id ? .isSelected : [])
    }
}

struct CategoryEditor: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var category: Category
    @State private var merging = false
    /// The icon that iRich filled in, until the user picks another.
    @State private var filledIn: String?

    private var exists: Bool { store.db.category(category.id) != nil }
    private var used: Int { store.db.transactions.filter { $0.categoryID == category.id }.count }

    var body: some View {
        NavigationStack {
            Form { Group {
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
                if let saved = store.db.category(category.id) { inside(saved) }
                LedgerChoices(selection: $category.ledgerIDs)
                Section("Icon and colour") { ColorRow(selection: $category.color); IconGrid(selection: $category.icon, color: category.color) }
                if exists {
                    Section {
                        Button("Delete or merge", role: .destructive) { merging = true }
                    } footer: { Text("\(used) records use this category. You can move them to another one.") }
                }
            }.listRowBackground(Color.cardRow) }
            .listLook()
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
                        store.change { keep(&$0) }
                        dismiss()
                    }
                    .disabled(category.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            // Once it is deleted there is nothing left to edit.
            .sheet(isPresented: $merging, onDismiss: { if !exists { dismiss() } }) { DeleteCategorySheet(category: category) }
        }
    }

    private func keep(_ db: inout Database) {
        if let i = db.categories.firstIndex(where: { $0.id == category.id }) { db.categories[i] = category } else { db.categories.append(category) }
    }

    /// Its records and, for a main category, what can be done with everything in it.
    private func inside(_ saved: Category) -> some View {
        Section {
            NavigationLink("Show records") {
                SliceRecords(slice: Slice(id: saved.id.uuidString, categoryID: saved.id, name: saved.name, amount: 0, count: 0, share: 0),
                             entries: store.db.entries(ledgerID: nil), income: saved.kind == .income, key: .category)
            }
            if !store.db.children(of: saved.id).isEmpty {
                Menu("Give subcategories the same look") {
                    Button("Same colour") { store.change(undo: String(localized: "Colours changed")) { keep(&$0); $0.passDownLook(of: saved.id, icon: false) } }
                    Button("Same colour and icon") { store.change(undo: String(localized: "Icons changed")) { keep(&$0); $0.passDownLook(of: saved.id, icon: true) } }
                }
            }
        }
    }
}
