import IRichCore
import SwiftUI

// Parts shared by the main pages, so Records, Statistics, Accounts and More look like one app.

/// The background of the one main card at the top of a page. Text on it is white.
struct HeroFill: View {
    var body: some View {
        let color = Layout.shared.accentColor
        LinearGradient(colors: [color.mix(with: .black, by: 0.10), color.mix(with: .black, by: 0.38)], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// A card's title, as its first row, with room for a button on the right.
struct CardTitle<Trailing: View>: View {
    var title: LocalizedStringKey
    var trailing: Trailing

    init(_ title: LocalizedStringKey, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.trailing = trailing()
    }

    var body: some View {
        HStack {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            Spacer()
            trailing.font(.subheadline)
        }
    }
}

extension CardTitle where Trailing == EmptyView {
    init(_ title: LocalizedStringKey) { self.init(title) { EmptyView() } }
}

/// A small label over an amount.
struct Figure: View {
    var title: LocalizedStringKey
    var amount: Decimal
    var currency: String

    init(_ title: LocalizedStringKey, _ amount: Decimal, _ currency: String) { self.title = title; self.amount = amount; self.currency = currency }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).opacity(0.8)
            MoneyText(amount, currency).font(.subheadline.weight(.semibold))
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .accessibilityElement(children: .combine)
    }
}

/// A round progress bar with the share in the middle.
struct Ring: View {
    var fraction: Double
    var color = Layout.shared.accentColor
    var size: CGFloat = 54
    @State private var isFilled = Layout.shared.motion == nil

    var body: some View {
        ZStack {
            Circle().stroke(color.opacity(0.22), lineWidth: size * 0.12)
            Circle().trim(from: 0, to: isFilled ? min(max(fraction, 0), 1) : 0)
                .stroke(color, style: StrokeStyle(lineWidth: size * 0.12, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text(fraction.formatted(.percent.precision(.fractionLength(0)))).font(.system(size: size * 0.25, weight: .semibold, design: .rounded)).minimumScaleFactor(0.6).padding(size * 0.14)
        }
        .frame(width: size, height: size)
        .animation(Layout.shared.motion, value: fraction)
        .onAppear { withAnimation(.smooth(duration: 0.8)) { isFilled = true } }
    }
}

/// One line with the period in the middle and arrows either side. The title is the caller's own button or menu.
struct PeriodBar<Title: View>: View {
    var previous: LocalizedStringKey = "Previous month"
    var next: LocalizedStringKey = "Next month"
    var step: (Int) -> Void
    @ViewBuilder var title: Title

    var body: some View {
        HStack(spacing: 4) {
            arrow(previous, "chevron.left", -1)
            Spacer(minLength: 0)
            title.font(.headline).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            arrow(next, "chevron.right", 1)
        }
        .buttonStyle(.borderless)
        .contentShape(Rectangle())
        .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { drag in
            guard abs(drag.translation.width) > 2 * abs(drag.translation.height) else { return }
            step(drag.translation.width < 0 ? 1 : -1)
        })
    }

    private func arrow(_ name: LocalizedStringKey, _ icon: String, _ by: Int) -> some View {
        Button { step(by) } label: {
            Label(name, systemImage: icon).labelStyle(.iconOnly).font(.subheadline.weight(.semibold)).frame(width: 40, height: 34).contentShape(Rectangle())
        }
    }
}

/// Jumps to any month: twelve months at a time, one year per page.
struct MonthPicker: View {
    @Environment(\.dismiss) private var dismiss
    /// Months away from this one, as the page counts them.
    @Binding var offset: Int
    @State private var year = 0

    private var thisYear: Int { Calendar.current.component(.year, from: Date()) }
    private var thisMonth: Int { Calendar.current.component(.month, from: Date()) }

    var body: some View {
        let names = Calendar.current.shortStandaloneMonthSymbols
        VStack(spacing: 16) {
            PeriodBar(previous: "Previous year", next: "Next year", step: { by in Layout.shared.animate { year += by } }) { Text(verbatim: String(year)) }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                ForEach(1...12, id: \.self) { month in
                    let away = (year - thisYear) * 12 + month - thisMonth
                    Button { offset = away; dismiss() } label: {
                        Text(names[month - 1]).font(.subheadline.weight(away == 0 ? .bold : .regular))
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .foregroundStyle(away == offset ? Color.white : Color.primary)
                            .background(away == offset ? Layout.shared.accentColor : Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(PressStyle())
                }
            }
            Button("This month") { offset = 0; dismiss() }.disabled(offset == 0)
        }
        .padding(20)
        .onAppear { year = thisYear + Int((Double(thisMonth - 1 + offset) / 12).rounded(.down)) }
        .presentationDetents([.height(320)])
    }
}
