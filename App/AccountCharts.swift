import Charts
import IRichCore
import SwiftUI

// The looks of the account list that draw the accounts as charts. Every amount is converted to the main currency first.

/// All ways to show the accounts, each as a small picture of the user's own accounts.
struct AccountsStylePicker: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Binding var style: AccountsStyle
    var accounts: [Account]
    var grouping: AssetGrouping

    var body: some View {
        let db = store.db, balances = db.balances(), base = db.settings.baseCurrency
        let parts = db.split(accounts, by: grouping, limit: 5, balances: balances).parts, colors = PartColors(parts, in: db, by: grouping)
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 14)], spacing: 16) {
                    ForEach(AccountsStyle.allCases, id: \.self) { one in
                        Button {
                            Layout.shared.animate { style = one }
                            dismiss()
                        } label: {
                            VStack(spacing: 8) {
                                picture(one, parts, colors, balances, base)
                                    .frame(maxWidth: .infinity).frame(height: 116)
                                    .background(Color.cardFill, in: RoundedRectangle(cornerRadius: 20))
                                    .overlay { if style == one { RoundedRectangle(cornerRadius: 20).strokeBorder(Layout.shared.accentColor, lineWidth: 3) } }
                                    .accessibilityHidden(true)
                                Label(one.title, systemImage: one.icon).font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                            }
                        }
                        .buttonStyle(PressStyle())
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text(one.title))
                        .accessibilityAddTraits(style == one ? [.isButton, .isSelected] : .isButton)
                        .accessibilityIdentifier("style-\(one.rawValue)")
                    }
                }
                .padding(16)
            }
            .pageBackground()
            .navigationTitle("Show accounts as")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder private func picture(_ one: AccountsStyle, _ parts: [AssetPart], _ colors: PartColors, _ balances: [UUID: Decimal], _ base: String) -> some View {
        switch one {
        case .compact:
            VStack(spacing: 6) {
                ForEach([0, 2, 4], id: \.self) { row in
                    HStack(spacing: 6) {
                        ForEach(accounts.dropFirst(row).prefix(2)) { account in
                            HStack(spacing: 5) { IconBadge(icon: account.icon, color: account.color, size: 18); Capsule().fill(.secondary.opacity(0.35)).frame(height: 5) }
                                .padding(5).background(account.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 9))
                        }
                    }
                }
            }
            .padding(12)
        case .tiles:
            let few = Array(accounts.prefix(4))
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                ForEach([0, 2], id: \.self) { row in
                    GridRow {
                        ForEach(few.dropFirst(row).prefix(2)) { account in
                            HStack { IconBadge(icon: account.icon, color: account.color, size: 22); Spacer(minLength: 0) }
                                .padding(8).background(account.tint.opacity(0.18), in: RoundedRectangle(cornerRadius: 11))
                        }
                    }
                }
            }
            .padding(12)
        case .wallet:
            ZStack {
                ForEach(Array(accounts.prefix(3).enumerated().reversed()), id: \.element.id) { i, account in
                    RoundedRectangle(cornerRadius: 10).fill(account.tint.gradient)
                        .overlay(alignment: .topLeading) { IconBadge(icon: account.icon, color: account.color, size: 20).background(.white.opacity(0.9), in: RoundedRectangle(cornerRadius: 6)).padding(7) }
                        .frame(width: 96, height: 60).offset(x: CGFloat(i) * 13 - 13, y: 13 - CGFloat(i) * 13)
                }
            }
        case .list:
            VStack(spacing: 8) {
                ForEach(accounts.prefix(3)) { account in
                    HStack(spacing: 8) { IconBadge(icon: account.icon, color: account.color, size: 22); Text(verbatim: account.name).font(.caption2).lineLimit(1); Spacer(minLength: 0) }
                }
            }
            .padding(14)
        case .pie: PartsRing(parts: parts, colors: colors, hole: 0).padding(12)
        case .pies:
            HStack(spacing: 12) {
                ForEach(parts.prefix(2)) { part in
                    let inside = store.db.split(accounts.filter { part.accounts.contains($0.id) }, by: .account, limit: 4, balances: balances).parts
                    PartsRing(parts: inside, colors: PartColors(inside, in: store.db, by: .account), hole: 0)
                }
            }
            .padding(.horizontal, 14)
        case .blocks: PartsBlocks(parts: parts, colors: colors, currency: base).padding(12)
        case .bars: PartsRows(parts: Array(parts.prefix(3)), colors: colors, currency: base, isSmall: true).padding(14)
        }
    }
}

/// What a chart leaves out, and how current its rates are, so its total can be trusted.
struct SplitNote: View {
    @Environment(Store.self) private var store
    var split: AccountSplit

    var body: some View {
        let db = store.db, base = db.settings.baseCurrency
        let currencies = Set(split.unrated.compactMap { db.account($0)?.currency }).sorted()
        let isConverted = split.parts.contains { $0.accounts.contains { db.account($0)?.currency != base } }
        VStack(alignment: .leading, spacing: 6) {
            if !currencies.isEmpty {
                Label("Left out: \(names(split.unrated, db)). There is no exchange rate for \(currencies.joined(separator: ", ")). Add it under More, Currencies.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            if !split.uncounted.isEmpty { Text("Left out, as you keep them out of net worth: \(names(split.uncounted, db))") }
            if isConverted {
                if let date = db.settings.ratesUpdated { Text("Converted to \(base) with the exchange rates of \(date.formatted(date: .abbreviated, time: .shortened)).") } else { Text("Converted to \(base) with your saved exchange rates.") }
            }
        }
        .font(.caption).foregroundStyle(.secondary)
    }

    private func names(_ ids: [UUID], _ db: Database) -> String { ids.compactMap { db.account($0)?.name }.joined(separator: ", ") }
}

/// The accounts as one pie or one set of blocks, with a row for each part that opens into its accounts.
struct AccountsSplitSection: View {
    @Environment(Store.self) private var store
    var accounts: [Account]
    var grouping: AssetGrouping
    var balances: [UUID: Decimal]
    var isPie: Bool
    var open: (UUID) -> Void
    @State private var side = AssetSide.owned
    @State private var picked: String?
    @State private var angle: Double?

    var body: some View {
        let db = store.db, base = db.settings.baseCurrency
        let hasDebts = accounts.contains { $0.type != .allowance && (balances[$0.id] ?? 0) < 0 }, side = hasDebts ? self.side : .owned
        // The chart folds small parts together. The rows name every one.
        let split = db.split(accounts, by: grouping, side: side, balances: balances), all = db.split(accounts, by: grouping, side: side, limit: .max, balances: balances).parts
        let parts = split.parts, colors = PartColors(parts, in: db, by: grouping), chosen = parts.first { $0.id == picked }
        Section {
            if hasDebts {
                Picker("Show", selection: $side) { Text("What you own").tag(AssetSide.owned); Text("What you owe").tag(AssetSide.owed) }
                    .pickerStyle(.segmented).listRowSeparator(.hidden)
            }
            if parts.isEmpty { Text("Nothing to show yet.").font(.footnote).foregroundStyle(.secondary) } else {
                VStack(spacing: 14) {
                    VStack(spacing: 2) {
                        Text(verbatim: chosen.map { "\($0.name) · \($0.shareText)" } ?? String(localized: "Total")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        MoneyText(chosen?.amount ?? split.total, base).font(.system(.title2, design: .rounded).weight(.bold)).lineLimit(1).minimumScaleFactor(0.5)
                    }
                    if isPie {
                        PartsRing(parts: parts, colors: colors, picked: chosen?.id, hole: 0, showsShares: true)
                            .chartAngleSelection(value: $angle)
                            .onChange(of: angle) { old, new in
                                guard let new else { return }
                                var end = 0.0
                                let hit = parts.first { end += $0.amount.double; return new <= end }?.id
                                withAnimation(.snappy) { picked = old == nil && hit == picked ? nil : hit }
                            }
                            .sensoryFeedback(.selection, trigger: picked)
                            .frame(height: 230)
                    } else { PartsBlocks(parts: parts, colors: colors, currency: base).frame(height: 250) }
                }
                .padding(.vertical, 6)
                .accessibilityIdentifier("accounts-chart")
            }
            ForEach(all) { part in
                let isShown = parts.contains { $0.id == part.id }, isOpen = picked == part.id
                Button { withAnimation(.snappy) { picked = isOpen ? nil : part.id } } label: {
                    HStack(spacing: 10) {
                        RoundedRectangle(cornerRadius: 4).fill(isShown ? colors.color(part) : .gray).frame(width: 14, height: 14)
                        Text(verbatim: part.name).lineLimit(1)
                        Text(part.shareText).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                        Spacer(minLength: 4)
                        MoneyText(part.amount, base).lineLimit(1).minimumScaleFactor(0.7)
                        Image(systemName: "chevron.down").font(.caption2.bold()).foregroundStyle(.secondary).rotationEffect(.degrees(isOpen ? 0 : -90))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("part-\(part.name)")
                if isOpen {
                    ForEach(part.accounts.compactMap { db.account($0) }) { account in
                        Button { open(account.id) } label: { AccountRow(account: account, balance: balances[account.id] ?? 0).contentShape(Rectangle()) }
                            .buttonStyle(.plain).padding(.leading, 24)
                            .accessibilityIdentifier("account-\(account.name)")
                    }
                }
            }
            SplitNote(split: split)
        }
    }
}

/// One group as a small card with a pie of its accounts.
struct GroupPie: View {
    @Environment(Store.self) private var store
    var group: AccountGroup
    var balances: [UUID: Decimal]

    var body: some View {
        let db = store.db, base = db.settings.baseCurrency
        // A group of debts is drawn by what is owed.
        let owned = db.split(group.accounts, by: .account, limit: 5, balances: balances), owed = db.split(group.accounts, by: .account, side: .owed, limit: 5, balances: balances)
        let isDebt = owed.total > owned.total, split = isDebt ? owed : owned, colors = PartColors(split.parts, in: db, by: .account)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                IconImage(icon: group.icon).font(.caption.weight(.semibold)).frame(width: 18, height: 18).foregroundStyle(Layout.shared.accentColor)
                Text(verbatim: group.name).font(.subheadline.weight(.semibold)).lineLimit(1)
            }
            if split.parts.isEmpty {
                Text("Nothing to show yet.").font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 96)
            } else {
                PartsRing(parts: split.parts, colors: colors, hole: 0).frame(height: 96).frame(maxWidth: .infinity)
            }
            VStack(alignment: .leading, spacing: 1) {
                MoneyText(split.total, base).font(.headline).lineLimit(1).minimumScaleFactor(0.6)
                Text(isDebt ? "What you owe" : "What you own").font(.caption2).foregroundStyle(.secondary)
            }
            VStack(spacing: 4) {
                ForEach(split.parts.prefix(3)) { part in
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 2).fill(colors.color(part)).frame(width: 8, height: 8)
                        Text(verbatim: part.name).lineLimit(1)
                        Spacer(minLength: 2)
                        Text(part.shareText).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
            }
            .font(.caption2)
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.cardFill, in: RoundedRectangle(cornerRadius: 22))
        .accessibilityElement(children: .combine)
    }
}

/// The accounts of one group, as a pie and a list.
struct AccountGroupPage: View {
    @Environment(Store.self) private var store
    var name: String
    var ids: [UUID]
    @State private var opened: UUID?

    var body: some View {
        let db = store.db
        List { Group { AccountsSplitSection(accounts: ids.compactMap { db.account($0) }, grouping: .account, balances: db.balances(), isPie: true) { opened = $0 } }.listRowBackground(Color.cardRow) }
        .listLook()
            .listLook()
            .navigationTitle(name)
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(item: $opened) { AccountDetail(id: $0) }
    }
}

/// One account with a bar that compares it with the largest on the page.
struct AccountBar: View {
    @Environment(Store.self) private var store
    var account: Account
    var balance: Decimal
    /// In the main currency, never less than nothing.
    var most: Decimal

    var body: some View {
        let db = store.db, hasRate = db.rate(account.currency) != nil, worth = abs(db.toBase(balance, account.currency))
        HStack(spacing: 12) {
            IconBadge(icon: account.icon, color: account.color, size: 32)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(verbatim: account.name).lineLimit(1)
                    Spacer(minLength: 4)
                    AccountAmount(account: account, balance: balance, alignment: .trailing)
                }
                if !hasRate { Text("No exchange rate for \(account.currency)").font(.caption2).foregroundStyle(.orange) } else if worth > 0, most > 0, account.type != .allowance {
                    GeometryReader { space in Capsule().fill(balance < 0 ? Color.expense : Color.income).frame(width: max(4, space.size.width * (worth / most).double)) }
                        .frame(height: 7).accessibilityHidden(true)
                }
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
