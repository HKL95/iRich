import IRichCore
import SwiftUI

/// How the Accounts page shows the accounts. Kept per device.
enum AccountsStyle: String, CaseIterable {
    case compact, tiles, wallet, list, pie, pies, blocks, bars
    var title: LocalizedStringKey {
        switch self {
        case .compact: "Compact"
        case .tiles: "Tiles"
        case .wallet: "Bank cards"
        case .list: "List"
        case .pie: "Pie chart"
        case .pies: "Pie for each group"
        case .blocks: "Blocks"
        case .bars: "Bars"
        }
    }
    var icon: String {
        switch self {
        case .compact: "rectangle.grid.1x2"
        case .tiles: "square.grid.2x2"
        case .wallet: "rectangle.stack"
        case .list: "list.bullet"
        case .pie: "chart.pie"
        case .pies: "circle.grid.2x2"
        case .blocks: "rectangle.3.group"
        case .bars: "chart.bar.doc.horizontal"
        }
    }
    /// The chart is one picture of all accounts, so there are no groups below it.
    var isOnePicture: Bool { self == .pie || self == .pies || self == .blocks }
}

extension AssetGrouping {
    /// As a way to divide the account list, where every account on its own means no groups.
    var listTitle: LocalizedStringKey { self == .account ? "No groups" : self == .heading ? "My types" : title }
}

extension AssetSort {
    var title: LocalizedStringKey {
        switch self {
        case .own: "My order"
        case .amount: "Largest first"
        case .name: "A to Z"
        case .recent: "Recently used"
        }
    }
}

/// The accounts under one heading.
struct AccountGroup: Identifiable {
    var id: String
    var name: String
    var icon: String
    var accounts: [Account]
    var total: Decimal

    static func all(_ accounts: [Account], by grouping: AssetGrouping, sort: AssetSort, _ balances: [UUID: Decimal], in db: Database) -> [AccountGroup] {
        // Without an exchange rate, an amount would be counted one for one, so it is left out.
        func total(_ list: [Account]) -> Decimal { list.reduce(0) { $0 + ($1.type == .allowance || db.rate($1.currency) == nil ? 0 : db.toBase(balances[$1.id] ?? 0, $1.currency)) } }
        let sorted = db.arranged(accounts, by: sort)
        if grouping == .account {
            return sorted.isEmpty ? [] : [AccountGroup(id: "all", name: String(localized: "All accounts"), icon: "tray.full", accounts: sorted, total: total(sorted))]
        }
        var groups: [AccountGroup] = [], places: [String: Int] = [:]
        for account in sorted {
            let key = account.part(by: grouping)
            if let i = places[key.id] { groups[i].accounts.append(account); continue }
            places[key.id] = groups.count
            let icon = grouping == .heading ? db.icon(of: key.name) : grouping == .currency ? "dollarsign.circle" : Brand.find(key.id)?.icon ?? "building.columns"
            groups.append(AccountGroup(id: key.id, name: key.name, icon: icon, accounts: [account], total: 0))
        }
        for i in groups.indices { groups[i].total = total(groups[i].accounts) }
        switch sort {
        case .amount: groups.sort { $0.total > $1.total }
        case .name: groups.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .own, .recent: break
        }
        // Accounts without a bank say the least, so they go last.
        if let i = groups.firstIndex(where: { $0.id == "nobank" && grouping == .bank }) { groups.append(groups.remove(at: i)) }
        return groups
    }
}

/// Chooses the look, the groups and the order of the list below it, and opens the page that arranges it.
struct AccountsBar: View {
    var style: AccountsStyle
    @Binding var grouping: AssetGrouping
    @Binding var sort: AssetSort
    var chooseStyle: () -> Void
    var arrange: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Menu {
                Picker("Group by", selection: $grouping) { ForEach(AssetGrouping.allCases, id: \.self) { Text($0.listTitle).tag($0) } }.pickerStyle(.inline)
                Picker("Sort by", selection: $sort) { ForEach(AssetSort.allCases, id: \.self) { Text($0.title).tag($0) } }.pickerStyle(.inline)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "line.3.horizontal.decrease").font(.subheadline)
                    // The order is shown in the menu. Both words together don't fit beside the other two buttons.
                    Text(grouping.listTitle).fontWeight(.semibold)
                }
                .font(.subheadline).lineLimit(1).minimumScaleFactor(0.8)
                .padding(.horizontal, 14).frame(height: 38)
                .background(Color.cardFill, in: Capsule())
            }
            .accessibilityIdentifier("group-and-sort")
            Spacer(minLength: 0)
            Button(action: arrange) {
                Image(systemName: "arrow.up.arrow.down").font(.subheadline.weight(.semibold))
                    .frame(width: 38, height: 38)
                    .background(Color.cardFill, in: Circle())
            }
            .accessibilityLabel("Arrange")
            .accessibilityIdentifier("arrange-accounts")
            Button(action: chooseStyle) {
                HStack(spacing: 6) {
                    Image(systemName: style.icon)
                    Text(style.title).lineLimit(1).minimumScaleFactor(0.8)
                    Image(systemName: "chevron.up.chevron.down").font(.caption2)
                }
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14).frame(height: 38)
                .background(Color.cardFill, in: Capsule())
            }
            .accessibilityIdentifier("show-as")
            .accessibilityHint("Show accounts as")
        }
        .buttonStyle(.borderless)
    }
}

/// A group's name and total. Tapping it folds the group, which leaves only the icons of its accounts.
struct GroupHeader: View {
    var group: AccountGroup
    var currency: String
    var isClosed: Bool
    var fold: () -> Void

    var body: some View {
        Button(action: fold) {
            HStack(spacing: 10) {
                IconImage(icon: group.icon).font(.subheadline.weight(.semibold)).frame(width: 24, height: 24).clipShape(RoundedRectangle(cornerRadius: 7))
                    .foregroundStyle(Layout.shared.accentColor).accessibilityHidden(true)
                Text(verbatim: group.name).font(.headline).lineLimit(1)
                if isClosed {
                    HStack(spacing: -8) {
                        ForEach(group.accounts.prefix(4)) { account in
                            IconBadge(icon: account.icon, color: account.color, size: 24)
                                .background(Color.cardFill, in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
                Text(verbatim: "\(group.accounts.count)").font(.caption).foregroundStyle(.secondary)
                Image(systemName: "chevron.down").font(.caption2.bold()).foregroundStyle(.secondary).rotationEffect(.degrees(isClosed ? -90 : 0))
                Spacer(minLength: 4)
                MoneyText(group.total, currency).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(isClosed ? "Opens the group" : "Folds the group")
    }
}

extension Account {
    /// The bank's own colour, or else the one the account was given.
    var tint: Color { icon.iconBrand?.tint ?? .named(color) }
}

/// A line without axes or labels, drawn by hand because a page can hold dozens of them.
struct MiniLine: View {
    var values: [Double]
    var color: Color

    var body: some View {
        GeometryReader { space in
            let low = values.min() ?? 0, high = values.max() ?? 0, range = high - low, step = space.size.width / CGFloat(max(values.count - 1, 1))
            let points = values.enumerated().map { i, value in
                CGPoint(x: CGFloat(i) * step, y: range > 0 ? space.size.height * (1 - CGFloat((value - low) / range)) : space.size.height / 2)
            }
            if let first = points.first, let last = points.last {
                Path { path in
                    path.move(to: CGPoint(x: first.x, y: space.size.height))
                    points.forEach { path.addLine(to: $0) }
                    path.addLine(to: CGPoint(x: last.x, y: space.size.height))
                }
                .fill(LinearGradient(colors: [color.opacity(0.28), color.opacity(0)], startPoint: .top, endPoint: .bottom))
                Path { path in path.addLines(points) }.stroke(color, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
        }
        .accessibilityHidden(true)
    }
}

/// One account as a tile: its logo, its balance, and how that moved over half a year.
struct AccountTile: View {
    var account: Account
    var balance: Decimal
    var trend: [Double]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                IconBadge(icon: account.icon, color: account.color, size: 36)
                Spacer(minLength: 12)
                if Set(trend).count > 1 { MiniLine(values: trend, color: (trend.last ?? 0) >= (trend.first ?? 0) ? .income : .expense).frame(maxWidth: 74).frame(height: 30) }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: account.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                AccountAmount(account: account, balance: balance, alignment: .leading).font(.headline).lineLimit(1).minimumScaleFactor(0.6)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 104, maxHeight: .infinity, alignment: .topLeading)
        .padding(14)
        .background {
            Color.cardFill
            LinearGradient(colors: [account.tint.opacity(0.20), account.tint.opacity(0.03)], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        .clipShape(RoundedRectangle(cornerRadius: 22))
        .accessibilityElement(children: .combine)
    }
}

/// One account as a bank card in the bank's colour.
struct WalletCard: View {
    @Environment(Store.self) private var store
    var account: Account
    var balance: Decimal
    var trend: [Double]

    var body: some View {
        // Dark enough for white text on every colour, yellow included.
        let color = account.tint.mix(with: .black, by: account.icon.iconBrand?.isLight == true || ["yellow", "mint", "cyan", "green", "orange", "teal"].contains(account.color) ? 0.45 : 0.18)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                IconBadge(icon: account.icon, color: account.color, size: 34).background(Color.white.opacity(0.9), in: RoundedRectangle(cornerRadius: 11))
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: account.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(verbatim: account.heading).font(.caption2).opacity(0.85).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            Spacer(minLength: 8)
            if let limit = account.creditLimit, limit > 0, account.type == .creditCard {
                let used = min(max((-balance / limit).double, 0), 1)
                Capsule().fill(.white.opacity(0.3)).frame(height: 5).overlay(alignment: .leading) { GeometryReader { Capsule().fill(.white).frame(width: $0.size.width * used) } }
                    .accessibilityHidden(true)
                Text("\(used.formatted(.percent.precision(.fractionLength(0)))) of your limit used").font(.caption2).opacity(0.85).padding(.top, 4)
            } else if Set(trend).count > 1, !account.tracksPrices { MiniLine(values: trend, color: .white).frame(height: 34) }
            Spacer(minLength: 8)
            AccountAmount(account: account, balance: balance, alignment: .leading, isOnColor: true).font(.system(.title3, design: .rounded).weight(.bold)).lineLimit(1).minimumScaleFactor(0.6)
        }
        .foregroundStyle(.white)
        .padding(16)
        .frame(width: 256, height: 162)
        .background(LinearGradient(colors: [color, color.mix(with: .black, by: 0.35)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 20))
        .accessibilityElement(children: .combine)
    }
}

/// A whole group on one card: its total, how that is split between its accounts, and each account in a slim box.
struct CompactGroup<Menu: View>: View {
    @Environment(Store.self) private var store
    var group: AccountGroup
    var balances: [UUID: Decimal]
    var isClosed: Bool
    var fold: () -> Void
    var open: (UUID) -> Void
    @ViewBuilder var menu: (Account) -> Menu

    var body: some View {
        let db = store.db, base = db.settings.baseCurrency
        VStack(alignment: .leading, spacing: 10) {
            GroupHeader(group: group, currency: base, isClosed: isClosed, fold: fold)
            shares(db)
            if !isClosed {
                // One account alone takes the whole width.
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: min(group.accounts.count, 2)), spacing: 8) {
                    ForEach(group.accounts) { account in
                        Button { open(account.id) } label: { box(account) }
                            .buttonStyle(PressStyle())
                            .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 14))
                            .contextMenu { menu(account) }
                            .accessibilityIdentifier("account-\(account.name)")
                    }
                }
            }
        }
        .padding(12)
        .background(Color.cardRow ?? Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22))
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }

    /// One bar, divided by what each account holds or owes.
    @ViewBuilder private func shares(_ db: Database) -> some View {
        let sizes = group.accounts.compactMap { account -> (account: Account, size: Double)? in
            guard account.type != .allowance, db.rate(account.currency) != nil else { return nil }
            let size = abs(db.toBase(balances[account.id] ?? 0, account.currency)).double
            return size > 0 ? (account, size) : nil
        }
        let whole = sizes.reduce(0) { $0 + $1.size }
        if sizes.count > 1 {
            GeometryReader { space in
                let room = max(space.size.width - CGFloat(sizes.count - 1) * 2, 0)
                HStack(spacing: 2) {
                    ForEach(sizes, id: \.account.id) { item in Rectangle().fill(item.account.tint).frame(width: room * (item.size / whole)) }
                }
            }
            .frame(height: 5)
            .clipShape(Capsule())
            .accessibilityHidden(true)
        }
    }

    private func box(_ account: Account) -> some View {
        let balance = balances[account.id] ?? 0
        return HStack(spacing: 8) {
            IconBadge(icon: account.icon, color: account.color, size: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: account.name).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                AccountAmount(account: account, balance: balance, alignment: .leading).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.55)
                if account.type == .creditCard, let limit = account.creditLimit, limit > 0 {
                    ProgressView(value: min(max((-balance / limit).double, 0), 1)).tint(account.tint)
                        .accessibilityHidden(true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(8)
        .frame(maxWidth: .infinity, minHeight: 48, maxHeight: .infinity, alignment: .leading)
        .background(account.tint.opacity(0.11), in: RoundedRectangle(cornerRadius: 14))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
