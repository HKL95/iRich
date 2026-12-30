import IRichCore
import SwiftUI
import UIKit

// Arranging cards as on the Home Screen: hold any card, then drag cards to move them, or pull a bottom corner to resize one.
// The gestures sit on the page's own scroll view, so a hold that starts the mode can go straight on into a drag.

/// The signs of all cards, in one place: a symbol people know, on a colour of its own.
enum CardLook {
    private static let looks: [String: (icon: String, color: String)] = [
        "page.summary": ("wallet.bifold", "blue"), "page.budget": ("target", "red"), "page.trend": ("chart.bar", "orange"),
        "page.calendar": ("calendar", "red"), "page.templates": ("bolt", "yellow"), "page.accounts": ("building.columns", "blue"),
        "page.categories": ("cart", "orange"), "claims.pending": ("person.badge.clock", "orange"),
        "stats.breakdown": ("chart.pie", "orange"), "stats.number": ("number.square", "purple"),
        "stats.bars": ("chart.bar", "blue"), "stats.pace": ("gauge.with.needle", "orange"), "stats.balance": ("chart.line.uptrend.xyaxis.circle", "teal"),
        "stats.steps": ("stairs", "indigo"), "stats.flow": ("arrow.triangle.branch", "purple"), "stats.shape": ("pentagon", "pink"),
        "stats.map": ("square.grid.2x2", "brown"), "stats.days": ("calendar", "red"), "stats.heat": ("flame", "orange"),
        "stats.years": ("clock.arrow.2.circlepath", "teal"), "stats.rhythm": ("clock", "indigo"), "stats.trend": ("square.stack.3d.up", "green"),
        "stats.changes": ("arrow.up.arrow.down.circle", "pink"), "stats.kept": ("leaf", "green"), "stats.sizes": ("bag", "purple"),
        "stats.largest": ("trophy", "yellow"), "stats.budgets": ("target", "red"),
        "assets.worth": ("crown", "yellow"), "assets.parts": ("chart.pie", "blue"), "assets.history": ("chart.bar", "green"),
        "assets.balances": ("list.bullet.rectangle", "indigo"), "assets.gains": ("plus.forwardslash.minus", "teal"), "assets.flow": ("arrow.left.arrow.right.circle", "purple"),
        "assets.balance": ("scalemass", "brown"), "assets.changes": ("arrow.up.arrow.down.circle", "pink"), "assets.limits": ("gauge.with.dots.needle.50percent", "orange"),
        "assets.cards": ("creditcard", "red"), "assets.debts": ("person.2", "teal"), "assets.account": ("building.columns", "blue"),
        "live.clock": ("clock", "indigo"), "live.stocks": ("chart.line.uptrend.xyaxis.circle", "green"), "live.news": ("newspaper", "red"),
        "live.weather": ("cloud.sun", "teal"), "live.rates": ("dollarsign.arrow.circlepath", "green"), "live.storage": ("internaldrive", "gray"),
        "live.countdown": ("hourglass", "orange"), "live.rate": ("chart.line.uptrend.xyaxis", "teal"), "live.stock": ("chart.xyaxis.line", "green"),
        "live.compare": ("globe", "blue"),
    ]

    @MainActor static func of(_ kind: CardKind) -> (icon: String, color: String) {
        looks[kind.id] ?? (kind.icon, kind.group == .spending ? "orange" : kind.group == .assets ? "blue" : "teal")
    }
}

// MARK: The page while arranging

/// Every card as a tile that can be moved, resized or removed.
struct ArrangedCards: View {
    var board: CardBoard

    var body: some View {
        let cards = board.shown, places = Dictionary(uniqueKeysWithValues: cards.enumerated().map { ($1.id, $0) })
        CardFlow(rows: CardRow.all(cards).map { $0.columns.map { $0.compactMap { places[$0.id] } } }) {
            ForEach(cards) { card in if let kind = CardCatalog.kind(card.kind) { ArrangedCard(board: board, kind: kind, card: card).layoutValue(key: HalfWidth.self, value: card.isHalf) } }
        }
        .background(CardSpot(board: board, card: nil))
        .overlay(alignment: .topLeading) { LiftedCard(board: board) }
        .buttonStyle(.borderless)
        // The list cuts off what is outside its rows, so the cards draw in to leave room for the minus signs.
        .padding(.top, 12).padding(.bottom, 8).padding(.horizontal, 8)
    }
}

private struct ArrangedCard: View {
    var board: CardBoard
    var kind: CardKind
    var card: Card

    var body: some View {
        let isLifted = board.lifted == card.id
        CardPortrait(kind: kind, card: card)
            .opacity(isLifted ? 0.25 : 1)
            .overlay { Color.clear.contentShape(Rectangle()).onTapGesture { board.editing = card } }
            .overlay(alignment: .bottomTrailing) { if kind.sizes.count > 1 { CardCorner(color: kind.isHero(card) ? .white : Layout.shared.accentColor).accessibilityElement().accessibilityLabel("Resize").accessibilityIdentifier("resize-\(kind.id)").padding(kind.isHero(card) ? 5 : 0) } }
            .background(CardSpot(board: board, card: card.id))
            .overlay(alignment: .topLeading) { StretchFrame(board: board, card: card.id) }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("arranged-\(kind.id)")
            .overlay(alignment: .topLeading) {
                Button { board.remove(card) } label: {
                    Image(systemName: "minus.circle.fill").font(.title2).symbolRenderingMode(.palette).foregroundStyle(.white, Color(.systemGray))
                        .frame(width: 40, height: 40).contentShape(Rectangle())
                }
                .accessibilityLabel("Remove")
                .accessibilityIdentifier("take-\(kind.id)")
                .offset(x: -12, y: -12)
            }
            .modifier(Wiggle(size: card.isHalf ? 1 : 0.35))
    }
}

/// The handle in the bottom corner.
private struct CardCorner: View {
    var color: Color
    var body: some View {
        Path { path in
            path.addArc(center: CGPoint(x: 18, y: 18), radius: 18, startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        }
        .stroke(color, style: StrokeStyle(lineWidth: 5, lineCap: .round))
        .frame(width: 38, height: 38)
        .contentShape(Rectangle())
    }
}

/// Follows the finger while a corner is pulled. The card itself goes from one size to the next.
private struct StretchFrame: View {
    var board: CardBoard
    var card: UUID
    var body: some View {
        if board.stretched == card {
            RoundedRectangle(cornerRadius: 26).strokeBorder(Layout.shared.accentColor, lineWidth: 2)
                .frame(width: max(board.stretch.width, 60), height: max(board.stretch.height, 40))
                .allowsHitTesting(false)
        }
    }
}

/// The card in the user's hand. Only this view is drawn again as the finger moves.
private struct LiftedCard: View {
    var board: CardBoard
    var body: some View {
        if let id = board.lifted, let card = board.shown.first(where: { $0.id == id }), let kind = CardCatalog.kind(card.kind) {
            let size = board.hands.size(of: id)
            CardPortrait(kind: kind, card: card)
                .frame(width: size.width, height: size.height)
                .shadow(color: .black.opacity(0.25), radius: 16, y: 8)
                .scaleEffect(1.03)
                .position(board.finger)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/// The small tilt back and forth that says cards can be moved.
private struct Wiggle: ViewModifier {
    /// The app's tests pass this, because they wait for all movement to end.
    private static let isStill = ProcessInfo.processInfo.arguments.contains("-still")
    var size: Double
    @State private var tilts = false

    func body(content: Content) -> some View {
        if Self.isStill || Layout.shared.motion == nil { content } else {
            content
                .animation(.easeInOut(duration: 0.14).repeatForever(autoreverses: true)) { $0.rotationEffect(.degrees(tilts ? size : -size)) }
                .onAppear { tilts = true }
        }
    }
}

/// Places the cards in rows of one across, or two columns, and lets them glide to their new places.
private struct CardFlow: SwiftUI.Layout {
    /// Rows of columns of the cards' positions in the list.
    var rows: [[[Int]]]
    var gap: CGFloat = 14

    private func frames(_ width: CGFloat, _ subviews: Subviews) -> (frames: [Int: CGRect], height: CGFloat) {
        var frames: [Int: CGRect] = [:], y: CGFloat = 0
        let half = max(0, (width - gap) / 2)
        for row in rows {
            let columns = row.map { $0.filter { $0 < subviews.count } }
            guard let first = columns.first?.first else { continue }
            let isWide = columns.count == 1 && !subviews[first][HalfWidth.self], across = isWide ? width : half
            let heights = columns.map { $0.map { subviews[$0].sizeThatFits(ProposedViewSize(width: across, height: nil)).height } }
            let tallest = heights.map { $0.reduce(0, +) + gap * CGFloat(max(0, $0.count - 1)) }.max() ?? 0
            for (c, column) in columns.enumerated() {
                // The cards of the shorter column share the space that is left.
                let own = heights[c].reduce(0, +) + gap * CGFloat(max(0, column.count - 1)), extra = (tallest - own) / CGFloat(max(1, column.count))
                var top = y
                for (i, place) in column.enumerated() {
                    frames[place] = CGRect(x: c == 0 ? 0 : half + gap, y: top, width: across, height: heights[c][i] + extra)
                    top += heights[c][i] + extra + gap
                }
            }
            y += tallest + gap
        }
        return (frames, max(0, y - gap))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions(by: CGSize(width: 360, height: 0)).width
        return CGSize(width: width, height: frames(width, subviews).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let found = frames(bounds.width, subviews).frames
        for i in subviews.indices {
            guard let frame = found[i] else { continue }
            subviews[i].place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }
}

private struct HalfWidth: LayoutValueKey { static let defaultValue = false }

// MARK: Touches

/// Marks where a card is on the screen, or the whole group of cards when `card` is nil.
struct CardSpot: UIViewRepresentable {
    var board: CardBoard
    var card: UUID?

    func makeUIView(context: Context) -> CardSpotView {
        let view = CardSpotView()
        view.isUserInteractionEnabled = false
        view.board = board
        view.card = card
        return view
    }
    func updateUIView(_ view: CardSpotView, context: Context) { view.card = card }
}

final class CardSpotView: UIView {
    weak var board: CardBoard?
    var card: UUID?
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { board?.hands.meet(self) }
    }

    /// False for rows the list keeps aside for later.
    var isOnScreen: Bool {
        guard window != nil else { return false }
        var view: UIView? = self
        while let now = view { if now.isHidden || now.alpha < 0.01 { return false }; view = now.superview }
        return true
    }
}

/// Holds, drags and pulls on one page's cards.
@MainActor
final class CardHands: NSObject, UIGestureRecognizerDelegate {
    private weak var board: CardBoard?
    private let spots = NSHashTable<CardSpotView>.weakObjects()
    private weak var scroll: UIScrollView?
    private var hold: UILongPressGestureRecognizer!
    private var pull: UIPanGestureRecognizer!
    private var link: CADisplayLink?
    /// Where the card was taken, as a share of its size.
    private var grip = CGPoint(x: 0.5, y: 0.5)
    private var start = CGPoint.zero
    private var startSize = CGSize.zero
    private var startKind = CardSize.medium
    /// The card that last made room. It doesn't do so again until the finger has left it.
    private var passed: UUID?
    private var rest = Date.distantPast

    init(_ board: CardBoard) {
        self.board = board
        super.init()
        hold = UILongPressGestureRecognizer(target: self, action: #selector(held))
        pull = UIPanGestureRecognizer(target: self, action: #selector(pulled))
        hold.minimumPressDuration = 0.45
        pull.maximumNumberOfTouches = 1
        hold.delegate = self
        pull.delegate = self
    }

    func meet(_ spot: CardSpotView) {
        spots.add(spot)
        var view = spot.superview
        while let now = view, !(now is UIScrollView) { view = now.superview }
        guard let found = view as? UIScrollView, found !== scroll else { return }
        scroll?.removeGestureRecognizer(hold); scroll?.removeGestureRecognizer(pull)
        found.addGestureRecognizer(hold); found.addGestureRecognizer(pull)
        scroll = found
    }

    func modeChanged() { hold.minimumPressDuration = board?.isArranging == true ? 0.15 : 0.45 }
    func size(of card: UUID) -> CGSize { mark(of: card)?.bounds.size ?? CGSize(width: 170, height: 150) }

    /// Stops whatever is going on, for when the mode ends under the finger.
    func letGo() {
        for touch in [hold!, pull!] as [UIGestureRecognizer] where touch.state == .began || touch.state == .changed { touch.isEnabled = false; touch.isEnabled = true }
        finish()
    }

    private func mark(of card: UUID?) -> CardSpotView? { spots.allObjects.first { $0.card == card && $0.isOnScreen } }
    private func mark(under place: (UIView) -> CGPoint) -> CardSpotView? {
        spots.allObjects.first { $0.card != nil && $0.isOnScreen && $0.bounds.contains(place($0)) }
    }

    // MARK: Which touches count

    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let board, let spot = mark(under: { touch.location(in: $0) }) else { return false }
        let at = touch.location(in: spot), size = spot.bounds.size
        let isCorner = board.isArranging && at.x > size.width - 48 && at.y > size.height - 48
        if gesture === pull { return isCorner }
        // The remove button has the other corner.
        return !isCorner && !(board.isArranging && at.x < 34 && at.y < 34)
    }

    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        gesture === hold && board?.isArranging != true && !(other is UIPanGestureRecognizer)
    }

    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        gesture === pull && other === scroll?.panGestureRecognizer
    }

    // MARK: Moving

    @objc private func held() {
        switch hold.state {
        case .began:
            guard let board, let spot = mark(under: { hold.location(in: $0) }), let card = spot.card else { return }
            let at = hold.location(in: spot), size = spot.bounds.size
            grip = CGPoint(x: min(max(at.x / max(size.width, 1), 0), 1), y: min(max(at.y / max(size.height, 1), 0), 1))
            start = hold.location(in: nil)
            passed = nil
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            let isArranging = board.isArranging
            board.arrange(true)
            if isArranging { lift(card) } else { waiting = card }
            follow()
        case .ended, .cancelled, .failed: finish()
        default: break
        }
    }
    /// The card whose hold began the mode. It is lifted once the finger moves.
    private var waiting: UUID?

    private func lift(_ card: UUID) {
        guard let board, let home = mark(of: nil) else { waiting = card; return }
        waiting = nil
        let size = self.size(of: card), at = hold.location(in: home)
        board.finger = CGPoint(x: at.x + (0.5 - grip.x) * size.width, y: at.y + (0.5 - grip.y) * size.height)
        Layout.shared.animate { board.lifted = card }
    }

    @objc private func pulled() {
        switch pull.state {
        case .began:
            guard let board, let home = mark(of: nil) else { return }
            let moved = pull.translation(in: nil), now = pull.location(in: home)
            start = CGPoint(x: now.x - moved.x, y: now.y - moved.y)
            guard let spot = spots.allObjects.first(where: { $0.card != nil && $0.isOnScreen && $0.bounds.insetBy(dx: -8, dy: -8).contains(home.convert(start, to: $0)) }),
                  let card = board.shown.first(where: { $0.id == spot.card }) else { return }
            startSize = spot.bounds.size
            startKind = card.isFolded ? .slim : card.size
            board.stretch = startSize
            board.stretched = card.id
            follow()
        case .ended, .cancelled, .failed: finish()
        default: break
        }
    }

    private func finish() {
        link?.invalidate(); link = nil
        waiting = nil
        guard let board, board.lifted != nil || board.stretched != nil else { return }
        Layout.shared.animate { board.lifted = nil; board.stretched = nil }
    }

    private func follow() {
        link?.invalidate()
        link = CADisplayLink(target: self, selector: #selector(step))
        link?.add(to: .main, forMode: .common)
    }

    /// Runs once for each frame while a card is held, so it also follows the page as that scrolls.
    @objc private func step() {
        guard let board, let home = mark(of: nil) else { return }
        if let waiting {
            let now = hold.location(in: nil)
            if abs(now.x - start.x) + abs(now.y - start.y) > 10 { lift(waiting) }
            return
        }
        if let lifted = board.lifted {
            let now = hold.location(in: nil)
            if abs(now.y - start.y) > 12 { scrollNearEdges(now.y) }
            let at = hold.location(in: home), size = self.size(of: lifted)
            let middle = CGPoint(x: at.x + (0.5 - grip.x) * size.width, y: at.y + (0.5 - grip.y) * size.height)
            if middle != board.finger { board.finger = middle }
            let under = mark(under: { hold.location(in: $0) })?.card
            if under != passed { passed = nil }
            if let under, under != lifted, under != passed, Date() > rest {
                passed = under
                rest = Date().addingTimeInterval(0.35)
                board.put(lifted, at: under)
            }
        } else if let id = board.stretched, let card = board.shown.first(where: { $0.id == id }), let kind = CardCatalog.kind(card.kind) {
            scrollNearEdges(pull.location(in: nil).y)
            let at = pull.location(in: home), wanted = CGSize(width: startSize.width + at.x - start.x, height: startSize.height + at.y - start.y)
            if wanted != board.stretch { board.stretch = wanted }
            let size = CardSize.dragged(from: startKind, width: wanted.width / max(home.bounds.width, 1), down: at.y - start.y, in: kind.sizes)
            if size != startKind || !card.isFolded, size != card.size || card.isFolded { board.change(card) { $0.size = size; $0.isFolded = false } }
        }
    }

    private func scrollNearEdges(_ y: CGFloat) {
        guard let scroll, let window = scroll.window else { return }
        let frame = scroll.convert(scroll.bounds, to: window), inset = scroll.adjustedContentInset
        let top = frame.minY + inset.top + 60, bottom = frame.maxY - inset.bottom - 60
        let speed = y < top ? max(-12, (y - top) / 6) : y > bottom ? min(12, (y - bottom) / 6) : 0
        guard speed != 0 else { return }
        let low = -inset.top, high = max(low, scroll.contentSize.height + inset.bottom - scroll.bounds.height)
        scroll.contentOffset.y = min(max(scroll.contentOffset.y + speed, low), high)
    }
}
