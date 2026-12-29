import IRichCore
import SwiftUI

extension Locale {
    var decimalMark: String { decimalSeparator ?? "." }
}

/// An amount that turns into dots when the user hides figures.
struct MoneyText: View {
    @AppStorage("hideAmounts") private var hidden = false
    var amount: Decimal
    var currency: String
    var sign = false

    init(_ amount: Decimal, _ currency: String, sign: Bool = false) {
        self.amount = amount; self.currency = currency; self.sign = sign
    }

    var body: some View {
        Text(hidden ? "••••" : (sign && amount > 0 ? "+" : "") + amount.money(currency))
            .monospacedDigit()
            .contentTransition(.numericText(value: amount.double))
            .accessibilityLabel(hidden ? "Hidden amount" : amount.money(currency))
    }
}

struct IconBadge: View {
    var icon: String
    var color: String
    var size: CGFloat = 36

    var body: some View {
        let style = Layout.shared.icons, tint = Color.named(color)
        Image(systemName: icon)
            .font(.system(size: size * (style == .plain ? 0.58 : 0.45), weight: .semibold))
            .foregroundStyle(style == .solid ? Color.white : tint)
            .frame(width: size, height: size)
            .background(style == .plain ? .clear : style == .solid ? tint : tint.opacity(0.15),
                        in: RoundedRectangle(cornerRadius: size * (style == .round ? 0.5 : 0.3)))
            .accessibilityHidden(true)
    }
}

/// Text entry for an amount. It updates as you type, so Save never misses the last digit.
struct AmountField: View {
    var title: LocalizedStringKey
    @Binding var value: Decimal
    var allowsNegative = false
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        LabeledContent(title) {
            TextField("0", text: $text)
                .keyboardType(allowsNegative ? .numbersAndPunctuation : .decimalPad)
                .multilineTextAlignment(.trailing)
                .focused($focused)
                .onAppear { text = show(value) }
                .onChange(of: text) { _, new in
                    let plain = new.replacingOccurrences(of: Locale.current.decimalMark, with: ".")
                        .replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "−", with: "-")
                    let parsed = Decimal(string: plain) ?? 0
                    let next = allowsNegative ? parsed : max(0, parsed)
                    if next != value { value = next }
                }
                .onChange(of: value) { _, new in if !focused { text = show(new) } }
        }
    }

    private func show(_ v: Decimal) -> String {
        v == 0 ? "" : "\(v)".replacingOccurrences(of: ".", with: Locale.current.decimalMark)
    }
}

/// The same field for a value that may be left empty.
struct OptionalAmountField: View {
    var title: LocalizedStringKey
    @Binding var value: Decimal?
    var body: some View {
        AmountField(title: title, value: Binding(get: { value ?? 0 }, set: { value = $0 == 0 ? nil : $0 }))
    }
}

struct AccountPicker: View {
    @Environment(Store.self) private var store
    var title: LocalizedStringKey
    @Binding var selection: UUID?
    var none: LocalizedStringKey = "None"

    var body: some View {
        Picker(title, selection: $selection) {
            Text(none).tag(UUID?.none)
            ForEach(store.db.accounts.filter { !$0.archived || $0.id == selection }.sorted { $0.order < $1.order }) { a in
                Label(a.name, systemImage: a.icon).tag(Optional(a.id))
            }
        }
    }
}

struct CategoryPicker: View {
    @Environment(Store.self) private var store
    var title: LocalizedStringKey = "Category"
    var kind: CategoryKind
    @Binding var selection: UUID?
    var none: LocalizedStringKey = "None"

    var body: some View {
        Picker(title, selection: $selection) {
            Text(none).tag(UUID?.none)
            ForEach(store.db.topCategories(kind)) { parent in
                Label(parent.name, systemImage: parent.icon).tag(Optional(parent.id))
                ForEach(store.db.children(of: parent.id)) { child in
                    Text("    \(child.name)").tag(Optional(child.id))
                }
            }
            // Keep an archived choice visible, or the picker would show nothing.
            if let current = store.db.category(selection), current.archived || store.db.category(current.parentID)?.archived == true {
                Text(current.name).tag(Optional(current.id))
            }
        }
        .pickerStyle(.navigationLink)
    }
}

struct LedgerPicker: View {
    @Environment(Store.self) private var store
    @Binding var selection: UUID
    var body: some View {
        Picker("Ledger", selection: $selection) {
            ForEach(store.db.ledgers.filter { !$0.archived || $0.id == selection }) { Label($0.name, systemImage: $0.icon).tag($0.id) }
        }
    }
}

struct CurrencyPicker: View {
    @Environment(Store.self) private var store
    var title: LocalizedStringKey = "Currency"
    @Binding var selection: String

    private var codes: [String] {
        let db = store.db
        let used = [db.settings.baseCurrency] + db.settings.rates.keys.sorted() + [selection]
        return used.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }
    private var others: [String] { Locale.commonISOCurrencyCodes.filter { !codes.contains($0) } }

    var body: some View {
        Picker(title, selection: $selection) {
            Section { ForEach(codes, id: \.self) { Text(label($0)).tag($0) } }
            Section { ForEach(others, id: \.self) { Text(label($0)).tag($0) } }
        }
        .pickerStyle(.navigationLink)
    }

    private func label(_ code: String) -> String {
        "\(code)  \(Locale.current.localizedString(forCurrencyCode: code) ?? "")"
    }
}

struct ColorRow: View {
    @Binding var selection: String
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(Color.names, id: \.self) { name in
                    Button { selection = name } label: {
                        Circle().fill(Color.named(name)).frame(width: 30, height: 30)
                            .overlay { if selection == name { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white) } }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(name)
                    .accessibilityAddTraits(selection == name ? .isSelected : [])
                }
            }
            .padding(.vertical, 4)
        }
    }
}

struct IconGrid: View {
    @Binding var selection: String
    var color: String

    static let icons = [
        "fork.knife", "cup.and.saucer", "cart", "birthday.cake", "wineglass", "carrot", "tram", "bus", "car", "bicycle", "fuelpump", "airplane",
        "ferry", "bed.double", "bag", "tshirt", "shoe", "desktopcomputer", "iphone", "headphones", "house", "bolt", "drop", "wifi", "washer", "sofa",
        "hammer", "wrench.and.screwdriver", "cross.case", "pills", "dumbbell", "figure.run", "heart", "gamecontroller", "film", "music.note", "ticket",
        "camera", "book", "graduationcap", "pencil", "briefcase", "doc.text", "percent", "banknote", "creditcard", "building.columns", "chart.line.uptrend.xyaxis",
        "tray.full", "giftcard", "gift", "sparkles", "star", "pawprint", "leaf", "figure.2.and.child.holdinghands", "person.2", "phone", "globe", "umbrella",
        "scissors", "paintbrush", "tag", "book.closed", "bitcoinsign.circle", "dollarsign.circle", "square.grid.2x2", "ellipsis.circle",
    ]

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 44))], spacing: 10) {
            ForEach(Self.icons, id: \.self) { icon in
                Button { selection = icon } label: {
                    Image(systemName: icon)
                        .frame(width: 42, height: 42)
                        .foregroundStyle(selection == icon ? Color.white : Color.primary)
                        .background(selection == icon ? Color.named(color) : Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(icon.replacingOccurrences(of: ".", with: " "))
            }
        }
        .padding(.vertical, 6)
    }
}

struct TransactionRow: View {
    @Environment(Store.self) private var store
    var t: Transaction
    var showsDate = false

    private var category: Category? { store.db.category(t.categoryID) }

    private var title: String {
        if t.kind == .transfer {
            return "\(store.db.account(t.accountID)?.name ?? String(localized: "No account")) → \(store.db.account(t.toAccountID)?.name ?? String(localized: "No account"))"
        }
        if t.refundOf != nil { return String(localized: "Refund") }
        if t.claimOf != nil { return String(localized: "Claim received") }
        return category?.name ?? String(localized: "Uncategorised")
    }

    private var subtitle: String {
        var parts: [String] = []
        if showsDate { parts.append(t.date.formatted(date: .abbreviated, time: .omitted)) }
        if t.kind != .transfer, let account = store.db.account(t.accountID) { parts.append(account.name) }
        if !t.payee.isEmpty { parts.append(t.payee) }
        if !t.note.isEmpty { parts.append(t.note) }
        parts += t.tags.map { "#\($0)" }
        return parts.joined(separator: " · ")
    }

    private var icon: (String, String) {
        if t.kind == .transfer { return ("arrow.left.arrow.right", "gray") }
        if t.refundOf != nil { return ("arrow.uturn.backward", "gray") }
        if t.claimOf != nil { return ("person.badge.clock", "gray") }
        return (category?.icon ?? "questionmark", category?.color ?? "gray")
    }

    var body: some View {
        HStack(spacing: 12) {
            IconBadge(icon: icon.0, color: icon.1, size: Layout.shared.density.badge)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).lineLimit(1)
                if !subtitle.isEmpty { Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                MoneyText(t.kind == .expense ? -t.net : t.net, t.currency, sign: t.kind == .income)
                    .foregroundStyle(t.kind == .income ? Color.income : Color.primary)
                if t.claim == .pending { Text("To claim").font(.caption2).foregroundStyle(.secondary) }
                if t.claim == .settled { Text("Paid back").font(.caption2).foregroundStyle(.secondary) }
                if !t.photos.isEmpty { Image(systemName: "paperclip").font(.caption2).foregroundStyle(.secondary) }
            }
        }
        .padding(.vertical, Layout.shared.density.padding)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct EmptyNote: View {
    var title: LocalizedStringKey
    var icon: String
    var text: LocalizedStringKey
    var body: some View {
        ContentUnavailableView { Label(title, systemImage: icon) } description: { Text(text) }
    }
}

/// Files handed to the share sheet.
struct ShareFile: Identifiable {
    let url: URL
    var id: URL { url }

    static func make(_ name: String, _ data: Data) -> ShareFile? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        return (try? data.write(to: url, options: .atomic)).map { ShareFile(url: url) }
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    var url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_: UIActivityViewController, context: Context) {}
}
