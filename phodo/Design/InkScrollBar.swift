import SwiftUI

extension View {
    /// phodo's scroll bar: a thin line in the theme's ink at the very edge of the screen,
    /// showing while you scroll. iOS can't recolor its own bar, so that one is hidden.
    /// Put it right on a vertical ScrollView.
    /// `outset`: how far the screen edge is past the scroll view's edge (the page margin
    /// for `phodoPage()` screens, 0 for one that already spans the screen).
    func inkScrollBar(outset: CGFloat = Metrics.margin) -> some View { modifier(InkScrollBar(outset: outset)) }
}

/// Where a scroll bar sits. Kept apart from the view so it can be tested.
struct ScrollBarSpot: Equatable {
    var length: CGFloat = 0
    var y: CGFloat = 0
    /// Everything fits: nothing to show.
    var needed = false

    init() {}
    /// - offset: how far down it's scrolled (0 = top; past either end while bouncing)
    /// - visible / content: heights; the bar runs along `visible`
    init(offset: CGFloat, visible: CGFloat, content: CGFloat) {
        guard visible > 0, content > visible + 1 else { return }
        needed = true
        length = min(max(visible * visible / content, 36), visible)
        let progress = min(max(offset / (content - visible), 0), 1)
        y = progress * (visible - length)
    }
}

private struct InkScrollBar: ViewModifier {
    let outset: CGFloat
    @State private var state = BarState()

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content
                .scrollIndicators(.hidden)
                .onScrollGeometryChange(for: ScrollBarSpot.self) { g in
                    ScrollBarSpot(offset: g.contentOffset.y + g.contentInsets.top,
                                  visible: g.containerSize.height - g.contentInsets.top - g.contentInsets.bottom,
                                  content: g.contentSize.height)
                } action: { old, new in
                    state.spot = new
                    if old.needed && old.y != new.y { state.flash() }
                }
                .overlay(alignment: .topTrailing) { Bar(state: state).offset(x: outset) }
        } else {
            content.scrollIndicators(.hidden)
        }
    }

    /// Its own object, read only by the bar, so scrolling doesn't redraw the page.
    @MainActor @Observable
    final class BarState {
        var spot = ScrollBarSpot()
        var showing = false
        @ObservationIgnored private var hide: Task<Void, Never>?

        func flash() {
            if !showing { showing = true }
            hide?.cancel()
            hide = Task {
                try? await Task.sleep(for: .seconds(0.8))
                if !Task.isCancelled { showing = false }
            }
        }
    }

    private struct Bar: View {
        @Environment(\.theme) private var theme
        let state: BarState

        var body: some View {
            Rectangle().fill(theme.ink)
                .frame(width: 3, height: state.spot.length)
                .offset(y: state.spot.y)
                .opacity(state.showing && state.spot.needed ? 1 : 0)
                .animation(.easeOut(duration: 0.2), value: state.showing)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}
