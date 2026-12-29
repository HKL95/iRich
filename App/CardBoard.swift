import IRichCore
import SwiftUI

// Cards that work the same on every page. A page keeps a `CardBoard`, and shows it with `CardRows` and `.cardBoard()`.
// What a card can show is a `CardKind`. Add new kinds to `CardCatalog`, and every page can use them.

enum CardSize: String, Codable, CaseIterable, Identifiable {
    /// One line with the title and a figure. Every kind with a `.figure` has it.
    case slim
    /// Half the width. Two that follow each other share a row.
    case small
    /// Half the width, and as high as two small ones.
    case tall
    case medium
    /// The full width, and taller.
    case large
    case huge

    /// What a kind has when it names no sizes. Tall and huge need content that fills them.
    static let usual: [CardSize] = [.small, .medium, .large]

    var id: String { rawValue }
    var isHalf: Bool { self == .small || self == .tall }
    var title: LocalizedStringKey {
        switch self {
        case .slim: "Slim"
        case .small: "Small"
        case .tall: "Tall"
        case .medium: "Medium"
        case .large: "Large"
        case .huge: "Extra large"
        }
    }

    /// The size a card gets when its corner is dragged: `width` as a share of the page, `down` in points from where the drag began.
    static func dragged(from start: CardSize, width: CGFloat, down: CGFloat, in sizes: [CardSize]) -> CardSize {
        let halves = allCases.filter { $0.isHalf && sizes.contains($0) }, wides = allCases.filter { !$0.isHalf && sizes.contains($0) }
        let group = halves.isEmpty ? wides : wides.isEmpty ? halves : width < 0.72 ? halves : wides
        // Going from half to full width keeps about the same height.
        let near: CardSize = switch start {
        case .small where !group.contains(.small): .medium
        case .tall where !group.contains(.tall): .large
        case .slim, .medium: group.contains(start) ? start : .small
        case .large, .huge: group.contains(start) ? start : .tall
        default: start
        }
        guard !group.isEmpty else { return start }
        let from = group.firstIndex(of: near) ?? (near == .tall || near == .large ? group.count - 1 : 0)
        return group[min(max(from + Int((down / 85).rounded()), 0), group.count - 1)]
    }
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

    /// Half the width, so the content takes its small form.
    var isSmall: Bool { size.isHalf }
    var isTall: Bool { size == .tall }
    var isLarge: Bool { size == .large || size == .huge }
    /// A folded or slim card is one line across the page.
    var isLine: Bool { isFolded || size == .slim }
    var isHalf: Bool { size.isHalf && !isFolded }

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

/// One line of the page: a card across it, or two columns of small ones.
struct CardRow: Identifiable {
    var columns: [[Card]]
    var id: UUID { columns[0][0].id }

    static func all(_ cards: [Card]) -> [CardRow] {
        var rows: [CardRow] = [], i = 0
        while i < cards.count {
            let card = cards[i], next = cards[(i + 1)...].prefix(2)
            if !card.isHalf || next.first?.isHalf != true { rows.append(CardRow(columns: [[card]])); i += 1 } else if card.isTall, next.count == 2, next.allSatisfy({ $0.isHalf && !$0.isTall }) {
                rows.append(CardRow(columns: [[card], Array(next)])); i += 3
            } else { rows.append(CardRow(columns: [[card], [next.first!]])); i += 2 }
        }
        return rows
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
    var sizes = CardSize.usual
    var standard = CardSize.medium
    /// White on the accent colour. For one main card on a page.
    var isHero = false
    /// True when the content has touches of its own, such as reading a chart. Then only the title opens the full page.
    var isInteractive = false
    /// The options a new card starts with.
    var options: [String: String] = [:]
    let content: (Card) -> AnyView
    fileprivate(set) var figureView: ((Card) -> AnyView)?
    fileprivate var detailView: ((Card) -> AnyView)?
    fileprivate var choicesView: ((Binding<Card>) -> AnyView)?
    fileprivate var formView: ((Binding<Card>) -> AnyView)?
    fileprivate var pageView: ((Card) -> AnyView)?
    fileprivate(set) var usualName: ((Card, Database) -> String?)?

    init<Content: View>(_ id: String, _ title: LocalizedStringKey, _ summary: LocalizedStringKey, icon: String, group: CardGroup,
                        sizes: [CardSize] = CardSize.usual, standard: CardSize = .medium, isHero: Bool = false, isInteractive: Bool = false,
                        options: [String: String] = [:], @ViewBuilder content: @escaping (Card) -> Content) {
        self.id = id; self.title = title; self.summary = summary; self.icon = icon; self.group = group
        self.sizes = sizes; self.standard = standard; self.isHero = isHero; self.isInteractive = isInteractive; self.options = options
        self.content = { AnyView(content($0)) }
    }

    private func with(_ change: (inout CardKind) -> Void) -> CardKind { var copy = self; change(&copy); return copy }

    /// The one figure a folded card still shows.
    func figure<Content: View>(@ViewBuilder _ view: @escaping (Card) -> Content) -> CardKind { with {
        $0.figureView = { AnyView(view($0)) }
        if !$0.sizes.contains(.slim) { $0.sizes.insert(.slim, at: 0) }
    } }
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

    /// White on the accent colour, unless the user turned that off for the card.
    func isHero(_ card: Card) -> Bool { isHero && !card.flag("plain") }

    func card(_ size: CardSize? = nil) -> Card { Card(id, size ?? standard, options: options) }
}

@MainActor
enum CardCatalog {
    /// One line for each file that brings kinds.
    static let all: [CardKind] = [
        CardKind.page,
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
    /// True after a card is held, as on the Home Screen: every card can then be dragged, resized and removed.
    private(set) var isArranging = false
    /// The card in the user's hand, and where its middle is on the page.
    var lifted: UUID?
    var finger = CGPoint.zero
    /// The card whose corner is being dragged, and the size asked for.
    var stretched: UUID?
    var stretch = CGSize.zero
    @ObservationIgnored lazy var hands = CardHands(self)

    /// Opens a card's full page. Not when the tap was a hold that began the arranging.
    func open(_ card: Card) { if !isArranging { opened = card } }

    func arrange(_ on: Bool) {
        guard isArranging != on else { return }
        if !on { hands.letGo() }
        Layout.shared.animate { isArranging = on }
        hands.modeChanged()
    }

    /// `old` reads a layout that an earlier version saved in another form.
    init(_ key: String, groups: [CardGroup] = CardGroup.allCases, standard: @escaping @autoclosure () -> [Card], old: () -> [Card]? = { nil }) {
        self.key = key; self.groups = groups; self.standard = standard
        cards = Self.saved(key) ?? old() ?? standard()
    }

    /// The cards kept under a key. A card that can't be read is left out, without losing the others.
    static func saved(_ key: String) -> [Card]? {
        struct Maybe: Decodable { var card: Card?; init(from decoder: Decoder) throws { card = try? Card(from: decoder) } }
        return UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([Maybe].self, from: $0) }?.compactMap(\.card)
    }

    func has(_ kind: String) -> Bool { cards.contains { $0.kind == kind } }

    private func save() { UserDefaults.standard.set(try? JSONEncoder().encode(cards), forKey: key) }

    /// Kinds this version doesn't know stay saved, but aren't shown.
    var shown: [Card] { cards.filter { CardCatalog.kind($0.kind) != nil } }

    var rows: [CardRow] { CardRow.all(shown) }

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

    /// Puts a card where another one is. The others make room.
    func put(_ id: UUID, at target: UUID) {
        guard id != target, let from = cards.firstIndex(where: { $0.id == id }), let to = cards.firstIndex(where: { $0.id == target }) else { return }
        Layout.shared.animate { cards.insert(cards.remove(at: from), at: to) }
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
        Group {
            if board.isArranging {
                Section { ArrangedCards(board: board).listRowInsets(EdgeInsets()).listRowBackground(Color.clear) }
            } else {
                ForEach(board.rows) { row in Section { line(row) } }
            }
        }
        .environment(\.cardBoard, board)
    }

    @ViewBuilder private func line(_ row: CardRow) -> some View {
        if let card = row.columns[0].first, !card.isHalf {
            if let kind = CardCatalog.kind(card.kind) { WideCard(board: board, kind: kind, card: card) }
        } else {
            HStack(alignment: .top, spacing: 12) {
                ForEach(row.columns, id: \.first!.id) { column in
                    VStack(spacing: 12) { ForEach(column) { card in if let kind = CardCatalog.kind(card.kind) { HalfCard(board: board, kind: kind, card: card) } } }
                }
                if row.columns.count == 1 { Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        }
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
            .safeAreaInset(edge: .bottom) {
                if board.isArranging {
                    ActionBar {
                        Button("Add a card", systemImage: "plus") { board.isAdding = true }.accessibilityIdentifier("arrange-add")
                        Spacer()
                        Button("Done") { board.arrange(false) }.fontWeight(.semibold).accessibilityIdentifier("arrange-done")
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .onDisappear { board.arrange(false) }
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
        if kind.isHero(card) {
            VStack(alignment: .leading, spacing: 6) {
                CardHeader(board: board, kind: kind, card: card)
                if !card.isLine { CardFace(board: board, kind: kind, card: card) }
            }
            .foregroundStyle(.white)
            .padding(.bottom, card.isLine ? 0 : 4)
            .background { CardSpot(board: board, card: card.id).padding(-12) }
            .listRowBackground(HeroFill())
        } else {
            CardHeader(board: board, kind: kind, card: card)
                .padding(.bottom, card.isLine ? 0 : -8)
                .background { CardSpot(board: board, card: card.id).padding(-12) }
                .listRowSeparator(.hidden, edges: .bottom)
                .listRowBackground(Color.cardRow)
            if !card.isLine { CardFace(board: board, kind: kind, card: card).background { CardSpot(board: board, card: card.id).padding(-12) }.listRowBackground(Color.cardRow) }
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
        .cardTile(isHero: kind.isHero(card), card.isTall ? CardTile.tall : CardTile.small)
        .background(CardSpot(board: board, card: card.id))
    }
}

enum CardTile {
    static let small: CGFloat = 150
    static let tall: CGFloat = 312
}

extension View {
    func cardTile(isHero: Bool, _ height: CGFloat = CardTile.small) -> some View {
        foregroundStyle(isHero ? Color.white : Color.primary)
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: height, maxHeight: .infinity, alignment: .topLeading)
            .background { if isHero { HeroFill() } else { Color.cardFill } }
            .clipShape(RoundedRectangle(cornerRadius: 26))
    }
}

private struct CardFace: View {
    var board: CardBoard
    var kind: CardKind
    var card: Card

    var body: some View {
        if kind.pageView != nil, card.isSmall || !kind.isInteractive {
            Button { board.open(card) } label: {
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
struct CardName: View {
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
            Button { if kind.pageView != nil { board.open(card) } } label: {
                HStack(spacing: 7) {
                    CardIcon(kind: kind, isHero: kind.isHero(card), size: card.isHalf ? 22 : 26)
                    CardName(kind: kind, card: card)
                        .font(card.isHalf ? .subheadline.weight(.semibold) : .headline)
                        .lineLimit(card.isHalf ? 2 : 1).minimumScaleFactor(0.8).multilineTextAlignment(.leading)
                    if kind.pageView != nil, !card.isHalf { Image(systemName: "chevron.right").font(.caption2.bold()).opacity(0.4) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("title-\(kind.id)")
            Spacer(minLength: 4)
            if card.isLine, let figure = kind.figureView {
                figure(card).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
            } else if !card.isHalf, let detail = kind.detailView {
                detail(card).font(.caption).opacity(0.65).lineLimit(1)
            }
            CardMenu(board: board, kind: kind, card: card)
            if !card.isHalf, card.size != .slim {
                Button { board.change(card) { $0.isFolded.toggle() } } label: {
                    Image(systemName: "chevron.down").font(.caption.bold()).rotationEffect(.degrees(card.isFolded ? -90 : 0))
                        .frame(width: 30, height: 30).contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .foregroundStyle(kind.isHero(card) ? Color.white : Color.secondary)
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
            Button("Move and resize", systemImage: "rectangle.3.group") { board.arrange(true) }
            if card.size != .slim { Button(card.isFolded ? "Unfold" : "Fold", systemImage: card.isFolded ? "chevron.down" : "chevron.right") { board.change(card) { $0.isFolded.toggle() } } }
            Divider()
            Button("Move up", systemImage: "arrow.up") { board.move(card, by: -1) }.disabled(place == 0)
            Button("Move down", systemImage: "arrow.down") { board.move(card, by: 1) }.disabled(place == shown.count - 1)
            Button("Remove", systemImage: "minus.circle", role: .destructive) { board.remove(card) }
        } label: {
            Image(systemName: "ellipsis").frame(width: 30, height: 30).contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .foregroundStyle(kind.isHero(card) ? Color.white : Color.secondary)
        .accessibilityLabel("Card options")
        .accessibilityIdentifier("menu-\(kind.id)")
    }
}

/// The kind's own sign: a filled symbol on its own colour. It hops once when the card comes into view.
struct CardIcon: View {
    var kind: CardKind
    var isHero = false
    var size: CGFloat = 26
    @State private var hops = 0

    var body: some View {
        let look = CardLook.of(kind)
        Group {
            if isHero { Image(systemName: look.icon).font(.system(size: size * 0.62, weight: .semibold)).frame(width: size, height: size) } else { IconBadge(icon: look.icon, color: look.color, size: size) }
        }
        .symbolVariant(.fill)
        .symbolEffect(.bounce, options: .nonRepeating, value: hops)
        .accessibilityHidden(true)
        .onAppear { if Layout.shared.motion != nil { hops += 1 } }
    }
}

/// A card as it will look, without touches.
struct CardPortrait: View {
    var kind: CardKind
    var card: Card

    var body: some View {
        VStack(alignment: .leading, spacing: card.isHalf ? 10 : 16) {
            HStack(spacing: 7) {
                CardIcon(kind: kind, isHero: kind.isHero(card), size: card.isHalf ? 22 : 26)
                CardName(kind: kind, card: card).font(card.isHalf ? .subheadline.weight(.semibold) : .headline).lineLimit(card.isHalf ? 2 : 1).minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                if card.isLine, let figure = kind.figureView { figure(card).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7) }
            }
            if !card.isLine { kind.content(card) }
        }
        .environment(\.isCardPreview, true)
        .allowsHitTesting(false)
        .cardTile(isHero: kind.isHero(card), card.isLine ? 0 : card.isTall ? CardTile.tall : card.isHalf ? CardTile.small : 0)
    }
}

/// The sizes as small drawings.
struct SizePicker: View {
    var sizes: [CardSize]
    @Binding var size: CardSize

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            ForEach(CardSize.allCases.filter(sizes.contains)) { one in
                let isChosen = one == size
                Button { size = one } label: {
                    VStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 4).fill(isChosen ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary)).frame(width: Self.shape(one).width, height: Self.shape(one).height)
                        Text(one.title).font(.caption2.weight(isChosen ? .semibold : .regular)).foregroundStyle(isChosen ? Color.primary : Color.secondary).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(one.title))
                .accessibilityAddTraits(isChosen ? .isSelected : [])
                .accessibilityIdentifier("size-\(one.rawValue)")
            }
        }
        .frame(height: 58, alignment: .bottom)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Size")
    }

    private static func shape(_ size: CardSize) -> CGSize {
        switch size {
        case .slim: CGSize(width: 36, height: 7)
        case .small: CGSize(width: 17, height: 17)
        case .tall: CGSize(width: 17, height: 36)
        case .medium: CGSize(width: 36, height: 17)
        case .large: CGSize(width: 36, height: 26)
        case .huge: CGSize(width: 36, height: 38)
        }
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
            Form { Group {
                if let kind = CardCatalog.kind(card.kind) {
                    Section {
                        TextField(text: saved.name) { Text(kind.title) }
                        if kind.sizes.count > 1 {
                            SizePicker(sizes: kind.sizes, size: saved.size)
                        }
                    } header: { Text("Name and size") }
                    if kind.choicesView != nil || kind.isHero {
                        Section("What it shows") {
                            if let choices = kind.choicesView { choices(saved) }
                            if kind.isHero { Toggle("Coloured background", isOn: Binding(get: { !saved.wrappedValue.flag("plain") }, set: { saved.wrappedValue.options["plain"] = $0 ? "0" : "1" })) }
                        }
                    }
                    if let form = kind.formView { form(saved) }
                    Section { Button("Remove", role: .destructive) { dismiss(); board.remove(card) } }
                }
            }.listRowBackground(Color.cardRow) }
            .listLook()
            .navigationTitle("Edit card")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        // The page stays in view above, so each choice shows at once.
        .presentationDetents([.medium, .large])
        .presentationBackground { PageBackdrop() }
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
            .pageBackground()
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
                CardIcon(kind: kind, size: 24)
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
                .background { if kind.isHero { HeroFill() } else { Color.cardFill } }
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
        List { Group {
            Section {
                CardPortrait(kind: kind, card: card)
                .frame(maxWidth: card.isSmall ? 176 : .infinity)
                .frame(maxWidth: .infinity)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            } footer: { Text(kind.summary) }
            Section {
                if kind.sizes.count > 1 {
                    SizePicker(sizes: kind.sizes, size: $card.size.animation(.snappy))
                }
                if let choices = kind.choicesView { choices($card) }
            }
            if let form = kind.formView { form($card) }
            if let page = kind.pageView {
                Section { NavigationLink { page(card) } label: { Label("Open it in full", systemImage: "arrow.up.left.and.arrow.down.right") }.accessibilityIdentifier("full-\(kind.id)") }
            }
        }.listRowBackground(Color.cardRow) }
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
struct CardArranger: View {
    var board: CardBoard

    var body: some View {
        List { Group {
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
            } header: { Text("On the page") } footer: { Text("Touch and hold a card, then drag it to change the order. Two small or tall cards next to each other share a row.") }
            Section {
                Button("Fold all") { board.foldAll(true) }
                Button("Unfold all") { board.foldAll(false) }
                Button("Back to the standard cards", role: .destructive) { board.reset() }
            }
        }.listRowBackground(Color.cardRow) }
        .listLook()
        .navigationTitle("Arrange cards")
        .navigationBarTitleDisplayMode(.inline)
    }
}
