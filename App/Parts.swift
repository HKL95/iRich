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
    /// Another style than the chosen one, to show what it looks like.
    var style: Layout.Icons?

    var body: some View {
        if let brand = icon.iconBrand { BrandTile(brand: brand, size: size, isRound: Layout.shared.icons == .round).accessibilityHidden(true) } else { badge }
    }

    private var badge: some View {
        let style = style ?? Layout.shared.icons, tint = Color.named(color)
        return IconImage(icon: icon)
            .symbolVariant(.fill)
            .font(.system(size: size * (style == .plain || icon.isEmojiIcon ? 0.58 : 0.45), weight: .semibold))
            .foregroundStyle(style == .solid ? Color.white : tint)
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * (style == .round ? 0.5 : 0.3)))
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
            ForEach(store.db.ordered(for: store.db.settings.defaultLedgerID).accounts.filter { !$0.archived || $0.id == selection }.sorted { $0.order < $1.order }) { a in
                IconLabel(a.name, a.icon).tag(Optional(a.id))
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
                Section {
                    IconLabel(parent.name, parent.icon).fontWeight(.semibold).tag(Optional(parent.id))
                    ForEach(store.db.children(of: parent.id)) { child in IconLabel(child.name, child.icon).tag(Optional(child.id)) }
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
            ForEach(store.db.ledgers.filter { !$0.archived || $0.id == selection }) { IconLabel($0.name, $0.icon).tag($0.id) }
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

struct TransactionRow: View {
    @Environment(Store.self) private var store
    var t: Transaction
    var showsDate = false
    @AppStorage("rowTime") private var showsTime = true
    @AppStorage("rowPlace") private var showsPlace = false
    @AppStorage("rowNoteFirst") private var noteFirst = false

    private var usesNote: Bool { noteFirst && !t.note.isEmpty && t.refundOf == nil && t.claimOf == nil }

    private var category: Category? { store.db.category(t.categoryID) }

    private var title: String {
        if usesNote { return t.note }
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
        if showsTime { parts.append(t.date.formatted(date: .omitted, time: .shortened)) }
        if usesNote, t.kind != .transfer, let category { parts.append(category.name) }
        if !t.payee.isEmpty { parts.append(t.payee) }
        if !t.note.isEmpty, !usesNote { parts.append(t.note) }
        parts += t.tags.map { "#\($0)" }
        return parts.joined(separator: " · ")
    }

    private var icon: (String, String) {
        if t.kind == .transfer { return ("arrow.left.arrow.right", "gray") }
        if t.refundOf != nil { return ("arrow.uturn.backward", "gray") }
        if t.claimOf != nil { return ("person.badge.clock", "gray") }
        return (category?.icon ?? "questionmark", category?.color ?? "gray")
    }

    private var marks: [LocalizedStringKey] {
        var marks: [LocalizedStringKey] = []
        if t.claim == .pending { marks.append("To claim") }
        if t.claim == .settled { marks.append("Paid back") }
        if t.splitID != nil { marks.append("Split payment") }
        return marks
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            IconBadge(icon: icon.0, color: icon.1, size: Layout.shared.density.badge)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title).fontWeight(.medium).lineLimit(1)
                    Spacer(minLength: 8)
                    MoneyText(t.kind == .expense ? -t.net : t.net, t.currency, sign: t.kind == .income)
                        .fontWeight(.medium)
                        .foregroundStyle(t.kind == .income ? Color.income : Color.primary)
                        .layoutPriority(1)
                }
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: subtitle).lineLimit(1)
                    Spacer(minLength: 8)
                    if t.kind != .transfer, let account = store.db.account(t.accountID) { Text(verbatim: account.name).lineLimit(1) }
                }
                .font(.caption).foregroundStyle(.secondary)
                if showsPlace, !t.place.isEmpty { Label(t.place, systemImage: "mappin.and.ellipse").labelIconToTitleSpacing(4).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                if !marks.isEmpty || !t.photos.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(marks.indices, id: \.self) { i in
                            Text(marks[i]).font(.caption2.weight(.medium)).padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 5))
                        }
                        ForEach(t.photos.prefix(3), id: \.self) { name in
                            if let image = Thumbnails.image(name) { Image(uiImage: image).resizable().scaledToFill().frame(width: 34, height: 34).clipShape(RoundedRectangle(cornerRadius: 7)) }
                        }
                    }
                }
            }
        }
        .padding(.vertical, Layout.shared.density.padding)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Small copies of photos, kept because rows are drawn again and again while scrolling.
@MainActor
enum Thumbnails {
    private static let known = NSCache<NSString, UIImage>()

    static func image(_ name: String) -> UIImage? {
        if let image = known.object(forKey: name as NSString) { return image }
        guard let image = Store.photo(name)?.preparingThumbnail(of: CGSize(width: 136, height: 136)) else { return nil }
        known.setObject(image, forKey: name as NSString)
        return image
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
