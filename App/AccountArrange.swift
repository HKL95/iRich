import IRichCore
import SwiftUI

/// Puts types and accounts in order by dragging them. An account dragged under another type moves to it.
struct AccountArrangeView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    /// The ledger the page shows, so the same accounts are listed here.
    var ledger: UUID?
    @State private var typesOnly = false
    @State private var editing: AccountKind?
    @State private var icons = false
    @State private var problem: String?

    var body: some View {
        let db = store.db.scoped(to: ledger), shelves = db.shelves
        NavigationStack {
            List {
                Section {
                    Picker("Arrange", selection: $typesOnly.animation(Layout.shared.motion)) {
                        Text("Accounts").tag(false)
                        Text("Types only").tag(true)
                    }
                    .pickerStyle(.segmented)
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(typesOnly ? "Drag a type to change where its group shows." : "Drag ≡ to change the order. Drop an account under another type to move it there.")
                        if let name = db.ledger(ledger)?.name { Text("This order is for \(name) only. A change of type applies to every ledger.") }
                    }
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
                Section {
                    if typesOnly {
                        ForEach(shelves) { shelf in type(shelf, db).moveDisabled(shelf.ids.isEmpty) }
                            .onMove { from, to in
                                var new = shelves
                                new.move(fromOffsets: from, toOffset: to)
                                save(new)
                            }
                    } else {
                        ForEach(shelves.rows, id: \.self) { row in
                            switch row {
                            case .type(let heading):
                                if let shelf = shelves.first(where: { $0.heading == heading }) {
                                    type(shelf, db).moveDisabled(shelf.ids.isEmpty).listRowBackground(Layout.shared.accentColor.opacity(0.14))
                                }
                            case .account(let id):
                                if let account = db.account(id) { line(account) }
                            }
                        }
                        .onMove { from, to in
                            if let row = from.first { save(shelves.moving(row: row, to: to)) }
                        }
                    }
                }
                .listRowBackground(Color.cardRow)
                Section {
                    Button("New type", systemImage: "plus") { editing = AccountKind(name: "") }
                    Button("Icons and logos", systemImage: "photo") { icons = true }
                }
                .listRowBackground(Color.cardRow)
            }
            .environment(\.editMode, .constant(.active))
            .listLook()
            .navigationTitle("Arrange accounts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.accessibilityIdentifier("arrange-accounts-done") } }
            .navigationDestination(isPresented: $icons) { AccountTypesView() }
            .sheet(item: $editing) { AccountKindEditor(kind: $0) }
            .alert("Not moved", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) { Button("OK") {} } message: { Text(problem ?? "") }
        }
    }

    /// A type's own row. The user's types open for renaming, icon and colour.
    private func type(_ shelf: AccountShelf, _ db: Database) -> some View {
        let kind = db.kind(shelf.heading)
        return HStack(spacing: 10) {
            IconImage(icon: db.icon(of: shelf.heading)).frame(width: 22, height: 22).foregroundStyle(Layout.shared.accentColor).accessibilityHidden(true)
            Text(verbatim: shelf.heading).font(.headline).lineLimit(1)
            Text(verbatim: "\(shelf.ids.count)").font(.caption).foregroundStyle(.secondary)
            Spacer(minLength: 4)
            if let kind {
                Button("Edit type", systemImage: "pencil") { editing = kind }.labelStyle(.iconOnly).buttonStyle(.borderless)
                    .accessibilityIdentifier("edit-type-\(shelf.heading)")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("arrange-type-\(shelf.heading)")
    }

    private func line(_ account: Account) -> some View {
        HStack(spacing: 12) {
            IconBadge(icon: account.icon, color: account.color, size: 28)
            Text(verbatim: account.name).lineLimit(1)
        }
        .padding(.leading, 14)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("arrange-\(account.name)")
    }

    private func save(_ shelves: [AccountShelf]) {
        var after = store.db
        let left = after.shelve(shelves, in: ledger)
        let moved = after.accounts.filter { a in store.db.account(a.id).map { $0.heading != a.heading } ?? false }
        // Only a change of type is worth an undo. A new order is put right by dragging again.
        if let account = moved.first {
            store.change(undo: String(localized: "Moved to \(account.heading)")) { $0.shelve(shelves, in: ledger) }
        } else {
            store.change { $0.shelve(shelves, in: ledger) }
        }
        if !left.isEmpty { problem = cantMove(left) }
    }
}
