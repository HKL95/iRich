import IRichCore
import SwiftUI

// A strip at the top of the page that turns through the time, prices, rates and the user's own figures, one or two at a time.

/// Something the panel can show.
enum PanelKind: String, CaseIterable, Identifiable {
    case clock, cities, budget, today, month, worth, bill, rates, stocks, weather, news, countdown

    var id: String { rawValue }
    var title: LocalizedStringKey {
        switch self {
        case .clock: "Date and time"
        case .cities: "Time in other cities"
        case .budget: "Budget left"
        case .today: "Spent today"
        case .month: "Spent this month"
        case .worth: "Net worth"
        case .bill: "Next bill"
        case .rates: "Exchange rates"
        case .stocks: "Stock prices"
        case .weather: "Weather"
        case .news: "News"
        case .countdown: "Countdown"
        }
    }
    var icon: String {
        switch self {
        case .clock: "clock"
        case .cities: "globe"
        case .budget: "gauge.with.needle"
        case .today: "cart"
        case .month: "calendar"
        case .worth: "banknote"
        case .bill: "calendar.badge.clock"
        case .rates: "dollarsign.arrow.circlepath"
        case .stocks: "chart.line.uptrend.xyaxis"
        case .weather: "cloud.sun"
        case .news: "newspaper"
        case .countdown: "hourglass"
        }
    }
    var hasOptions: Bool {
        switch self { case .budget, .today, .month, .worth, .bill: false; default: true }
    }
}

/// The panel's settings, kept on this device.
@MainActor @Observable
final class TopPanel {
    static let shared = TopPanel()

    enum Motion: String, Codable, CaseIterable {
        case up, sideways, fade
        var title: LocalizedStringKey { self == .up ? "Roll up" : self == .sideways ? "Slide" : "Fade" }
    }
    enum Look: String, Codable, CaseIterable {
        case plain, tinted, solid
        var title: LocalizedStringKey { self == .plain ? "Plain" : self == .tinted ? "Tinted" : "Solid" }
    }

    private struct Saved: Codable {
        var isOn = true
        var items = [Card(PanelKind.clock.rawValue), Card(PanelKind.budget.rawValue), Card(PanelKind.rates.rawValue, options: ["currencies": "USD"]),
                     Card(PanelKind.stocks.rawValue, options: ["symbols": "^STI\n^GSPC"])]
        /// 0 changes only when touched.
        var seconds = 5
        var motion = Motion.up
        var look = Look.plain
        var stays = false

        init() {}
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            func read<T: Decodable>(_ key: CodingKeys, _ standard: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? standard }
            isOn = read(.isOn, isOn); items = read(.items, items); seconds = read(.seconds, seconds); motion = read(.motion, motion); look = read(.look, look); stays = read(.stays, stays)
        }
    }

    private static let key = "topPanel"
    private var saved: Saved { didSet { UserDefaults.standard.set(try? JSONEncoder().encode(saved), forKey: Self.key) } }
    private init() { saved = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } ?? Saved() }

    var isOn: Bool { get { saved.isOn } set { saved.isOn = newValue } }
    var items: [Card] { get { saved.items } set { saved.items = newValue } }
    var seconds: Int { get { saved.seconds } set { saved.seconds = newValue } }
    var motion: Motion { get { saved.motion } set { saved.motion = newValue } }
    var look: Look { get { saved.look } set { saved.look = newValue } }
    /// Off, the panel scrolls away with the page it is on.
    var stays: Bool { get { saved.stays } set { saved.stays = newValue } }
    /// The slide on show, the same on every page. Not saved.
    var place = 0
    var isCustomising = false
    func reset() { saved = Saved() }

    func binding(_ item: Card) -> Binding<Card> {
        Binding(get: { self.items.first { $0.id == item.id } ?? item }, set: { new in if let i = self.items.firstIndex(where: { $0.id == item.id }) { self.items[i] = new } })
    }
}

private extension Card {
    var panelKind: PanelKind? { PanelKind(rawValue: kind) }
}

// MARK: What is on the panel now

/// One turn of the panel: an item, and which of its cities, symbols, currencies or headlines.
private struct PanelSlide: Identifiable {
    var item: Card
    var kind: PanelKind
    var value = ""
    var news: Headline?
    var bill: Upcoming?
    var id: String { "\(item.id) \(value)" }
}

@MainActor
private func panelSlides(_ db: Database) -> [PanelSlide] {
    let live = LiveCenter.shared, base = db.settings.baseCurrency
    let slides = TopPanel.shared.items.flatMap { item -> [PanelSlide] in
        guard let kind = item.panelKind else { return [] }
        // Anything without an answer yet is left out, so the panel never turns to an empty line.
        switch kind {
        case .clock, .today, .month, .worth, .countdown: return [PanelSlide(item: item, kind: kind)]
        case .cities: return item.list("zones", Card.usualZones).filter { TimeZone(identifier: $0) != nil }.map { PanelSlide(item: item, kind: kind, value: $0) }
        case .budget: return db.budgets.contains { $0.ledgerID == db.settings.defaultLedgerID && $0.categoryID == nil && $0.period == .month } ? [PanelSlide(item: item, kind: kind)] : []
        case .bill:
            let next = db.upcoming(until: Date().addingTimeInterval(45 * 86400)).first { $0.kind != .income }
            return next.map { [PanelSlide(item: item, kind: kind, value: $0.id, bill: $0)] } ?? []
        case .rates: return item.pairs(base).filter { live.rate($0.from, $0.to, .day) != nil }.map { PanelSlide(item: item, kind: kind, value: $0.id) }
        case .stocks: return item.symbols.filter { live.quote($0, .day) != nil }.map { PanelSlide(item: item, kind: kind, value: $0) }
        case .weather: return live.weather(item.town) == nil ? [] : [PanelSlide(item: item, kind: kind)]
        case .news: return (live.news(item.topic) ?? []).prefix(item.number("count", 3)).map { PanelSlide(item: item, kind: kind, value: $0.link.absoluteString, news: $0) }
        }
    }
    return slides.isEmpty ? [PanelSlide(item: Card(PanelKind.clock.rawValue), kind: .clock)] : slides
}

// MARK: The panel

/// The panel as the first row of a page's List, where it scrolls with everything else.
struct PanelRow: View {
    var body: some View {
        let panel = TopPanel.shared
        if panel.isOn, !panel.stays {
            Section { PanelStrip(customise: { panel.isCustomising = true }).listRowInsets(EdgeInsets()).listRowBackground(Color.clear) }
        }
    }
}

extension View {
    /// Holds the panel under the page's title, when the user wants it to stay. It floats as glass, and the page scrolls on behind it.
    func panelBar() -> some View { modifier(PanelBar()) }

    /// The panel's settings, opened from the panel itself. Goes above the pages, so they don't close them when the panel moves.
    func panelSettings() -> some View { modifier(PanelSettings()) }
}

private struct PanelBar: ViewModifier {
    func body(content: Content) -> some View {
        let panel = TopPanel.shared
        content.safeAreaBar(edge: .top) {
            if panel.isOn, panel.stays { PanelStrip(isFloating: true, customise: { panel.isCustomising = true }).padding(.horizontal, 16).padding(.bottom, 4) }
        }
    }
}

private struct PanelSettings: ViewModifier {
    func body(content: Content) -> some View {
        @Bindable var panel = TopPanel.shared
        content.sheet(isPresented: $panel.isCustomising) {
            NavigationStack {
                PanelView().navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { panel.isCustomising = false } } }
            }
        }
    }
}

private struct PanelStrip: View {
    @Environment(Store.self) private var store
    var isFloating = false
    /// nil in the settings, where the panel is only an example.
    var customise: (() -> Void)?
    @State private var isForward = true
    @State private var isHeld = false
    /// What each slide needs as half of a pair, and what the strip has.
    @State private var widths: [String: CGFloat] = [:]
    @State private var room: CGFloat = 0

    var body: some View {
        let panel = TopPanel.shared, place = panel.place, slides = panelSlides(store.db), pages = pages(slides), now = ((place % pages.count) + pages.count) % pages.count, page = pages[now]
        ZStack {
            PageFace(slides: page)
                .id(page.map(\.id).joined(separator: " "))
                .transition(change(panel.motion))
        }
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { room = $0 }
        .background {
            ZStack {
                ForEach(slides) { slide in
                    SlideTile(slide: slide).fixedSize().onGeometryChange(for: CGFloat.self) { $0.size.width } action: { widths[slide.id] = $0 }
                }
            }
            .hidden()
        }
        .font(.footnote.weight(.medium))
        .foregroundStyle(panel.look == .solid ? Color.white : Color.primary)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, minHeight: 40)
        .background {
            switch panel.look {
            case .plain: Color.clear
            case .tinted: Capsule().fill(Layout.shared.accentColor.opacity(0.14))
            case .solid: Capsule().fill(Layout.shared.accentColor)
            }
        }
        .clipShape(Capsule())
        .modifier(Glass(isOn: isFloating && panel.look != .solid))
        .contentShape(Rectangle())
        .onTapGesture { turn(1) }
        .gesture(DragGesture(minimumDistance: 16).onEnded { drag in
            guard abs(drag.translation.width) > abs(drag.translation.height) else { return }
            turn(drag.translation.width < 0 ? 1 : -1)
        })
        .modifier(PanelMenu(slides: page, customise: customise, isHeld: $isHeld))
        .padding(.horizontal, 12)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Shows the next one")
        .accessibilityIdentifier("live-panel")
        // Starts again after each turn, so a slide the user turned to stays its full time.
        .task(id: "\(place) \(panel.seconds) \(pages.count) \(isHeld)") {
            guard !isHeld, panel.seconds > 0, pages.count > 1 else { return }
            try? await Task.sleep(for: .seconds(panel.seconds))
            if !Task.isCancelled { turn(1) }
        }
        .task(id: "\(panel.items) \(store.db.settings.baseCurrency)") { await load(panel.items) }
    }

    /// Neighbours share the strip when each fits in half of it. A wide one, such as a headline, has it to itself.
    private func pages(_ slides: [PanelSlide]) -> [[PanelSlide]] {
        let half = (room - PageFace.gap) / 2
        func fits(_ slide: PanelSlide) -> Bool { widths[slide.id].map { $0 <= half } ?? false }
        var pages: [[PanelSlide]] = []
        for slide in slides {
            if let last = pages.last, last.count == 1, fits(last[0]), fits(slide) { pages[pages.count - 1].append(slide) } else { pages.append([slide]) }
        }
        return pages
    }

    private func turn(_ step: Int) {
        isHeld = false
        isForward = step > 0
        withAnimation(Layout.shared.motion == nil ? nil : .smooth(duration: 0.45)) { TopPanel.shared.place += step }
    }

    /// The old one is gone before the new one shows, so two lines of text never lie over each other.
    private func change(_ motion: TopPanel.Motion) -> AnyTransition {
        guard Layout.shared.motion != nil else { return .identity }
        let edges: (in: Edge, out: Edge)? = switch motion {
        case .up: isForward ? (.bottom, .top) : (.top, .bottom)
        case .sideways: isForward ? (.trailing, .leading) : (.leading, .trailing)
        case .fade: nil
        }
        let arrive = edges.map { AnyTransition.move(edge: $0.in).combined(with: .opacity) } ?? .opacity
        let leave = edges.map { AnyTransition.move(edge: $0.out).combined(with: .opacity) } ?? .opacity
        return .asymmetric(insertion: arrive.animation(.smooth(duration: 0.3).delay(0.15)), removal: leave.animation(.easeOut(duration: 0.15)))
    }

    /// Each source is asked again only when its last answer is old enough.
    private func load(_ items: [Card]) async {
        let live = LiveCenter.shared, base = store.db.settings.baseCurrency
        // Waits until typing a topic pauses.
        try? await Task.sleep(for: .milliseconds(500))
        while !Task.isCancelled {
            for item in items {
                switch item.panelKind {
                case .rates: await live.load(item.pairs(base), .day)
                case .stocks: await live.loadQuotes(item.symbols, .day)
                case .weather: await live.loadWeather(item.town)
                case .news: await live.loadNews(item.topic)
                default: break
                }
            }
            try? await Task.sleep(for: .seconds(60))
        }
    }
}

/// What the strip shows at once: one slide on a line, or two next to each other.
private struct PageFace: View {
    static let gap: CGFloat = 17
    var slides: [PanelSlide]

    var body: some View {
        if slides.count == 1 { SlideFace(slide: slides[0]).frame(maxWidth: .infinity) } else {
            HStack(spacing: (Self.gap - 1) / 2) {
                SlideTile(slide: slides[0]).frame(maxWidth: .infinity)
                Rectangle().frame(width: 1, height: 26).opacity(0.15)
                SlideTile(slide: slides[1]).frame(maxWidth: .infinity)
            }
        }
    }
}

/// One slide as half of a pair: what it is, with its figure under it.
private struct SlideTile: View {
    @Environment(Store.self) private var store
    var slide: PanelSlide

    var body: some View {
        VStack(spacing: 1) {
            HStack(spacing: 4) { title }.font(.caption2).opacity(0.65)
            HStack(spacing: 4) { figure }.fontWeight(.semibold).monospacedDigit()
        }
        .lineLimit(1).minimumScaleFactor(0.85)
    }

    @ViewBuilder private var title: some View {
        let base = store.db.settings.baseCurrency
        switch slide.kind {
        case .clock: minutes { Text($0.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))) }
        case .cities:
            if let zone = TimeZone(identifier: slide.value) {
                Text(verbatim: zone.city)
                minutes { date in
                    let shift = Clock.dayShift(zone, from: .current, at: date)
                    if shift != 0 { Text(shift > 0 ? "Tomorrow" : "Yesterday") }
                }
            }
        case .budget: if isOverBudget { Text("Over budget") } else { Text("Budget left") }
        case .today: Text("Spent today")
        case .month: Text("Spent this month")
        case .worth: Text("Net worth")
        case .bill: if let bill = slide.bill { Text(verbatim: bill.name); DaysText(date: bill.date) }
        case .rates: if let pair = RatePair(slide.value, base: base) { Text(verbatim: "1 \(pair.from) =") }
        case .stocks: if let quote = LiveCenter.shared.quote(slide.value, .day) { Text(verbatim: quote.name) }
        case .weather: Text(verbatim: slide.item.town.name)
        case .news: Text("News")
        case .countdown:
            if slide.item.name.isEmpty { Text(slide.item.day.formatted(.dateTime.day().month(.wide))) } else { Text(verbatim: slide.item.name) }
        }
    }

    @ViewBuilder private var figure: some View {
        let db = store.db, base = db.settings.baseCurrency, live = LiveCenter.shared, isSolid = TopPanel.shared.look == .solid
        switch slide.kind {
        case .clock:
            let showsSeconds = slide.item.flag("seconds")
            TimelineView(.periodic(from: Calendar.current.startOfDay(for: Date()), by: showsSeconds ? 1 : 60)) { line in
                Text(line.date.formatted(showsSeconds ? .dateTime.hour().minute().second() : .dateTime.hour().minute()))
            }
        case .cities: if let zone = TimeZone(identifier: slide.value) { minutes { Text(verbatim: zone.time($0)) } }
        case .budget: if let status = db.monthBudget(db.periods.interval(.month, containing: Date())) { MoneyText(abs(status.remaining), base) }
        case .today: MoneyText(spent(.day), base)
        case .month: MoneyText(spent(.month), base)
        case .worth: MoneyText(db.netWorth().total, base)
        case .bill: if let bill = slide.bill { MoneyText(bill.amount, bill.currency) }
        case .rates:
            if let pair = RatePair(slide.value, base: base), let quote = live.rate(pair.from, pair.to, .day) {
                Text(verbatim: "\(quote.priceText) \(pair.to)")
                if let share = quote.share { ShareText(share: share, isPlain: isSolid) }
            }
        case .stocks:
            if let quote = live.quote(slide.value, .day) {
                Text(verbatim: quote.priceText)
                if let share = quote.share { ShareText(share: share, isPlain: isSolid) }
            }
        case .weather:
            if let weather = live.weather(slide.item.town) {
                if isSolid { Image(systemName: Weather.icon(weather.code, isDay: weather.isDay)) } else { WeatherIcon(code: weather.code, isDay: weather.isDay) }
                Text(verbatim: degrees(weather.now)); Text(verbatim: Weather.words(weather.code)).fontWeight(.regular).opacity(0.65)
            }
        case .news: Text(verbatim: slide.news?.title ?? "")
        case .countdown: DaysText(date: slide.item.day)
        }
    }

    private var isOverBudget: Bool { store.db.monthBudget(store.db.periods.interval(.month, containing: Date())).map { $0.remaining < 0 } ?? false }

    private func minutes<Content: View>(@ViewBuilder _ content: @escaping (Date) -> Content) -> some View {
        TimelineView(.periodic(from: Calendar.current.startOfDay(for: Date()), by: 60)) { content($0.date) }
    }

    private func spent(_ period: PeriodUnit) -> Decimal { store.db.totals(ledgerID: store.db.settings.defaultLedgerID, in: store.db.periods.interval(period, containing: Date())).expense }
}

private extension TimeZone {
    func time(_ date: Date) -> String {
        var style = Date.FormatStyle.dateTime.hour().minute()
        style.timeZone = self
        return date.formatted(style)
    }
}

/// The line for one slide.
private struct SlideFace: View {
    @Environment(Store.self) private var store
    var slide: PanelSlide

    var body: some View {
        let db = store.db, base = db.settings.baseCurrency, live = LiveCenter.shared, isSolid = TopPanel.shared.look == .solid
        HStack(spacing: 6) {
            switch slide.kind {
            case .clock:
                let showsSeconds = slide.item.flag("seconds")
                TimelineView(.periodic(from: Calendar.current.startOfDay(for: Date()), by: showsSeconds ? 1 : 60)) { line in
                    HStack(spacing: 8) {
                        Text(line.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
                        Text(line.date.formatted(showsSeconds ? .dateTime.hour().minute().second() : .dateTime.hour().minute())).fontWeight(.semibold)
                    }
                    .monospacedDigit()
                }
            case .cities:
                if let zone = TimeZone(identifier: slide.value) {
                    icon
                    Text(verbatim: zone.city)
                    TimelineView(.periodic(from: Calendar.current.startOfDay(for: Date()), by: 60)) { line in
                        HStack(spacing: 6) {
                            Text(verbatim: zone.time(line.date)).fontWeight(.semibold).monospacedDigit()
                            let shift = Clock.dayShift(zone, from: .current, at: line.date)
                            if shift != 0 { Text(shift > 0 ? "Tomorrow" : "Yesterday").opacity(0.65) }
                        }
                    }
                }
            case .budget:
                if let status = db.monthBudget(db.periods.interval(.month, containing: Date())) {
                    icon
                    if status.remaining < 0 { Text("Over budget"); MoneyText(-status.remaining, base).fontWeight(.semibold) } else {
                        Text("Budget left"); MoneyText(status.remaining, base).fontWeight(.semibold)
                        if let day = status.perDay() { HStack(spacing: 3) { MoneyText(day, base); Text("a day") }.opacity(0.65) }
                    }
                }
            case .today: icon; Text("Spent today"); MoneyText(spent(db.periods.interval(.day, containing: Date())), base).fontWeight(.semibold)
            case .month: icon; Text("Spent this month"); MoneyText(spent(db.periods.interval(.month, containing: Date())), base).fontWeight(.semibold)
            case .worth: icon; Text("Net worth"); MoneyText(db.netWorth().total, base).fontWeight(.semibold)
            case .bill:
                if let bill = slide.bill { icon; Text(verbatim: bill.name); MoneyText(bill.amount, bill.currency).fontWeight(.semibold); DaysText(date: bill.date).opacity(0.65) }
            case .rates:
                if let pair = RatePair(slide.value, base: base), let quote = live.rate(pair.from, pair.to, .day) {
                    Text(verbatim: "1 \(pair.from) ="); Text(verbatim: "\(quote.priceText) \(pair.to)").fontWeight(.semibold).monospacedDigit()
                    if let share = quote.share { ShareText(share: share, isPlain: isSolid) }
                }
            case .stocks:
                if let quote = live.quote(slide.value, .day) {
                    Text(verbatim: quote.name); Text(verbatim: quote.priceText).fontWeight(.semibold).monospacedDigit().layoutPriority(1)
                    if let share = quote.share { ShareText(share: share, isPlain: isSolid).layoutPriority(1) }
                }
            case .weather:
                if let weather = live.weather(slide.item.town) {
                    if isSolid { Image(systemName: Weather.icon(weather.code, isDay: weather.isDay)) } else { WeatherIcon(code: weather.code, isDay: weather.isDay) }
                    Text(verbatim: slide.item.town.name); Text(verbatim: degrees(weather.now)).fontWeight(.semibold); Text(verbatim: Weather.words(weather.code)).opacity(0.65)
                }
            case .news: icon; Text(verbatim: slide.news?.title ?? "").truncationMode(.tail)
            case .countdown:
                icon
                if slide.item.name.isEmpty { Text(slide.item.day.formatted(.dateTime.day().month(.wide))) } else { Text(verbatim: slide.item.name) }
                DaysText(date: slide.item.day).fontWeight(.semibold)
            }
        }
        .lineLimit(1).minimumScaleFactor(0.85)
    }

    private var icon: some View { Image(systemName: slide.kind.icon).font(.caption).opacity(0.65).accessibilityHidden(true) }

    private func spent(_ interval: DateInterval) -> Decimal { store.db.totals(ledgerID: store.db.settings.defaultLedgerID, in: interval).expense }
}

/// What is behind a floating panel shows through, as it does behind the system's own bars.
private struct Glass: ViewModifier {
    var isOn: Bool
    func body(content: Content) -> some View {
        if isOn { content.glassEffect(.regular.interactive(), in: .capsule) } else { content }
    }
}

/// The panel's options. It holds the slide still while they are open, because a turn redraws the menu and can swallow the choice.
private struct PanelMenu: ViewModifier {
    @Environment(Store.self) private var store
    @Environment(\.openURL) private var openURL
    var slides: [PanelSlide]
    var customise: (() -> Void)?
    @Binding var isHeld: Bool

    func body(content: Content) -> some View {
        if let customise {
            content.contextMenu {
                if let news = slides.lazy.compactMap(\.news).first { Button("Read the story", systemImage: "safari") { openURL(news.link) } }
                Button("Customise the panel", systemImage: "slider.horizontal.3") { isHeld = false; customise() }
                Button("Hide the panel", systemImage: "eye.slash") {
                    Layout.shared.animate { TopPanel.shared.isOn = false }
                    store.notice = String(localized: "The panel is hidden. You can turn it on again under More, Live panel.")
                }
            } preview: {
                PageFace(slides: slides).font(.footnote.weight(.medium)).padding(16).frame(minWidth: slides.count > 1 ? 320 : nil).environment(store)
                    .onAppear { isHeld = true }
                    .onDisappear { isHeld = false }
            }
        } else { content }
    }
}

// MARK: Settings page

struct PanelView: View {
    @Environment(Store.self) private var store
    var body: some View {
        @Bindable var panel = TopPanel.shared
        List {
            Section {
                Toggle("Show the panel", isOn: $panel.isOn.animation(Layout.shared.motion)).accessibilityIdentifier("panel-on")
                PanelStrip().listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            } footer: { Text("Tap the panel for the next one, or swipe it either way. Touch and hold it for its options. Two are shown side by side when both fit.") }
            Section {
                ForEach(panel.items) { item in
                    if let kind = item.panelKind { row(item, kind) }
                }
                .onMove { panel.items.move(fromOffsets: $0, toOffset: $1) }
                NavigationLink { PanelKinds() } label: { Label("Add", systemImage: "plus") }
                    .accessibilityIdentifier("panel-add")
            } header: { Text("What it shows") } footer: { Text("Touch and hold a row, then drag it to change the order.") }
            Section("How it moves") {
                Picker("Next one after", selection: $panel.seconds) {
                    ForEach([3, 5, 8, 15, 30], id: \.self) { Text("\($0) seconds").tag($0) }
                    Text("Only when tapped").tag(0)
                }
                Picker("Movement", selection: $panel.motion) { ForEach(TopPanel.Motion.allCases, id: \.self) { Text($0.title).tag($0) } }
                Picker("While scrolling", selection: $panel.stays.animation(Layout.shared.motion)) { Text("Moves with the page").tag(false); Text("Stays at the top").tag(true) }
                    .accessibilityIdentifier("panel-stays")
                Picker("Look", selection: $panel.look) { ForEach(TopPanel.Look.allCases, id: \.self) { Text($0.title).tag($0) } }
            }
            Section { Button("Back to the standard panel", role: .destructive) { Layout.shared.animate { panel.reset() } } } footer: {
                Text("Prices and rates come from Yahoo Finance, headlines from Google News and the weather from Open-Meteo.com. They only see which symbols, currencies, topic and town you chose, never your amounts.")
            }
        }
        .listLook()
        .navigationTitle("Live panel")
    }

    private func row(_ item: Card, _ kind: PanelKind) -> some View {
        HStack(spacing: 12) {
            Button("Remove", systemImage: "minus.circle.fill") { Layout.shared.animate { TopPanel.shared.items.removeAll { $0.id == item.id } } }
                .labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.red)
            if kind.hasOptions {
                NavigationLink { PanelItemView(item: TopPanel.shared.binding(item), kind: kind) } label: { label(item, kind) }.accessibilityIdentifier("panel-\(kind.rawValue)")
            } else { label(item, kind) }
        }
    }

    private func label(_ item: Card, _ kind: PanelKind) -> some View {
        HStack(spacing: 10) {
            Image(systemName: kind.icon).foregroundStyle(.tint).frame(width: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(kind.title)
                if let detail = detail(item, kind) { Text(verbatim: detail).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
        }
    }

    private func detail(_ item: Card, _ kind: PanelKind) -> String? {
        switch kind {
        case .cities: item.list("zones", Card.usualZones).compactMap { TimeZone(identifier: $0)?.city }.joined(separator: ", ")
        case .rates: item.pairs(store.db.settings.baseCurrency).map { "\($0.from) → \($0.to)" }.joined(separator: ", ")
        case .stocks: item.symbols.joined(separator: ", ")
        case .weather: item.town.name
        case .news: item.topic.isEmpty ? String(localized: "Top stories") : item.topic
        case .countdown: item.name.isEmpty ? item.day.formatted(date: .abbreviated, time: .omitted) : item.name
        default: nil
        }
    }
}

/// Everything the panel can show. Each tap adds one.
private struct PanelKinds: View {
    var body: some View {
        let panel = TopPanel.shared
        List(PanelKind.allCases) { kind in
            let count = panel.items.filter { $0.kind == kind.rawValue }.count
            Button { Layout.shared.animate { panel.items.append(Card(kind.rawValue)) } } label: {
                HStack(spacing: 12) {
                    Image(systemName: kind.icon).foregroundStyle(.tint).frame(width: 26)
                    Text(kind.title).foregroundStyle(Color.primary)
                    Spacer()
                    if count > 0 { Image(systemName: "checkmark").foregroundStyle(.secondary).accessibilityLabel("On the panel") }
                    Image(systemName: "plus.circle.fill").font(.title3).foregroundStyle(.green).accessibilityHidden(true)
                }
            }
            .accessibilityIdentifier("panel-add-\(kind.rawValue)")
        }
        .listLook()
        .sensoryFeedback(.success, trigger: panel.items.count)
        .navigationTitle("Add to the panel")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct PanelItemView: View {
    @Binding var item: Card
    var kind: PanelKind

    var body: some View {
        List {
            switch kind {
            case .clock: Section { Toggle("Show seconds", isOn: $item.flag("seconds")) }
            case .cities:
                ChosenRows(title: "Cities", items: $item.list("zones", Card.usualZones), name: { TimeZone(identifier: $0)?.city ?? $0 }) { ZonePicker(chosen: $item.list("zones", Card.usualZones)) }
            case .rates:
                PairRows(items: $item.list("currencies", Card.usualCurrencies))
            case .stocks:
                ChosenRows(title: "Following", items: $item.list("symbols", Card.usualSymbols), name: { LiveCenter.shared.fullName($0) }) { SymbolPicker(chosen: $item.list("symbols", Card.usualSymbols)) }
            case .weather: Section { NavigationLink { TownPicker(town: $item.town) } label: { LabeledContent("Town", value: item.town.name) } }
            case .news:
                Section("Topic") { TextField("Top stories", text: $item.text("topic")).autocorrectionDisabled().submitLabel(.done) }
                Section { Picker("Headlines", selection: $item.number("count", 3)) { ForEach([1, 3, 5, 10], id: \.self) { Text(verbatim: "\($0)").tag($0) } } }
            case .countdown:
                Section { TextField("Name", text: $item.name); DatePicker("Date", selection: $item.day, displayedComponents: .date) }
            default: EmptyView()
            }
        }
        .listLook()
        .navigationTitle(kind.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
