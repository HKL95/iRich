import IRichCore
import SwiftUI

extension Database {
    /// The symbol of a heading: that of the type the user made, or else of the type iRich comes with.
    func icon(of heading: String) -> String {
        kind(heading)?.icon ?? AccountType.allCases.first { $0.title == heading }?.icon ?? "folder"
    }

    /// The banks and wallets whose tiles are in use.
    var brandsInUse: [Brand] { Array(Set(accounts.filter { !$0.archived }.compactMap(\.icon.iconBrand))).sorted { $0.id < $1.id } }
}

/// Every type an account can move to, as the rows of a menu.
struct HomeChoices: View {
    @Environment(Store.self) private var store
    var pick: (AccountHome) -> Void

    var body: some View {
        let kinds = store.db.kinds
        if !kinds.isEmpty {
            Section("My types") { ForEach(kinds) { kind in Button { pick(.kind(kind.name)) } label: { IconLabel(kind.name, kind.icon) } } }
        }
        Section("Types") {
            // These two need terms, which only the account's own page can ask for.
            ForEach(AccountType.allCases.filter { $0 != .loan && $0 != .allowance }, id: \.self) { type in
                Button { pick(.type(type)) } label: { Label(type.title, systemImage: type.icon) }
            }
        }
    }
}

/// Moves accounts to a type, and says so when some have to stay.
@MainActor
func moveAccounts(_ ids: Set<UUID>, to home: AccountHome, in store: Store) -> String? {
    var left: [Account] = []
    let title = String(localized: "Moved to \(home.title)")
    store.change(undo: title) { left = $0.move(ids, to: home) }
    guard !left.isEmpty else { return nil }
    return String(localized: "\(left.map(\.name).joined(separator: ", ")) can't become this type, because of its limit, statement day or repayment terms. A type of your own can hold it.")
}

/// The user's own types, the logos, and the type of every account, in one place.
struct AccountTypesView: View {
    @Environment(Store.self) private var store
    @State private var chosen: Set<UUID> = []
    @State private var editing: AccountKind?
    @State private var problem: String?

    var body: some View {
        let db = store.db, accounts = db.accounts.filter { !$0.archived }.sorted { $0.order < $1.order }
        let kinds = db.kinds, currencies = Array(Set(accounts.map(\.currency))).sorted()
        List { Group {
            Section {
                ForEach(kinds) { kind in
                    Button { editing = kind } label: {
                        HStack(spacing: 12) {
                            IconBadge(icon: kind.icon, color: kind.color, size: 32)
                            Text(verbatim: kind.name).foregroundStyle(Color.primary)
                            Spacer()
                            Text(verbatim: "\(accounts.filter { $0.group == kind.name }.count)").foregroundStyle(.secondary)
                            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
                        }
                    }
                }
                Button("New type", systemImage: "plus") { editing = AccountKind(name: "") }
                NavigationLink { AccountOrderView() } label: { Label("Change the order", systemImage: "arrow.up.arrow.down") }
            } header: { Text("My types") } footer: { Text("Make types such as Family, Overseas or Emergency fund, and put any account in them.") }
            LogoSection()
            Section {
                ForEach(accounts) { account in
                    HStack(spacing: 12) {
                        Button { chosen = chosen.symmetricDifference([account.id]) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: chosen.contains(account.id) ? "checkmark.circle.fill" : "circle").font(.title3)
                                    .foregroundStyle(chosen.contains(account.id) ? Layout.shared.accentColor : Color.secondary)
                                IconBadge(icon: account.icon, color: account.color, size: 32)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(verbatim: account.name).foregroundStyle(Color.primary).lineLimit(1)
                                    Text(verbatim: account.currency).font(.caption2).foregroundStyle(Color.secondary)
                                }
                                Spacer(minLength: 0)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("pick-\(account.name)")
                        .accessibilityAddTraits(chosen.contains(account.id) ? .isSelected : [])
                        Menu { HomeChoices { move([account.id], $0) } } label: {
                            HStack(spacing: 4) { Text(verbatim: account.heading).lineLimit(1); Image(systemName: "chevron.up.chevron.down").font(.caption2.bold()) }.font(.subheadline)
                        }
                    }
                }
            } header: {
                HStack {
                    Text("Accounts")
                    Spacer()
                    Menu("Select") {
                        Button("All") { chosen = Set(accounts.map(\.id)) }
                        Button("None") { chosen = [] }
                        if currencies.count > 1 {
                            Section("By currency") { ForEach(currencies, id: \.self) { code in Button(code) { chosen = Set(accounts.filter { $0.currency == code }.map(\.id)) } } }
                        }
                    }
                    .font(.subheadline)
                }
            } footer: { Text("Tap accounts to choose several and move them together. Balances and records stay as they are.") }
        }.listRowBackground(Color.cardRow) }
        .listLook()
        .safeAreaInset(edge: .bottom) {
            if !chosen.isEmpty {
                ActionBar {
                    Text("\(chosen.count) selected").font(.subheadline)
                    Spacer()
                    Menu { HomeChoices { move(chosen, $0) } } label: { Label("Move to…", systemImage: "folder").font(.subheadline.weight(.semibold)) }
                        .accessibilityIdentifier("move-accounts")
                }
            }
        }
        .navigationTitle("Types and icons")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { AccountKindEditor(kind: $0) }
        .alert("Not moved", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) { Button("OK") {} } message: { Text(problem ?? "") }
    }

    private func move(_ ids: Set<UUID>, _ home: AccountHome) {
        Layout.shared.animate { problem = moveAccounts(ids, to: home, in: store); chosen = [] }
    }
}

private struct LogoSection: View {
    @Environment(Store.self) private var store

    var body: some View {
        @Bindable var logos = Logos.shared
        let brands = store.db.brandsInUse, none = brands.filter { logos.hasNone($0) }.map(\.name)
        Section {
            Toggle("Get logos automatically", isOn: $logos.isOn)
            if logos.isOn {
                Button { logos.clear(); Task { await logos.want(brands) } } label: {
                    HStack { Text("Get the logos again"); if logos.isLoading { Spacer(); ProgressView() } }
                }
                .disabled(logos.isLoading || brands.isEmpty)
                if !none.isEmpty { Text("No logo found for \(none.joined(separator: ", ")). They keep their coloured tile.").font(.footnote).foregroundStyle(.secondary) }
            }
            if !store.db.accountsToSort.isEmpty {
                Button("Sort by name") { store.change(undo: String(localized: "Accounts sorted")) { $0.sortAccounts() } }
            }
        } header: { Text("Bank and wallet logos") } footer: {
            Text("iRich knows a bank or wallet by the account's name, and gets its logo from its website or its app in the App Store. Only the name of the bank is looked up, never your balances.")
        }
        .task(id: logos.isOn) { await logos.want(brands) }
    }
}

/// Makes or changes a type, and chooses the accounts in it.
struct AccountKindEditor: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    /// The name it had when the page opened. Empty for a new type.
    private let old: String
    @State private var kind: AccountKind
    @State private var members: Set<UUID> = []
    @State private var deleting = false

    init(kind: AccountKind) {
        old = kind.name
        _kind = State(initialValue: kind)
    }

    private var isNew: Bool { old.isEmpty }
    private var name: String { kind.name.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        let accounts = store.db.accounts.filter { !$0.archived }.sorted { $0.order < $1.order }
        let isTaken = name != old && (store.db.kinds.contains { $0.name == name } || AccountType.allCases.contains { $0.title == name })
        NavigationStack {
            Form { Group {
                Section {
                    TextField("Name of the type", text: $kind.name)
                    Picker("Works like", selection: $kind.worksLike) {
                        Text("Leave as it is").tag(AccountType?.none)
                        ForEach(AccountType.allCases.filter { $0 != .loan && $0 != .allowance }, id: \.self) { Text($0.title).tag(Optional($0)) }
                    }
                } footer: { Text(isTaken ? "There is already a type with this name." : "An account you move here starts to work like this type. For example, a credit card gets a limit and a payment day.") }
                Section("Accounts") {
                    ForEach(accounts) { account in
                        Toggle(isOn: Binding(get: { members.contains(account.id) }, set: { if $0 { members.insert(account.id) } else { members.remove(account.id) } })) {
                            HStack(spacing: 12) { IconBadge(icon: account.icon, color: account.color, size: 28); Text(verbatim: account.name).lineLimit(1) }
                        }
                    }
                }
                Section("Icon and colour") { ColorRow(selection: $kind.color); IconGrid(selection: $kind.icon, color: kind.color) }
                if !isNew { Button("Delete type", role: .destructive) { deleting = true } }
            }.listRowBackground(Color.cardRow) }
            .listLook()
            .navigationTitle(isNew ? "New type" : "Edit type")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(name.isEmpty || isTaken) }
            }
            .confirmationDialog("Delete this type? Its accounts stay, and go back under the type they work like.", isPresented: $deleting, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { store.change(undo: String(localized: "Deleted \(old)")) { $0.deleteKind(old) }; dismiss() }
            }
        }
        .onAppear { if !isNew { members = Set(store.db.accounts.filter { !$0.archived && $0.group == old }.map(\.id)) } }
    }

    private func save() {
        store.change { db in
            db.saveKind(kind, old: isNew ? nil : old)
            for i in db.accounts.indices where db.accounts[i].group == name && !db.accounts[i].archived && !members.contains(db.accounts[i].id) { db.accounts[i].group = "" }
            db.move(members.filter { db.account($0)?.group != name }, to: .kind(name))
        }
        dismiss()
    }
}

/// Puts the types in order, and the accounts inside each one.
struct AccountOrderView: View {
    @Environment(Store.self) private var store

    var body: some View {
        let accounts = store.db.accounts.filter { !$0.archived }.sorted { $0.order < $1.order }
        let order = accounts.map(\.heading).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        List { Group {
            Section("Types") {
                ForEach(order, id: \.self) { Text(verbatim: $0) }
                    .onMove { from, to in
                        var new = order
                        new.move(fromOffsets: from, toOffset: to)
                        store.change { $0.arrangeHeadings(new) }
                    }
            }
            ForEach(order, id: \.self) { name in
                let list = accounts.filter { $0.heading == name }
                if list.count > 1 {
                    Section(name) {
                        ForEach(list) { account in HStack(spacing: 12) { IconBadge(icon: account.icon, color: account.color, size: 28); Text(verbatim: account.name) } }
                            .onMove { from, to in
                                var ids = list.map(\.id)
                                ids.move(fromOffsets: from, toOffset: to)
                                store.change { $0.arrange(ids) }
                            }
                    }
                }
            }
        }.listRowBackground(Color.cardRow) }
        .environment(\.editMode, .constant(.active))
        .listLook()
        .navigationTitle("Order of accounts")
        .navigationBarTitleDisplayMode(.inline)
    }
}
