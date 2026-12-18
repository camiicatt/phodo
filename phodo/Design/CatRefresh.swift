import SwiftUI

/// Pull-to-refresh with the three cats chasing each other in a circle
/// (the drawing in Assets: CatCircle) instead of the grey system spinner.
extension View {
    func catRefreshable(_ action: @escaping @Sendable () async -> Void) -> some View {
        modifier(CatRefresh(action: action))
    }
}

private struct CatRefresh: ViewModifier {
    let action: @Sendable () async -> Void
    @State private var refreshing = false

    func body(content: Content) -> some View {
        content
            .refreshable {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { refreshing = true }
                // Everything runs in its own task: SwiftUI cancels the refresh task as soon as the
                // screen updates mid-refresh, which used to cut the wait short (the cats flashed).
                await Task {
                    let start = Date()
                    await action()
                    // let the cats run a full lap or so, so it doesn't just flash
                    let left = 2.0 - Date().timeIntervalSince(start)
                    if left > 0 { try? await Task.sleep(for: .seconds(left)) }
                }.value
                withAnimation(.easeOut(duration: 0.25)) { refreshing = false }
            }
            .overlay(alignment: .top) {
                if refreshing {
                    CatSpinner()
                        .frame(width: 76, height: 76)
                        .padding(.top, 2)
                        .transition(.scale(scale: 0.4).combined(with: .opacity))
                        .accessibilityLabel("loading")
                }
            }
    }
}

/// The cat circle, turning so the cats run after each other.
struct CatSpinner: View {
    @Environment(\.theme) private var theme

    var body: some View {
        TimelineView(.animation) { timeline in
            // the cats run counter-clockwise in the drawing (left one heads down, bottom one right)
            let degrees = -(timeline.date.timeIntervalSinceReferenceDate * 160).truncatingRemainder(dividingBy: 360)
            Image("CatCircle")
                .renderingMode(.template)
                .resizable().scaledToFit()
                .foregroundStyle(theme.ink)
                .rotationEffect(.degrees(degrees))
        }
    }
}
