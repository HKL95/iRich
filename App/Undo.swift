import SwiftUI

/// Offers a way back for a few seconds after something was deleted or changed.
struct UndoBar: View {
    @Environment(Store.self) private var store

    var body: some View {
        ZStack {
            if let undo = store.undo {
                HStack(spacing: 14) {
                    Text(undo.title).font(.subheadline).lineLimit(1)
                    Button("Undo") { Layout.shared.animate { store.takeBack() } }.font(.subheadline.weight(.semibold))
                }
                .padding(.horizontal, 18).padding(.vertical, 12)
                .glassEffect(.regular.interactive(), in: .capsule)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(Layout.shared.motion, value: store.undo?.id)
    }
}

/// Buttons for the chosen rows. The system's bottom bar shares its place with the tab bar, which takes the taps.
struct ActionBar<Buttons: View>: View {
    @ViewBuilder var buttons: Buttons

    var body: some View {
        HStack { buttons }
            .buttonStyle(.borderless)
            .padding(.horizontal, 20).padding(.vertical, 14)
            .glassEffect(.regular.interactive(), in: .capsule)
            .padding(.horizontal).padding(.bottom, 10)
    }
}
