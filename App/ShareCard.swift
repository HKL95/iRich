import IRichCore
import SwiftUI

/// A record drawn as a small receipt, for sending to someone.
struct ShareCard: View {
    var t: Transaction
    var db: Database

    var body: some View {
        let category = db.category(t.categoryID)
        VStack(spacing: 18) {
            IconBadge(icon: t.kind == .transfer ? "arrow.left.arrow.right" : category?.icon ?? "questionmark", color: category?.color ?? "gray", size: 56)
            VStack(spacing: 4) {
                Text(t.kind.title).font(.subheadline).foregroundStyle(.secondary)
                Text(t.net.money(t.currency)).font(.system(size: 40, weight: .semibold, design: .rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
            }
            Divider()
            VStack(spacing: 10) {
                if t.kind != .transfer { row("Category", db.categoryPath(t.categoryID)) }
                if !t.payee.isEmpty { row("Payee", t.payee) }
                row("Date", t.date.formatted(date: .long, time: .shortened))
                if !t.note.isEmpty { row("Note", t.note) }
                if t.discount > 0 { row("Discount", t.discount.money(t.currency)) }
            }
            Text(verbatim: "iRich").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
        }
        .padding(28)
        .frame(width: 360)
        .background(Color(.systemBackground))
    }

    private func row(_ title: LocalizedStringKey, _ value: String) -> some View {
        HStack(alignment: .top) { Text(title).foregroundStyle(.secondary); Spacer(minLength: 16); Text(value).multilineTextAlignment(.trailing) }.font(.subheadline)
    }
}

struct SharePictureButton: View {
    @Environment(Store.self) private var store
    @Environment(\.colorScheme) private var scheme
    @State private var file: ShareFile?
    var t: Transaction

    var body: some View {
        Button("Share as a picture", systemImage: "square.and.arrow.up") {
            let renderer = ImageRenderer(content: ShareCard(t: t, db: store.db).environment(\.colorScheme, scheme))
            renderer.scale = 3
            file = renderer.uiImage?.pngData().flatMap { ShareFile.make("iRich.png", $0) }
        }
        .sheet(item: $file) { ShareSheet(url: $0.url) }
    }
}

extension TransactionKind {
    var title: LocalizedStringKey {
        switch self {
        case .expense: "Expense"
        case .income: "Income"
        case .transfer: "Transfer"
        }
    }
}
