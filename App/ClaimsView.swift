import IRichCore
import SwiftUI

// Money still to come back: the Claims page, and what it shows about one claim.

extension Database {
    /// What is still owed on a claimed expense.
    func owed(_ t: Transaction) -> Decimal { t.net - refunded(t.id) }
    /// The same, in the main currency, for adding claims up.
    func owedInBase(_ t: Transaction) -> Decimal { toBase(owed(t), t.currency) }
    /// The note names a claim best, as several often share a category.
    func claimName(_ t: Transaction) -> String {
        if !t.note.isEmpty { return t.note }
        if !t.payee.isEmpty { return t.payee }
        return category(t.categoryID)?.name ?? String(localized: "Uncategorised")
    }
}

/// How long ago the money was paid.
enum ClaimAge {
    static func days(_ date: Date) -> Int {
        let c = Calendar.current
        return max(c.dateComponents([.day], from: c.startOfDay(for: date), to: c.startOfDay(for: Date())).day ?? 0, 0)
    }

    static func text(_ date: Date) -> String {
        let days = days(date)
        if days == 0 { return String(localized: "Today") }
        return days == 1 ? String(localized: "1 day") : String(localized: "\(days) days")
    }
}

struct ClaimRow: View {
    @Environment(Store.self) private var store
    var t: Transaction
    /// A paid back claim shows what was paid, and isn't waiting any more.
    var isPaid = false

    var body: some View {
        let db = store.db, category = db.category(t.categoryID), name = db.claimName(t)
        let details = [t.date.formatted(.dateTime.day().month()), t.payee, category?.name ?? ""].filter { !$0.isEmpty && $0 != name }
        HStack(spacing: 12) {
            IconBadge(icon: category?.icon ?? "questionmark", color: category?.color ?? "gray", size: Layout.shared.density.badge)
            VStack(alignment: .leading, spacing: 3) {
                Text(name).lineLimit(1)
                Text(details.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 3) {
                MoneyText(isPaid ? t.net : db.owed(t), t.currency).fontWeight(.semibold)
                if !isPaid { Text(ClaimAge.text(t.date)).font(.caption).foregroundStyle(.secondary) }
            }
            .lineLimit(1)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Everything about the claim being paid back, above where the money is entered.
struct ClaimFacts: View {
    @Environment(Store.self) private var store
    var expense: Transaction

    var body: some View {
        let db = store.db, category = db.category(expense.categoryID), refunded = db.refunded(expense.id)
        Section {
            VStack(spacing: 6) {
                IconBadge(icon: category?.icon ?? "questionmark", color: category?.color ?? "gray", size: 44)
                Text(db.claimName(expense)).font(.headline).multilineTextAlignment(.center)
                MoneyText(db.owed(expense), expense.currency).font(.system(.largeTitle, design: .rounded).weight(.bold))
                Text("Still to claim").font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            if expense.discount > 0 || refunded > 0 {
                LabeledContent("Amount") { MoneyText(expense.amount, expense.currency) }
                if expense.discount > 0 { LabeledContent("Discount") { MoneyText(expense.discount, expense.currency) } }
                if refunded > 0 { LabeledContent("Refunded") { MoneyText(refunded, expense.currency) } }
            }
            LabeledContent("Date", value: expense.date.formatted(date: .abbreviated, time: .shortened))
            LabeledContent("Waiting", value: ClaimAge.text(expense.date))
            LabeledContent("Category", value: db.categoryPath(expense.categoryID))
            if let account = db.account(expense.accountID) { LabeledContent("Paid from", value: account.name) }
            if !expense.payee.isEmpty { LabeledContent("Payee", value: expense.payee) }
            if db.ledgers.count > 1 { LabeledContent("Ledger", value: db.ledger(expense.ledgerID)?.name ?? "") }
            if !expense.tags.isEmpty { LabeledContent("Tags", value: expense.tags.map { "#\($0)" }.joined(separator: " ")) }
            if !expense.place.isEmpty { LabeledContent("Place", value: expense.place) }
            if !expense.photos.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack { ForEach(expense.photos, id: \.self) { name in
                        if let image = Store.photo(name) { Image(uiImage: image).resizable().scaledToFit().frame(height: 120).clipShape(RoundedRectangle(cornerRadius: 10)) }
                    } }
                }
            }
        }
    }
}

/// The picking of one month's claims while choosing: whether all of them are picked, and what a tap does.
struct MonthSelect {
    var isOn: Bool
    var toggle: () -> Void
}

/// What is still to be claimed, by month. Claims already paid back are kept out of the way.
struct ClaimsView: View {
    @Environment(Store.self) private var store
    @State private var showsPaid = false
    @State private var claiming: Transaction?
    @State private var editing: EntryRequest?
    @State private var opened: Transaction?
    @State private var text = ""
    @State private var chosen = Set<UUID>()
    @State private var choosing = false
    @State private var many = false
    /// Months whose claims are tucked away.
    @State private var folded = Set<Date>()

    var body: some View {
        let db = store.db, base = db.settings.baseCurrency
        let pending = db.pendingClaims.filter(matches)
        let paid = db.transactions.filter { $0.claim == .settled && matches($0) }.sorted { $0.date > $1.date }
        let picked = pending.filter { chosen.contains($0.id) }
        List { Group {
            Section { total(pending, base) }.listRowBackground(HeroFill())
            Section {
                Picker("Claims", selection: $showsPaid) {
                    Text("To claim").tag(false)
                    Text("Paid back").tag(true)
                }
                .pickerStyle(.segmented)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
            if showsPaid {
                if paid.isEmpty { EmptyNote(title: "Nothing paid back yet", icon: "checkmark.circle", text: "Claims you have been paid for are kept here.") }
                ForEach(months(paid), id: \.start) { month in
                    section(month, total: month.items.reduce(0) { $0 + db.toBase($1.net, $1.currency) }, base) { t in
                        Button { opened = t } label: { ClaimRow(t: t, isPaid: true) }
                            .buttonStyle(.plain)
                            .contextMenu { menu(t) }
                    }
                }
            } else {
                if pending.isEmpty { EmptyNote(title: "Nothing to claim", icon: "person.badge.clock", text: "When you add an expense that someone will pay back, open its details and turn on To claim.") }
                ForEach(months(pending), id: \.start) { month in
                    let ids = Set(month.items.map(\.id))
                    // While choosing, the month's header picks or drops all of its claims. Other months are left as they are.
                    section(month, total: month.items.reduce(0) { $0 + db.owedInBase($1) }, base, select: choosing ? MonthSelect(isOn: !ids.isEmpty && ids.isSubset(of: chosen)) {
                        Layout.shared.animate { if ids.isSubset(of: chosen) { chosen.subtract(ids) } else { chosen.formUnion(ids) } }
                    } : nil) { t in
                        Button { if choosing { if chosen.remove(t.id) == nil { chosen.insert(t.id) } } else { claiming = t } } label: {
                            HStack {
                                if choosing { Image(systemName: chosen.contains(t.id) ? "checkmark.circle.fill" : "circle").foregroundStyle(chosen.contains(t.id) ? Layout.shared.accentColor : .secondary) }
                                ClaimRow(t: t)
                            }
                        }
                        .buttonStyle(.plain)
                        .contextMenu { if !choosing { menu(t) } }
                    }
                }
                if !pending.isEmpty {
                    Section {} footer: { Text("Tap a claim when the money arrives. Hold it to duplicate it.") }
                }
            }
        }.listRowBackground(Color.cardRow) }
        .listLook()
        .searchable(text: $text, prompt: "Note, payee, tag or category")
        .navigationTitle("Claims")
        .toolbar {
            if !showsPaid {
                ToolbarItem(placement: .primaryAction) { Button(choosing ? "Done" : "Select") { choosing.toggle(); chosen = [] }.disabled(pending.isEmpty) }
            }
        }
        .onChange(of: showsPaid) { choosing = false; chosen = [] }
        .safeAreaInset(edge: .bottom) {
            if choosing {
                ActionBar {
                    Button("Mark \(picked.count) as paid back") { many = true }
                        .frame(maxWidth: .infinity)
                        .disabled(picked.isEmpty || Set(picked.map(\.currency)).count > 1)
                }
            }
        }
        .sheet(item: $claiming) { ClaimSheet(expense: $0) }
        .sheet(item: $editing) { EntryView(request: $0) }
        .sheet(item: $opened) { TransactionDetail(id: $0.id) }
        .sheet(isPresented: $many) { ClaimManySheet(claims: picked) { choosing = false; chosen = [] } }
    }

    private func total(_ pending: [Transaction], _ base: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Total to claim").font(.caption).opacity(0.8)
            MoneyText(pending.reduce(0) { $0 + store.db.owedInBase($1) }, base).font(.system(.largeTitle, design: .rounded).weight(.bold)).lineLimit(1).minimumScaleFactor(0.5)
            if let oldest = pending.last {
                HStack {
                    Text("\(pending.count) to claim")
                    Spacer()
                    Text("Oldest: \(ClaimAge.text(oldest.date))")
                }
                .font(.caption).opacity(0.85)
            }
        }
        .foregroundStyle(.white)
        .accessibilityElement(children: .combine)
    }

    private func section<Row: View>(_ month: (start: Date, items: [Transaction]), total: Decimal, _ base: String, select: MonthSelect? = nil, @ViewBuilder row: @escaping (Transaction) -> Row) -> some View {
        let isFolded = folded.contains(month.start)
        let name = month.start.formatted(.dateTime.month(.wide).year())
        return Section {
            if !isFolded { ForEach(month.items) { row($0) } }
        } header: {
            Button {
                if let select { select.toggle() } else { Layout.shared.animate { if folded.remove(month.start) == nil { folded.insert(month.start) } } }
            } label: {
                HStack {
                    if let select {
                        Image(systemName: select.isOn ? "checkmark.circle.fill" : "circle").foregroundStyle(select.isOn ? Layout.shared.accentColor : .secondary)
                        Text(name).fontWeight(.semibold).foregroundStyle(Color.primary)
                        Text("Select all").foregroundStyle(.secondary)
                    } else {
                        Text(name).fontWeight(.semibold).foregroundStyle(Color.primary)
                        Text(verbatim: "\(month.items.count)")
                    }
                    Spacer()
                    MoneyText(total, base)
                    if select == nil { Image(systemName: "chevron.down").font(.caption2.bold()).rotationEffect(.degrees(isFolded ? -90 : 0)).foregroundStyle(.tertiary) }
                }
                .font(.footnote).textCase(nil).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(select.map { _ in Text("Select all in \(name)") } ?? Text(name))
            .accessibilityAddTraits(select?.isOn == true ? .isSelected : [])
            .accessibilityIdentifier("month-\(month.start.formatted(.iso8601.year().month()))")
        }
    }

    @ViewBuilder private func menu(_ t: Transaction) -> some View {
        if t.claim == .pending { Button("Mark as paid back", systemImage: "checkmark.circle") { claiming = t } }
        Button("Duplicate", systemImage: "plus.square.on.square") { editing = EntryRequest(transaction: t.repeated(on: Date()), isNew: true) }
        Button("Details", systemImage: "info.circle") { opened = t }
        Button("Delete", systemImage: "trash", role: .destructive) { store.change(undo: String(localized: "Record deleted")) { $0.delete([t.id]) } }
    }

    private func matches(_ t: Transaction) -> Bool {
        text.isEmpty || ([t.note, t.payee, store.db.categoryPath(t.categoryID)] + t.tags).contains { $0.localizedCaseInsensitiveContains(text) }
    }

    private func months(_ list: [Transaction]) -> [(start: Date, items: [Transaction])] {
        let c = Calendar.current
        return Dictionary(grouping: list) { c.dateInterval(of: .month, for: $0.date)!.start }.sorted { $0.key > $1.key }.map { ($0.key, $0.value) }
    }
}
