import IRichCore
import SwiftUI

/// The parts the Records page had until version 0.1.55. Only read to turn them into cards.
enum HomeCard: String, Codable, CaseIterable {
    case summary, budget, trend, calendar, quickAdd, accounts, categories
}

/// How this device shows the app. Kept apart from the records, so each device can look different.
@MainActor @Observable
final class Layout {
    static let shared = Layout()

    enum Density: String, Codable, CaseIterable {
        case compact, regular, roomy
        var title: LocalizedStringKey { self == .compact ? "Compact" : self == .regular ? "Regular" : "Roomy" }
        var badge: CGFloat { self == .compact ? 28 : self == .regular ? 36 : 42 }
        /// Space above and below a record.
        var inset: CGFloat { self == .compact ? 5 : self == .regular ? 9 : 12 }
        var padding: CGFloat { self == .roomy ? 5 : 0 }
        var rowHeight: CGFloat { self == .compact ? 34 : 44 }
        var spacing: ListSectionSpacing { self == .compact ? .custom(8) : self == .regular ? .custom(14) : .default }
    }
    enum Icons: String, Codable, CaseIterable {
        case soft, solid, round, plain
        var title: LocalizedStringKey {
            switch self {
            case .soft: "Soft"
            case .solid: "Solid"
            case .round: "Round"
            case .plain: "Plain"
            }
        }
    }
    enum Lettering: String, Codable, CaseIterable {
        case standard, rounded, serif
        var title: LocalizedStringKey { self == .standard ? "Standard" : self == .rounded ? "Rounded" : "Serif" }
        var design: Font.Design? { self == .standard ? nil : self == .rounded ? .rounded : .serif }
    }
    enum Backdrop: String, Codable, CaseIterable {
        case standard, tinted, gradient, effect, picture
        var title: LocalizedStringKey {
            switch self {
            case .standard: "Standard"
            case .tinted: "Tinted"
            case .gradient: "Gradient"
            case .effect: "Moving effect"
            case .picture: "Your own"
            }
        }
    }

    private struct Saved: Codable {
        var cards = HomeCard.allCases
        var hidden: Set<HomeCard> = [.calendar, .quickAdd, .accounts, .categories]
        var tabs = Tab.allCases
        var startTab = Tab.home
        var density = Density.regular
        var icons = Icons.soft
        var font = Lettering.standard
        var backdrop = Backdrop.standard
        var wallpaper = Wallpaper()
        var accent = "standard"
        var animates = true
        /// Pages kept at the top of More.
        var pins: [String] = []
        /// Shows every subcategory under its category on a new record.
        var grouped = true
        /// The switches at the top of More.
        var quick = [QuickSetting.hideAmounts, .livePanel, .computer, .darkMode].map(\.rawValue)

        init() {}
        /// Reads each choice by itself, so one that is missing or unknown doesn't lose the others.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            func read<T: Decodable>(_ key: CodingKeys, _ standard: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? standard }
            let names: [String] = read(.cards, []), off: [String] = read(.hidden, []), order: [String] = read(.tabs, [])
            let known = names.compactMap(HomeCard.init)
            let added = HomeCard.allCases.filter { !known.contains($0) }
            hidden = names.isEmpty ? hidden : Set(off.compactMap(HomeCard.init) + added.filter(hidden.contains))
            cards = known + added
            let first = order.compactMap(Tab.init)
            tabs = first + Tab.allCases.filter { !first.contains($0) }
            startTab = read(.startTab, startTab)
            density = read(.density, density)
            icons = read(.icons, icons)
            font = read(.font, font)
            backdrop = read(.backdrop, backdrop)
            wallpaper = read(.wallpaper, wallpaper)
            accent = read(.accent, accent)
            animates = read(.animates, animates)
            pins = read(.pins, pins)
            grouped = read(.grouped, grouped)
            quick = read(.quick, quick)
        }
    }

    private static let key = "layout"
    private var saved: Saved {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(saved), forKey: Self.key) }
    }

    private init() {
        saved = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } ?? Saved()
    }

    var tabs: [Tab] { get { saved.tabs } set { saved.tabs = newValue } }
    var startTab: Tab { get { saved.startTab } set { saved.startTab = newValue } }
    var density: Density { get { saved.density } set { saved.density = newValue } }
    var icons: Icons { get { saved.icons } set { saved.icons = newValue } }
    var font: Lettering { get { saved.font } set { saved.font = newValue } }
    var backdrop: Backdrop { get { saved.backdrop } set { saved.backdrop = newValue } }
    var wallpaper: Wallpaper { get { saved.wallpaper } set { saved.wallpaper = newValue } }
    var accent: String { get { saved.accent } set { saved.accent = newValue } }
    var animates: Bool { get { saved.animates } set { saved.animates = newValue } }

    var groupsCategories: Bool { get { saved.grouped } set { saved.grouped = newValue } }
    var quickSettings: [QuickSetting] { get { saved.quick.compactMap(QuickSetting.init) } set { saved.quick = newValue.map(\.rawValue) } }
    var pins: [MorePage] { get { saved.pins.compactMap(MorePage.init) } set { saved.pins = newValue.map(\.rawValue) } }

    var visibleCards: [HomeCard] { saved.cards.filter { !saved.hidden.contains($0) } }

    func shows(_ card: HomeCard) -> Bool { !saved.hidden.contains(card) }

    func reset() { saved = Saved() }

    // MARK: Colour

    /// Only colours that white text stays readable on.
    static let accents = ["standard", "teal", "green", "orange", "red", "pink", "purple", "indigo", "brown"]
    static func color(_ accent: String) -> Color {
        if let mine = Readability.parts(hex: accent) { return Color(red: mine[0], green: mine[1], blue: mine[2]) }
        return accent == "standard" ? .income : .named(accent)
    }
    var accentColor: Color { Self.color(saved.accent) }

    /// How much white lies on a wallpaper to make a card, in dark and in light. nil for solid cards, as without a wallpaper.
    var wash: (dark: Double, light: Double)? {
        let solid = saved.wallpaper.solid
        return saved.backdrop == .standard || solid >= 0.99 ? nil : (0.05 + 0.18 * solid, 0.42 + 0.45 * solid)
    }

    /// "system", "light" or "dark". A dark picture turns the app dark, unless the user chose one of the two.
    func appearance(_ chosen: String) -> String {
        guard chosen == "system", let picture = WallpaperLibrary.shared.current else { return chosen }
        return picture.mean < 0.42 ? "dark" : chosen
    }

    // MARK: Motion

    /// nil when the user turned animations off here or in the iPhone's own settings.
    var motion: Animation? {
        saved.animates && !UIAccessibility.isReduceMotionEnabled ? .snappy(duration: 0.3) : nil
    }
    func animate(_ change: () -> Void) { withAnimation(motion, change) }
}

/// Buttons give a little when pressed.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.6 : 1)
            .scaleEffect(configuration.isPressed && Layout.shared.motion != nil ? 0.93 : 1)
            .animation(.snappy(duration: configuration.isPressed ? 0.08 : 0.2), value: configuration.isPressed)
    }
}

extension View {
    /// Applies the user's spacing and background to a list.
    func listLook() -> some View {
        // Rows fade under the bars instead of stopping at an edge.
        modifier(ListLook()).scrollEdgeEffectStyle(.soft, for: .all)
    }
}

private struct ListLook: ViewModifier {
    func body(content: Content) -> some View {
        let layout = Layout.shared
        content
            .environment(\.defaultMinListRowHeight, layout.density.rowHeight)
            .listSectionSpacing(layout.density.spacing)
            .contentMargins(.top, 6, for: .scrollContent)
            .scrollContentBackground(layout.backdrop == .standard ? .automatic : .hidden)
            .background { if layout.backdrop != .standard { WallpaperBackground() } }
    }
}

extension Color {
    /// Behind a card. Over a wallpaper it is a thin wash of white, so it takes the wallpaper's own colour instead of being grey.
    @MainActor static var cardFill: Color {
        guard let wash = Layout.shared.wash else { return Color(.secondarySystemGroupedBackground) }
        return Color(uiColor: UIColor { UIColor.white.withAlphaComponent($0.userInterfaceStyle == .dark ? wash.dark : wash.light) })
    }
    /// Behind a small tile inside a card: a little apart from the card, in the wallpaper's own colour.
    @MainActor static var tileFill: Color {
        guard Layout.shared.wash != nil else { return Color(.tertiarySystemFill) }
        return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor.white.withAlphaComponent(0.1) : UIColor.black.withAlphaComponent(0.05) })
    }
    /// Behind the rows of a list. nil is the system's own, which also shows when a row is pressed.
    @MainActor static var cardRow: Color? { Layout.shared.wash == nil ? nil : cardFill }
}

/// What a page stands on: the wallpaper, or the plain grey.
struct PageBackdrop: View {
    var body: some View {
        if Layout.shared.backdrop == .standard { Color(.systemGroupedBackground).ignoresSafeArea() } else { WallpaperBackground() }
    }
}

extension View {
    /// For pages and sheets that are not lists. Lists use `listLook()`.
    func pageBackground() -> some View { background { PageBackdrop() } }
}
