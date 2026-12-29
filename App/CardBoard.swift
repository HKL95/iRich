import IRichCore
import SwiftUI

// Cards that work the same on every page. A page keeps a `CardBoard`, and shows it with `CardRows` and `.cardBoard()`.
// What a card can show is a `CardKind`. Add new kinds to `CardCatalog`, and every page can use them.

enum CardSize: String, Codable, CaseIterable, Identifiable {
    /// Half the width. Two that follow each other share a row.
    case small
    case medium
    /// The full width, and taller.
    case large
    var id: String { rawValue }
    var title: LocalizedStringKey { self == .small ? "Small" : self == .medium ? "Medium" : "Large" }
}

/// A card on a page: what it shows, how big it is, and the user's choices for it.
struct Card: Codable, Identifiable, Hashable {
    var id = UUID()
    var kind: String
    var size = CardSize.medium
    var isFolded = false
    /// The user's own title. Empty for the usual one.
    var name = ""
    var options: [String: String] = [:]

    init(_ kind: String, _ size: CardSize = .medium, options: [String: String] = [:]) {
        self.kind = kind; self.size = size; self.options = options
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(String.self, forKey: .kind)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        size = (try? c.decode(CardSize.self, forKey: .size)) ?? .medium
        isFolded = (try? c.decode(Bool.self, forKey: .isFolded)) ?? false
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        options = (try? c.decode([String: String].self, forKey: .options)) ?? [:]
    }

    var isSmall: Bool { size == .small }
    /// A folded card is one line across the page, whatever its size.
    var isHalf: Bool { size == .small && !isFolded }

    func text(_ key: String, _ fallback: String = "") -> String { options[key] ?? fallback }
    func number(_ key: String, _ fallback: Int) -> Int { options[key].flatMap { Int($0) } ?? fallback }
    func flag(_ key: String, _ fallback: Bool = false) -> Bool { options[key].map { $0 == "1" } ?? fallback }
    func uuid(_ key: String) -> UUID? { options[key].flatMap { UUID(uuidString: $0) } }
    func choice<Choice: RawRepresentable>(_ key: String, _ fallback: Choice) -> Choice where Choice.RawValue == String {
        options[key].flatMap { Choice(rawValue: $0) } ?? fallback
    }
}

/// A card's options, for its pickers and fields.
extension Binding where Value == Card {
    func text(_ key: String, _ fallback: String = "") -> Binding<String> {
        Binding<String>(get: { wrappedValue.text(key, fallback) }, set: { wrappedValue.options[key] = $0 })
    }
    func number(_ key: String, _ fallback: Int) -> Binding<Int> {
        Binding<Int>(get: { wrappedValue.number(key, fallback) }, set: { wrappedValue.options[key] = String($0) })
    }
    func flag(_ key: String, _ fallback: Bool = false) -> Binding<Bool> {
        Binding<Bool>(get: { wrappedValue.flag(key, fallback) }, set: { wrappedValue.options[key] = $0 ? "1" : "0" })
    }
    func uuid(_ key: String) -> Binding<UUID?> {
        Binding<UUID?>(get: { wrappedValue.uuid(key) }, set: { wrappedValue.options[key] = $0?.uuidString })
    }
    func choice<Choice: RawRepresentable>(_ key: String, _ fallback: Choice) -> Binding<Choice> where Choice.RawValue == String {
        Binding<Choice>(get: { wrappedValue.choice(key, fallback) }, set: { wrappedValue.options[key] = $0.rawValue })
    }
}

/// The headings in the gallery.
enum CardGroup: String, CaseIterable, Identifiable {
    case spending, assets, everyday
    var id: String { rawValue }
    var title: LocalizedStringKey { self == .spending ? "Income and spending" : self == .assets ? "Accounts and assets" : "Everyday" }
}

/// Something a card can show. `content` must fit a half-width card when `card.isSmall`, and may then hold no links or buttons.
@MainActor
struct CardKind: Identifiable {
    let id: String
    let title: LocalizedStringKey
    let summary: LocalizedStringKey
    let icon: String
    let group: CardGroup
    var sizes = CardSize.allCases
    var standard = CardSize.medium
    /// White on the accent colour. For one main card on a page.
    var isHero = false
    /// True when the content has touches of its own, such as reading a chart. Then only the title opens the full page.
    var isInteractive = false
    /// The options a new card starts with.
    var options: [String: String] = [:]
    fileprivate let content: (Card) -> AnyView
    fileprivate var figureView: ((Card) -> AnyView)?
    fileprivate var detailView: ((Card) -> AnyView)?
    fileprivate var choicesView: ((Binding<Card>) -> AnyView)?
    fileprivate var formView: ((Binding<Card>) -> AnyView)?
    fileprivate var pageView: ((Card) -> AnyView)?
    fileprivate var usualName: ((Card, Database) -> String?)?

    init<Content: View>(_ id: String, _ title: LocalizedStringKey, _ summary: LocalizedStringKey, icon: String, group: CardGroup,
                        sizes: [CardSize] = CardSize.allCases, standard: CardSize = .medium, isHero: Bool = false, isInteractive: Bool = false,
                        options: [String: String] = [:], @ViewBuilder content: @escaping (Card) -> Content) {
        self.id = id; self.title = title; self.summary = summary; self.icon = icon; self.group = group
        self.sizes = sizes; self.standard = standard; self.isHero = isHero; self.isInteractive = isInteractive; self.options = options
        self.content = { AnyView(content($0)) }
    }

    private func with(_ change: (inout CardKind) -> Void) -> CardKind { var copy = self; change(&copy); return copy }

    /// The one figure a folded card still shows.
    func figure<Content: View>(@ViewBuilder _ view: @escaping (Card) -> Content) -> CardKind { with { $0.figureView = { AnyView(view($0)) } } }
    /// A few words next to the title, such as the period.
    func detail<Content: View>(@ViewBuilder _ view: @escaping (Card) -> Content) -> CardKind { with { $0.detailView = { AnyView(view($0)) } } }
    /// Pickers and toggles only: they appear in the card's menu and in its edit page.
    func choices<Content: View>(@ViewBuilder _ view: @escaping (Binding<Card>) -> Content) -> CardKind { with { $0.choicesView = { AnyView(view($0)) } } }
    /// Sections for the edit page, for options that need more than a picker.
    func form<Content: View>(@ViewBuilder _ view: @escaping (Binding<Card>) -> Content) -> CardKind { with { $0.formView = { AnyView(view($0)) } } }
    /// The full page behind the card. It sets its own title.
    func page<Content: View>(@ViewBuilder _ view: @escaping (Card) -> Content) -> CardKind { with { $0.pageView = { AnyView(view($0)) } } }
    /// A title that depends on the options, such as an account's name.
    func named(_ name: @escaping (Card, Database) -> String?) -> CardKind { with { $0.usualName = name } }

    func card(_ size: CardSize? = nil) -> Card { Card(id, size ?? standard, options: options) }
}

@MainActor
enum CardCatalog {
    /// One line for each file that brings kinds.
    static let all: [CardKind] = [
        CardKind.statistics,
        CardKind.assets,
        CardKind.live,
    ].flatMap { $0 }

    private static let byID = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    static func kind(_ id: String) -> CardKind? { byID[id] }
}

/// The cards on one page, saved on this device.
@MainActor @Observable
final class CardBoard {
    let key: String
    /// The headings in the gallery, the page's own first.
    let groups: [CardGroup]
    private let standard: () -> [Card]
    var cards: [Card] { didSet { if cards != oldValue { save() } } }

    /// What the page shows right now. Not saved.
    var opened: Card?
    var editing: Card?
    var isAdding = false

    /// `old` reads a layout that an earlier version saved in another form.
    init(_ key: String, groups: [CardGroup] = CardGroup.allCases, standard: @escaping @autoclosure () -> [Card], old: () -> [Card]? = { nil }) {
        /// A card that can't be read is left out, without losing the others.
        struct Maybe: Decodable { var card: Card?; init(from decoder: Decoder) throws { card = try? Card(from: decoder) } }
        self.key = key; self.groups = groups; self.standard = standard
        let saved = UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([Maybe].self, from: $0) }?.compactMap(\.card)
        cards = saved ?? old() ?? standard()
    }

    private func save() { UserDefaults.standard.set(try? JSONEncoder().encode(cards), forKey: key) }

    /// Kinds this version doesn't know stay saved, but aren't shown.
    var shown: [Card] { cards.filter { CardCatalog.kind($0.kind) != nil } }

    var rows: [[Card]] {
        shown.reduce(into: []) { rows, card in
            if card.isHalf, let last = rows.last, last.count == 1, last[0].isHalf { rows[rows.count - 1].append(card) } else { rows.append([card]) }
        }
    }

    func add(_ card: Card) { Layout.shared.animate { cards.append(card) } }
    func remove(_ card: Card) { Layout.shared.animate { cards.removeAll { $0.id == card.id } } }
    func reset() { Layout.shared.animate { cards = standard() } }
    func change(_ card: Card, _ edit: (inout Card) -> Void) {
        guard let i = cards.firstIndex(where: { $0.id == card.id }) else { return }
        Layout.shared.animate { edit(&cards[i]) }
    }
    func foldAll(_ folded: Bool) { Layout.shared.animate { for i in cards.indices { cards[i].isFolded = folded } } }

    /// Moves a card past its neighbour on the page.
    func move(_ card: Card, by step: Int) {
        let shown = self.shown
        guard let place = shown.firstIndex(where: { $0.id == card.id }), shown.indices.contains(place + step),
              let from = cards.firstIndex(where: { $0.id == card.id }), let to = cards.firstIndex(where: { $0.id == shown[place + step].id }) else { return }
        Layout.shared.animate { cards.swapAt(from, to) }
    }

    func move(_ from: IndexSet, _ to: Int) {
        var list = shown
        list.move(fromOffsets: from, toOffset: to)
        cards = list + cards.filter { CardCatalog.kind($0.kind) == nil }
    }

    func binding(_ card: Card) -> Binding<Card> {
        Binding(get: { self.cards.first { $0.id == card.id } ?? card }, set: { new in self.change(card) { $0 = new } })
    }
}

extension EnvironmentValues {
    /// True in the gallery, where a card is only a picture of itself.
    @Entry var isCardPreview = false
    /// The board that shows the card, for content that changes its own options.
    @Entry var cardBoard: CardBoard?
}

// MARK: On the page

/// The board's cards, as sections of a List.
struct CardRows: View {
    var board: CardBoard

    var body: some View {
        ForEach(board.rows, id: \.first!.id) { row in
            Section {
                if let card = row.first, let kind = CardCatalog.kind(card.kind), !card.isHalf {
                    WideCard(board: board, kind: kind, card: card)
                } else {
                    HStack(spacing: 12) {
                        ForEach(row) { card in if let kind = CardCatalog.kind(card.kind) { HalfCard(board: board, kind: kind, card: card) } }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }
            }
        }
        .environment(\.cardBoard, board)
    }
}

extension View {
    /// Goes on the List that holds `CardRows`, inside its NavigationStack. Opens cards, their edit pages and the gallery.
    func cardBoard(_ board: CardBoard) -> some View { modifier(CardBoardPages(board: board)) }
}

private struct CardBoardPages: ViewModifier {
    @Bindable var board: CardBoard

    func body(content: Content) -> some View {
        content
            .navigationDestination(item: $board.opened) { card in CardCatalog.kind(card.kind)?.pageView?(card) }
            .sheet(item: $board.editing) { CardEditor(board: board, card: $0) }
            .sheet(isPresented: $board.isAdding) { CardGallery(board: board) }
            .sensoryFeedback(.selection, trigger: board.cards)
    }
}

/// The button that opens the gallery.
struct AddCardButton: View {
    var board: CardBoard
    var body: some View {
        Button { board.isAdding = true } label: { Label("Add a card", systemImage: "rectangle.stack.badge.plus") }
            .accessibilityIdentifier("add-card")
    }
}

private struct WideCard: View {
    var board: CardBoard
    var kind: CardKind
    var card: Card

    var body: some View {
        if kind.isHero {
            VStack(alignment: .leading, spacing: 12) {
                CardHeader(board: board, kind: kind, card: card)
                if !card.isFolded { CardFace(board: board, kind: kind, card: card) }
            }
            .foregroundStyle(.white)
            .padding(.vertical, 6)
            .listRowBackground(HeroFill())
        } else {
            CardHeader(board: board, kind: kind, card: card)
                .padding(.bottom, card.isFolded ? 0 : -8)
                .listRowSeparator(.hidden, edges: .bottom)
            if !card.isFolded { CardFace(board: board, kind: kind, card: card) }
        }
    }
}

private struct HalfCard: View {
    var board: CardBoard
    var kind: CardKind
    var card: Card

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardHeader(board: board, kind: kind, card: card)
            CardFace(board: board, kind: kind, card: card)
        }
        .cardTile(isHero: kind.isHero)
    }
}

private extension View {
    func cardTile(isHero: Bool) -> some View {
        foregroundStyle(isHero ? Color.white : Color.primary)
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 150, maxHeight: .infinity, alignment: .topLeading)
            .background { if isHero { HeroFill() } else { Color(.secondarySystemGroupedBackground) } }
            .clipShape(RoundedRectangle(cornerRadius: 26))
    }
}

private struct CardFace: View {
    var board: CardBoard
    var kind: CardKind
    var card: Card

    var body: some View {
        if kind.pageView != nil, card.isSmall || !kind.isInteractive {
            Button { board.opened = card } label: {
                kind.content(card).allowsHitTesting(false)
                    .frame(maxWidth: .infinity, maxHeight: card.isSmall ? .infinity : nil, alignment: .topLeading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .accessibilityIdentifier("card-\(kind.id)")
        } else { kind.content(card) }
    }
}

/// The card's title as the user or its options name it.
private struct CardName: View {
    @Environment(Store.self) private var store
    var kind: CardKind
    var card: Card
    var body: some View {
        if !card.name.isEmpty { Text(verbatim: card.name) } else if let name = kind.usualName?(card, store.db) { Text(verbatim: name) } else { Text(kind.title) }
    }
}

private struct CardHeader: View {
    var board: CardBoard
    var kind: CardKind
    var card: Card

    var body: some View {
        HStack(spacing: 6) {
            Button { if kind.pageView != nil { board.opened = card } } label: {
                HStack(spacing: 4) {
                    CardName(kind: kind, card: card)
                        .font(card.isHalf ? .subheadline.weight(.semibold) : .headline)
                        .lineLimit(1).minimumScaleFactor(0.8)
                    if kind.pageView != nil, !card.isHalf { Image(systemName: "chevron.right").font(.caption2.bold()).opacity(0.4) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("title-\(kind.id)")
            Spacer(minLength: 4)
            if card.isFolded, let figure = kind.figureView {
                figure(card).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
            } else if !card.isHalf, let detail = kind.detailView {
                detail(card).font(.caption).opacity(0.65).lineLimit(1)
            }
            CardMenu(board: board, kind: kind, card: card)
            if !card.isHalf {
                Button { board.change(card) { $0.isFolded.toggle() } } label: {
                    Image(systemName: "chevron.down").font(.caption.bold()).rotationEffect(.degrees(card.isFolded ? -90 : 0))
                        .frame(width: 30, height: 30).contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .foregroundStyle(kind.isHero ? Color.white : Color.secondary)
                .accessibilityLabel(card.isFolded ? Text("Unfold") : Text("Fold"))
                .accessibilityIdentifier("fold-\(kind.id)")
            }
        }
    }
}

private struct CardMenu: View {
    var board: CardBoard
    var kind: CardKind
    var card: Card

    var body: some View {
        let shown = board.shown, place = shown.firstIndex { $0.id == card.id }, saved = board.binding(card)
        Menu {
            Button("Edit card", systemImage: "slider.horizontal.3") { board.editing = card }
            if let choices = kind.choicesView { choices(saved).pickerStyle(.menu) }
            if kind.sizes.count > 1 {
                Picker("Size", selection: saved.size) { ForEach(kind.sizes) { Text($0.title).tag($0) } }.pickerStyle(.menu)
            }
            Button(card.isFolded ? "Unfold" : "Fold", systemImage: card.isFolded ? "chevron.down" : "chevron.right") { board.change(card) { $0.isFolded.toggle() } }
            Divider()
            Button("Move up", systemImage: "arrow.up") { board.move(card, by: -1) }.disabled(place == 0)
            Button("Move down", systemImage: "arrow.down") { board.move(card, by: 1) }.disabled(place == shown.count - 1)
            Button("Remove", systemImage: "minus.circle", role: .destructive) { board.remove(card) }
        } label: {
            Image(systemName: "ellipsis").frame(width: 30, height: 30).contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .foregroundStyle(kind.isHero ? Color.white : Color.secondary)
        .accessibilityLabel("Card options")
        .accessibilityIdentifier("menu-\(kind.id)")
    }
}

// MARK: Editing one card

private struct CardEditor: View {
    @Environment(\.dismiss) private var dismiss
    var board: CardBoard
    var card: Card

    var body: some View {
        let saved = board.binding(card)
        NavigationStack {
            Form {
                if let kind = CardCatalog.kind(card.kind) {
                    Section {
                        TextField(text: saved.name) { Text(kind.title) }
                        if kind.sizes.count > 1 {
                            Picker("Size", selection: saved.size) { ForEach(kind.sizes) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
                        }
                    } header: { Text("Name and size") }
                    if let choices = kind.choicesView { Section("What it shows") { choices(saved) } }
                    if let form = kind.formView { form(saved) }
                    Section { Button("Remove", role: .destructive) { dismiss(); board.remove(card) } }
                }
            }
            .navigationTitle("Edit card")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        // The page stays in view above, so each choice shows at once.
        .presentationDetents([.medium, .large])
        .presentationBackground(Color(.systemGroupedBackground))
    }
}

// MARK: The gallery

/// Every card as a small preview with the user's own figures, like the iPhone's widget gallery.
struct CardGallery: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(Store.self) private var store
    var board: CardBoard
    @State private var added = 0

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 22) {
                    ForEach(board.groups) { group in
                        let kinds = CardCatalog.all.filter { $0.group == group }
                        if !kinds.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                Text(group.title).font(.title3.bold()).accessibilityAddTraits(.isHeader)
                                LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible())], spacing: 18) { ForEach(kinds) { tile($0) } }
                            }
                        }
                    }
                }
                .padding(.horizontal, 16).padding(.bottom, 24)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Add a card")
            .navigationBarTitleDisplayMode(.inline)
            .sensoryFeedback(.success, trigger: added)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink { CardArranger(board: board) } label: { Text("Arrange") }.accessibilityIdentifier("arrange-cards")
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    private func tile(_ kind: CardKind) -> some View {
        let count = board.cards.filter { $0.kind == kind.id }.count
        return VStack(spacing: 2) {
            NavigationLink { CardPreviewPage(board: board, kind: kind) } label: { CardPicture(kind: kind, card: kind.card(.small)) }
                .buttonStyle(PressStyle())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(kind.title)).accessibilityHint(Text(kind.summary)).accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("preview-\(kind.id)")
            // The button sits under the picture, so it never covers a figure.
            HStack(spacing: 4) {
                Text(kind.title).font(.caption.weight(.medium)).lineLimit(2).minimumScaleFactor(0.85)
                if count > 0 { Image(systemName: "checkmark.circle.fill").font(.caption).foregroundStyle(.secondary).accessibilityLabel("On the page") }
                Spacer(minLength: 0)
                Button { board.add(kind.card()); added += 1 } label: {
                    Image(systemName: "plus.circle.fill").font(.title2).symbolRenderingMode(.palette).foregroundStyle(.white, Color.green)
                        .frame(width: 40, height: 40).contentShape(Rectangle())
                }
                .accessibilityLabel("Add to the page")
                .accessibilityIdentifier("add-\(kind.id)")
            }
            .padding(.leading, 6)
        }
    }
}

/// A picture of a card. It shows the small form, or a shrunken medium one for kinds that have no small form.
private struct CardPicture: View {
    var kind: CardKind
    var card: Card

    var body: some View {
        Group {
            if kind.sizes.contains(.small) {
                face(card).cardTile(isHero: kind.isHero)
            } else {
                Color.clear.overlay(alignment: .topLeading) {
                    GeometryReader { space in
                        face(kind.card(.medium)).padding(24).frame(width: 340, alignment: .topLeading).fixedSize(horizontal: false, vertical: true)
                            .scaleEffect(space.size.width / 340, anchor: .topLeading)
                    }
                }
                .foregroundStyle(kind.isHero ? Color.white : Color.primary)
                .background { if kind.isHero { HeroFill() } else { Color(.secondarySystemGroupedBackground) } }
                .clipShape(RoundedRectangle(cornerRadius: 26))
            }
        }
        .frame(height: 160)
        .clipShape(RoundedRectangle(cornerRadius: 26))
        .allowsHitTesting(false)
        .contentShape(Rectangle())
    }

    private func face(_ card: Card) -> some View {
        VStack(alignment: .leading, spacing: 10) { kind.content(card) }.environment(\.isCardPreview, true)
    }
}

/// One kind up close: its sizes, what it is for, and the button that adds it.
private struct CardPreviewPage: View {
    @Environment(\.dismiss) private var dismiss
    var board: CardBoard
    var kind: CardKind
    @State private var card: Card

    init(board: CardBoard, kind: CardKind) {
        self.board = board; self.kind = kind
        _card = State(initialValue: kind.card())
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    CardName(kind: kind, card: card).font(card.isSmall ? .subheadline.weight(.semibold) : .headline)
                    kind.content(card).allowsHitTesting(false)
                }
                .environment(\.isCardPreview, true)
                .cardTile(isHero: kind.isHero)
                .frame(maxWidth: card.isSmall ? 176 : .infinity)
                .frame(maxWidth: .infinity)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            } footer: { Text(kind.summary) }
            Section {
                if kind.sizes.count > 1 {
                    Picker("Size", selection: $card.size.animation(.snappy)) { ForEach(kind.sizes) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
                }
                if let choices = kind.choicesView { choices($card) }
            }
            if let form = kind.formView { form($card) }
            if let page = kind.pageView {
                Section { NavigationLink { page(card) } label: { Label("Open it in full", systemImage: "arrow.up.left.and.arrow.down.right") }.accessibilityIdentifier("full-\(kind.id)") }
            }
        }
        .listLook()
        .navigationTitle(kind.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Add") { board.add(card); dismiss() }.accessibilityIdentifier("add-this")
            }
        }
    }
}

/// The order of the cards on the page.
private struct CardArranger: View {
    var board: CardBoard

    var body: some View {
        List {
            Section {
                if board.shown.isEmpty { Text("No cards. Go back to add one.").foregroundStyle(.secondary) }
                ForEach(board.shown) { card in
                    if let kind = CardCatalog.kind(card.kind) {
                        HStack(spacing: 12) {
                            Button { board.remove(card) } label: {
                                Image(systemName: "minus.circle.fill").font(.title3).symbolRenderingMode(.palette).foregroundStyle(.white, Color.red).contentShape(Rectangle())
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Remove")
                            .accessibilityIdentifier("remove-\(kind.id)")
                            Image(systemName: kind.icon).foregroundStyle(.tint).frame(width: 26)
                            CardName(kind: kind, card: card).lineLimit(2).minimumScaleFactor(0.8)
                            Spacer(minLength: 4)
                            if kind.sizes.count > 1 {
                                Picker("Size", selection: board.binding(card).size) { ForEach(kind.sizes) { Text($0.title).tag($0) } }
                                    .pickerStyle(.menu).labelsHidden().fixedSize()
                            }
                            Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary).accessibilityHidden(true)
                        }
                    }
                }
                .onMove { board.move($0, $1) }
            } header: { Text("On the page") } footer: { Text("Touch and hold a card, then drag it to change the order. Two small cards next to each other share a row.") }
            Section {
                Button("Fold all") { board.foldAll(true) }
                Button("Unfold all") { board.foldAll(false) }
                Button("Back to the standard cards", role: .destructive) { board.reset() }
            }
        }
        .listLook()
        .navigationTitle("Arrange cards")
        .navigationBarTitleDisplayMode(.inline)
    }
}
