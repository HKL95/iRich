import IRichCore
import SwiftUI

// The Claims card: what is still to come back. It can go on any page.

extension CardKind {
    static let claims: [CardKind] = [
        CardKind("claims.pending", "Claims", "What you are still waiting to be paid back", icon: "person.badge.clock", group: .spending, sizes: [.small, .tall, .medium, .large]) { ClaimsCard(card: $0) }
            .figure { _ in ClaimsTotal() }
            .page { _ in ClaimsView() },
    ]
}

private struct ClaimsTotal: View {
    @Environment(Store.self) private var store
    var body: some View {
        let db = store.db
        MoneyText(db.pendingClaims.reduce(0) { $0 + db.owedInBase($1) }, db.settings.baseCurrency)
    }
}

private struct ClaimsCard: View {
    @Environment(Store.self) private var store
    var card: Card

    var body: some View {
        let pending = store.db.pendingClaims
        if let oldest = pending.last {
            VStack(alignment: .leading, spacing: card.isSmall ? 4 : 10) {
                ClaimsTotal().font(.system(.title2, design: .rounded).weight(.bold)).lineLimit(1).minimumScaleFactor(0.5)
                HStack(spacing: 4) {
                    Text("\(pending.count) to claim")
                    if !card.isSmall {
                        Spacer()
                        Text("Oldest: \(ClaimAge.text(oldest.date))")
                    }
                }
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                if card.isSmall, !card.isTall {
                    Spacer(minLength: 0)
                    Text("Oldest: \(ClaimAge.text(oldest.date))").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                } else if card.isSmall {
                    ForEach(pending.prefix(4)) { short($0) }
                } else {
                    ForEach(pending.prefix(card.isLarge ? 6 : 2)) { ClaimRow(t: $0).font(.subheadline) }
                }
            }
        } else { Text("Nothing to claim").font(card.isSmall ? .caption : .footnote).foregroundStyle(.secondary) }
    }

    /// Name over amount, for half the width.
    private func short(_ t: Transaction) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(store.db.claimName(t)).lineLimit(1)
            MoneyText(store.db.owed(t), t.currency).foregroundStyle(.secondary).lineLimit(1)
        }
        .font(.caption)
        .accessibilityElement(children: .combine)
    }
}
