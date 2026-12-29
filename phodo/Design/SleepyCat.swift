import SwiftUI

extension View {
    /// One of phodo's own cats (tools/art/cats), asleep on the tab bar's line while a page is empty.
    /// It sits behind the page and ignores touches, so it never gets in the way.
    func nappingCat(_ art: String, width: CGFloat, inset: CGFloat = 0, when empty: Bool) -> some View {
        background(alignment: .bottomTrailing) {
            if empty {
                SleepyCat(art: art, width: width)
                    .padding(.trailing, inset)
                    .transition(.opacity)
            }
        }
    }
}

/// A cat drawn in the theme's ink. Decoration only.
private struct SleepyCat: View {
    @Environment(\.theme) private var theme
    let art: String
    let width: CGFloat

    var body: some View {
        Image(art)
            .renderingMode(.template)
            .resizable().scaledToFit()
            .foregroundStyle(theme.ink)
            .frame(width: width)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
