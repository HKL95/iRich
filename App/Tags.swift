import IRichCore
import SwiftUI

/// Rename, join, colour, group, sort and archive tags.
struct TagsView: View {
    @Environment(Store.self) private var store
    @State private var editing: TagStyle?
    @State private var text = ""

    var body: some View {
        let all = store.db.arrangedTags.filter { text.isEmpty || $0.name.localizedCaseInsensitiveContains(text) }
        let counts = Dictionary(store.db.transactions.flatMap(\.tags).map { ($0, 1) }, uniquingKeysWith: +)
        let open = all.filter { !$0.archived }, archived = all.filter(\.archived)
        let groups = open.map(\.group).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        List { Group {
            if store.db.arrangedTags.isEmpty { EmptyNote(title: "No tags yet", icon: "tag", text: "Tags you add to records appear here. You can also make them in advance.") }
            ForEach(groups, id: \.self) { group in
                let rows = open.filter { $0.group == group }
                Section(group.isEmpty ? String(localized: groups.count > 1 ? "No group" : "Tags") : group) {
                    ForEach(rows) { row($0, counts) }.onMove { from, to in move(rows, from, to) }
                }
            }
            if !archived.isEmpty { Section("Archived") { ForEach(archived) { row($0, counts) } } }
        }.listRowBackground(Color.cardRow) }
        .listLook()
        .searchable(text: $text)
        .navigationTitle("Tags")
        .toolbar {
            EditButton()
            Button("Add tag", systemImage: "plus") { editing = TagStyle(name: "") }
        }
        .sheet(item: $editing) { TagEditor(original: $0) }
    }

    private func row(_ tag: TagStyle, _ counts: [String: Int]) -> some View {
        Button { editing = tag } label: {
            HStack(spacing: 12) {
                Circle().fill(Color.named(tag.color)).frame(width: 12, height: 12)
                Text(verbatim: "#\(tag.name)").foregroundStyle(Color.primary)
                Spacer()
                Text("\(counts[tag.name] ?? 0)").foregroundStyle(.secondary)
            }
        }
    }

    private func move(_ rows: [TagStyle], _ from: IndexSet, _ to: Int) {
        var moved = rows
        moved.move(fromOffsets: from, toOffset: to)
        let ids = Set(rows.map(\.id))
        // Give every tag a number, keeping the others where they are around the moved group.
        var next = moved.makeIterator()
        let order = store.db.arrangedTags.map { ids.contains($0.id) ? next.next() ?? $0 : $0 }
        store.change { db in
            for (n, tag) in order.enumerated() { var tag = tag; tag.order = n; db.saveTag(tag) }
        }
    }
}

struct TagEditor: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let original: TagStyle
    @State private var tag: TagStyle
    @State private var deleting = false

    init(original: TagStyle) {
        self.original = original
        _tag = State(initialValue: original)
    }

    private var isNew: Bool { original.name.isEmpty }
    private var name: String { tag.name.trimmingCharacters(in: CharacterSet(charactersIn: "# ,;")) }
    private var joins: Bool { name != original.name && store.db.arrangedTags.contains { $0.name == name } }

    var body: some View {
        let groups = Set(store.db.arrangedTags.map(\.group)).subtracting([""]).sorted()
        NavigationStack {
            Form { Group {
                Section {
                    TextField("Name", text: $tag.name).textInputAutocapitalization(.never)
                    TextField("Group, such as Trips or Projects", text: $tag.group)
                    Suggestions(options: groups, text: tag.group) { tag.group = $0 }
                } footer: {
                    if joins { Text("There is already a tag with this name. Saving joins the two.") }
                    else if !isNew { Text("A new name is changed on every record.") }
                }
                Section("Icon and colour") { ColorRow(selection: $tag.color) }
                if !isNew {
                    Section {
                        Toggle("Archived", isOn: $tag.archived)
                        NavigationLink("Show records") {
                            RecordList(transactions: store.db.transactions.filter { $0.tags.contains(original.name) }.sorted { $0.date > $1.date }) { EmptyView() }
                                .navigationTitle("#\(original.name)")
                        }
                        Button("Delete tag", role: .destructive) { deleting = true }
                    } footer: { Text("An archived tag stays on its records but isn't suggested any more.") }
                }
            }.listRowBackground(Color.cardRow) }
            .listLook()
            .navigationTitle(isNew ? "New tag" : "Edit tag")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(name.isEmpty) }
            }
            .confirmationDialog("Remove this tag from every record? The records stay.", isPresented: $deleting, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { store.change(undo: String(localized: "Tag deleted")) { $0.deleteTag(original.name) }; dismiss() }
            }
        }
    }

    private func save() {
        let joined = joins
        store.change { db in
            if !isNew { db.renameTag(original.name, to: name) }
            // When two tags join, the one that was there keeps its look.
            guard !joined else { return }
            var style = db.tagStyle(name)
            (style.color, style.group, style.archived) = (tag.color, tag.group.trimmingCharacters(in: .whitespaces), tag.archived)
            if isNew { style.order = db.arrangedTags.count }
            db.saveTag(style)
        }
        dismiss()
    }
}

/// Ticks several tags, for the search filters.
struct TagChooser: View {
    @Environment(Store.self) private var store
    @Binding var selection: Set<String>

    var body: some View {
        List { Group {
            ForEach(store.db.arrangedTags) { tag in
                Button { if selection.remove(tag.name) == nil { selection.insert(tag.name) } } label: {
                    HStack {
                        Text(verbatim: "#\(tag.name)").foregroundStyle(Color.primary)
                        Spacer()
                        if selection.contains(tag.name) { Image(systemName: "checkmark") }
                    }
                }
            }
        }.listRowBackground(Color.cardRow) }
        .listLook()
        .navigationTitle("Tags")
        .toolbar { Button("Clear") { selection = [] }.disabled(selection.isEmpty) }
    }
}

struct PayeesView: View {
    @Environment(Store.self) private var store
    @State private var text = ""
    @State private var editing: String?
    @State private var name = ""

    var body: some View {
        let db = store.db, base = db.settings.baseCurrency
        let spent = Dictionary(db.entries(ledgerID: nil).filter { !$0.isIncome && !$0.payee.isEmpty }.map { ($0.payee, $0.amount) }, uniquingKeysWith: +)
        let list = db.allPayees.filter { text.isEmpty || $0.localizedCaseInsensitiveContains(text) }
        List { Group {
            if db.allPayees.isEmpty { EmptyNote(title: "No payees yet", icon: "storefront", text: "Shops and people you add to records appear here.") }
            ForEach(list, id: \.self) { payee in
                NavigationLink {
                    RecordList(transactions: db.transactions.filter { $0.payee == payee }.sorted { $0.date > $1.date }) { EmptyView() }
                        .navigationTitle(payee).navigationBarTitleDisplayMode(.inline)
                } label: { HStack { Text(payee); Spacer(); MoneyText(spent[payee] ?? 0, base).foregroundStyle(.secondary) } }
                .swipeActions {
                    Button("Rename", systemImage: "pencil") { name = payee; editing = payee }.tint(.blue)
                    Button("Remove", systemImage: "xmark") { store.change(undo: String(localized: "Removed \(payee)")) { $0.renamePayee(payee, to: "") } }.tint(.red)
                }
            }
        }.listRowBackground(Color.cardRow) }
        .listLook()
        .searchable(text: $text)
        .navigationTitle("Payees")
        .alert("Rename payee", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
            TextField("Name", text: $name)
            Button("Save") {
                let new = name.trimmingCharacters(in: .whitespaces)
                if let old = editing, !new.isEmpty { store.change(undo: String(localized: "Renamed \(old)")) { $0.renamePayee(old, to: new) } }
                editing = nil
            }
            Button("Cancel", role: .cancel) { editing = nil }
        } message: { Text("This changes every record. Using a name you already have joins the two.") }
    }
}
