import IRichCore
import SwiftUI

/// A bank's short name on its colour.
struct BrandTile: View {
    var brand: Brand
    var size: CGFloat
    var isRound = false

    var body: some View {
        let length = brand.short.count
        Text(verbatim: brand.short)
            .font(.system(size: size * (length == 1 ? 0.56 : length == 2 ? 0.46 : length == 3 ? 0.36 : 0.3), weight: .heavy, design: .rounded))
            .lineLimit(1).minimumScaleFactor(0.4)
            .padding(.horizontal, size * 0.08)
            .foregroundStyle(brand.isLight ? Color.black : Color.white)
            .frame(width: size, height: size)
            .background(Color(red: Double(brand.color >> 16 & 255) / 255, green: Double(brand.color >> 8 & 255) / 255, blue: Double(brand.color & 255) / 255),
                        in: RoundedRectangle(cornerRadius: size * (isRound ? 0.5 : 0.3)))
    }
}

/// Reads a bank's logo from its own website, or else its icon in the App Store, only when the user asks. Only the bank's name is sent.
enum BankLogos {
    static func fetch(_ brand: Brand) async -> Data? {
        guard !brand.site.isEmpty, let page = URL(string: "https://\(brand.site)/") else { return nil }
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 12
        let session = URLSession(configuration: settings)
        defer { session.finishTasksAndInvalidate() }
        var html = "", from = page, small: Data?
        if let (data, response) = try? await session.data(from: page), data.count < 8_000_000 {
            html = String(decoding: data, as: UTF8.self)
            from = response.url ?? page
        }
        for link in SiteIcon.links(in: html, page: from).prefix(5) {
            guard let (data, response) = try? await session.data(from: link), (response as? HTTPURLResponse)?.statusCode == 200, data.count < 4_000_000,
                  let image = UIImage(data: data), image.size.width * image.scale >= 48 else { continue }
            // Anything smaller looks blurred, so it is only used when the App Store has nothing.
            if image.size.width * image.scale >= 120 { return data }
            small = small ?? data
        }
        if let search = SiteIcon.appSearch(brand), let (answer, _) = try? await session.data(from: search), let link = SiteIcon.appIcon(in: answer, for: brand),
           let (data, response) = try? await session.data(from: link), (response as? HTTPURLResponse)?.statusCode == 200, UIImage(data: data) != nil { return data }
        return small
    }

    /// Swaps the tiles of every account of these banks for their logos. Returns the names of those that had none.
    @MainActor
    static func apply(_ brands: [Brand], in store: Store) async -> [String] {
        var icons: [String: String] = [:], failed: [String] = []
        await withTaskGroup(of: (Brand, Data?).self) { group in
            for brand in brands { group.addTask { (brand, await fetch(brand)) } }
            for await (brand, data) in group { if let data, let icon = IconPhotos.add(data) { icons[brand.icon] = icon } else { failed.append(brand.name) } }
        }
        let found = icons
        if !found.isEmpty { store.change { db in for i in db.accounts.indices { if let icon = found[db.accounts[i].icon] { db.accounts[i].icon = icon } } } }
        return failed.sorted()
    }
}

/// Every account with its group and icon, to set right in one place.
struct SortAccountsView: View {
    @Environment(Store.self) private var store
    @State private var loading = false
    @State private var missing: [String] = []

    var body: some View {
        let accounts = store.db.accounts.filter { !$0.archived }.sorted { $0.order < $1.order }
        let brands = accounts.compactMap(\.icon.iconBrand).reduce(into: [Brand]()) { if !$0.contains($1), !$1.site.isEmpty { $0.append($1) } }
        List {
            Section {
                Button("Sort by name", systemImage: "wand.and.stars") { store.change(undo: String(localized: "Accounts sorted")) { $0.sortAccounts() } }
                    .disabled(store.db.accountsToSort.isEmpty)
                Button { load(brands) } label: {
                    HStack { Label("Use the banks' own logos", systemImage: "photo.badge.arrow.down"); if loading { Spacer(); ProgressView() } }
                }
                .disabled(brands.isEmpty || loading)
                if !missing.isEmpty { Text("No logo found for \(missing.joined(separator: ", ")). They keep their coloured tile.").font(.footnote).foregroundStyle(.secondary) }
            } footer: { Text("Sorting only touches grey accounts from an import that you haven't changed. Logos come from each bank's website or its app in the App Store, so iRich connects there when you tap.") }
            Section {
                ForEach(accounts) { account in
                    HStack(spacing: 12) {
                        IconBadge(icon: account.icon, color: account.color, size: 32)
                        // Changing the type of these would drop their terms or limits, so that is left to the account's own page.
                        if account.loan != nil || account.type == .allowance || account.creditLimit != nil || account.statementDay != nil {
                            LabeledContent(account.name, value: account.type.title)
                        } else {
                            Picker(account.name, selection: Binding(get: { account.type }, set: { set(account.id, $0) })) {
                                ForEach(AccountType.allCases.filter { $0 != .loan && $0 != .allowance || $0 == account.type }, id: \.self) { Text($0.title).tag($0) }
                            }
                        }
                    }
                }
            } header: { Text("Types") } footer: { Text("An account sits under its type, unless you gave it a group of its own.") }
        }
        .listLook()
        .navigationTitle("Groups and icons")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func load(_ brands: [Brand]) {
        loading = true
        missing = []
        Task { missing = await BankLogos.apply(brands, in: store); loading = false }
    }

    private func set(_ id: UUID, _ type: AccountType) {
        store.change { db in
            guard let i = db.accounts.firstIndex(where: { $0.id == id }) else { return }
            if db.accounts[i].icon == db.accounts[i].type.icon { db.accounts[i].icon = type.icon }
            // A heading that came from the old type goes with it.
            if db.accounts[i].group == AccountGuess(db.accounts[i].name).group { db.accounts[i].group = "" }
            db.accounts[i].type = type
        }
    }
}
