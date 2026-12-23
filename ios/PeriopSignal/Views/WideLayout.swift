import SwiftUI

// iPad (1.14): the list stays on the left and what was chosen opens on the right. A narrow iPad window, and every iPhone,
// is laid out as the phone always was.

enum WideLayout {
    static let listWidth: CGFloat = 390
    /// Text and forms are not stretched over a whole iPad.
    static let readable: CGFloat = 720

    @MainActor static func on(_ size: UserInterfaceSizeClass?) -> Bool {
        size == .regular && UIDevice.current.userInterfaceIdiom == .pad
    }

    /// The path as the list sees it: always at its start, so a choice in the list replaces what is on the right.
    static func listPath(_ path: Binding<NavigationPath>, wide: Bool) -> Binding<NavigationPath> {
        wide ? Binding(get: { NavigationPath() }, set: { path.wrappedValue = $0 }) : path
    }
}

/// The right side before anything is chosen.
struct WideEmptyDetail: View {
    var text: String
    var icon: String

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 34, weight: .light))
            Text(text).font(PS.sys(size: 15))
        }
        .foregroundStyle(PS.fg3)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(PS.bg.ignoresSafeArea())
    }
}

extension View {
    func readableWidth() -> some View {
        frame(maxWidth: WideLayout.readable).frame(maxWidth: .infinity)
    }
}
