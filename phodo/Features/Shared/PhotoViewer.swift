import SwiftUI
import UIKit

/// Full-screen photo: pinch to zoom, double-tap to zoom in/out,
/// swipe down (or tap ✕) to close.
struct PhotoViewer: View {
    @Environment(AppStore.self) private var store
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    let post: Post

    private var comments: [Comment] { store.cachedComments(on: post) }
    @State private var showComments = false
    @State private var viewing: Person?

    @State private var zoom = PhotoZoom()
    /// Where the photo was when this drag started.
    @State private var dragStart: PhotoZoom?
    /// On from the first moment of a pinch until the photo is back in its frame.
    @State private var zoomed = false
    /// The photo's normal place on screen, and the screen.
    @State private var photoFrame: CGRect = .zero
    @State private var screen: CGSize = .zero
    /// Not zoomed: how far the frame has been pulled (toss it away to close).
    @State private var toss: CGSize = .zero
    @State private var flying = false

    private var pulled: CGFloat { hypot(toss.width, toss.height) }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            // the normal page color; fades a little while you swipe it away
            // inverted: the deeper color is the room, the light page color is the card
            theme.frame.opacity(flying ? 0 : 1 - min(pulled / 500, 0.6))
                .background(GeometryReader { geo in
                    Color.clear.onChange(of: geo.size, initial: true) { _, size in screen = size }
                })
                .ignoresSafeArea()

            VStack(spacing: 14) {
                Spacer(minLength: 56)

                // one taped-down instant photo, in the theme's color, around who posted it,
                // the photo, the caption and the comments (like the post card on today)
                VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        // tap who posted it → their profile
                        Button { viewing = post.author } label: {
                            HStack(spacing: 10) {
                                Avatar(person: post.author, size: 36)
                                Text("@\(post.author.username)").font(PhFont.bold(18)).lineLimit(1)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("opens their profile")
                        Text("· \(post.day.short)").font(PhFont.mono(13)).opacity(0.8)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                    .gesture(tossDrag)
                    .opacity(zoomed ? 0 : 1)

                    photo
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(theme.ink, lineWidth: Metrics.line).opacity(zoomed ? 0 : 1))
                        .overlay { ZoomTouches(on: touched) }
                        .scaleEffect(zoom.scale)
                        .offset(zoom.offset)
                        .background(GeometryReader { geo in
                            // outside the zoom, so this is always its normal place
                            Color.clear.onChange(of: geo.frame(in: .global), initial: true) { _, frame in
                                if toss == .zero { photoFrame = frame }
                            }
                        })
                        .frame(maxWidth: .infinity)   // a tall photo is narrower than the card: center it
                        .zIndex(1)
                        .accessibilityLabel(post.caption.isEmpty ? "photo" : post.caption)

                    if !post.caption.isEmpty {
                        Text(post.caption).font(PhFont.body(19))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .gesture(tossDrag)
                            .opacity(zoomed ? 0 : 1)
                    }
                }
                .zIndex(1)

                    // the doodles + comments live inside the frame now
                    Doodles().frame(maxWidth: .infinity)
                        .opacity(zoomed ? 0 : 1)
                    CommentsPreview(comments: comments) { showComments = true }
                        .opacity(zoomed ? 0 : 1)
                }
                .foregroundStyle(theme.ink)
                .padding(.horizontal, 14).padding(.top, 16).padding(.bottom, 18)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous).fill(theme.bg)
                        .shadow(color: theme.ink.opacity(0.12), radius: 12, y: 6)
                        .opacity(zoomed ? 0 : 1)
                )
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(theme.ink, lineWidth: 1.5).opacity(zoomed ? 0 : 1))
                .overlay(alignment: .top) {
                    WashiTape().offset(y: -15).rotationEffect(.degrees(-4))
                        .opacity(zoomed ? 0 : 1)
                }
                .rotationEffect(.degrees(zoomed ? 0 : -0.8))
                .zIndex(1)

                Spacer(minLength: 24)
            }
            .padding(.horizontal, Metrics.margin)
            // the toss: follows your finger, leans the way you pull, shrinks a touch
            .scaleEffect(1 - min(pulled / 1600, 0.12))
            .rotationEffect(.degrees(Double(toss.width) / 18 + (flying ? Double(toss.width.sign == .minus ? -12 : 12) : 0)))
            .offset(toss)

            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 16, weight: .medium))
                    .foregroundStyle(theme.ink).frame(width: 44, height: 44)
                    .background(Circle().fill(theme.card))
                    .overlay(Circle().strokeBorder(theme.ink, lineWidth: Metrics.line))
            }
            .buttonStyle(SquishStyle())
            .accessibilityLabel("close")
            .padding(.trailing, Metrics.margin).padding(.top, 8)
            .opacity(pulled > 0 ? 0 : 1)
        }
        .animation(.easeOut(duration: 0.2), value: comments.count)
        .task { await store.loadComments(on: post) }
        .sheet(item: $viewing) { person in
            PersonProfileView(person: person).environment(\.theme, theme)
        }
        .sheet(isPresented: $showComments) {
            CommentsSheet(post: post)
                .environment(\.theme, theme)
                .presentationDetents([.medium, .large])
                .presentationBackground(theme.bg)
        }
        .preferredColorScheme(theme.isDark ? .dark : .light)
    }

    @ViewBuilder
    private var photo: some View {
        if let image = post.image {
            Image(uiImage: image).resizable().scaledToFit()
        } else if let url = post.fullURL ?? post.thumbURL {
            // holds the photo's shape; the small version (already cached from the
            // feed) shows right away, then the full size fades in over it
            (post.tint ?? theme.photoTint)
                .aspectRatio(1 / post.aspect, contentMode: .fit)
                .overlay {
                    CachedImage(url: url) {
                        CachedImage(url: post.thumbURL)
                    }
                }
        } else {
            Rectangle().fill(post.tint ?? theme.photoTint).aspectRatio(1 / post.aspect, contentMode: .fit)
        }
    }

    /// Pinches, drags and double-taps on the photo.
    private func touched(_ touch: ZoomTouches.Touch) {
        guard !flying else { return }
        let center = CGPoint(x: photoFrame.midX, y: photoFrame.midY)
        switch touch {
        case .pinchBegan:
            dragStart = nil
            withAnimation(.easeOut(duration: 0.15)) { zoomed = true; toss = .zero }
        case .pinched(let factor, let from, let to):
            zoom.pinch(by: factor, from: from, to: to, center: center)
        case .pinchEnded:
            settle()
        case .dragged(let moved):
            guard zoomed else { toss = moved; return }
            zoom = dragged(moved).stretched(photo: photoFrame, screen: screen)
        case .dragEnded(let moved, let flick):
            guard zoomed else { endToss(moved, flick: flick); return }
            zoom = dragged(moved).stretched(photo: photoFrame, screen: screen)
            let coast = dragged(flick)
            dragStart = nil
            withAnimation(.spring(response: 0.4, dampingFraction: 0.9)) {
                zoom = coast.settled(photo: photoFrame, screen: screen)
            }
        case .dragCancelled:
            dragStart = nil
            if !zoomed { withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) { toss = .zero } }
        case .doubleTapped(let point):
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                if zoomed { reset() } else {
                    zoomed = true
                    zoom.pinch(by: 2.5, from: point, to: point, center: center)
                    zoom = zoom.settled(photo: photoFrame, screen: screen)
                }
            }
        }
    }

    private func dragged(_ moved: CGSize) -> PhotoZoom {
        var z = dragStart ?? zoom
        if dragStart == nil { dragStart = z }
        z.offset.width += moved.width; z.offset.height += moved.height
        return z
    }

    /// Fingers off: back into the frame if it's barely zoomed, otherwise rest where it is.
    private func settle() {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            if zoom.scale < 1.08 { reset() } else { zoom = zoom.settled(photo: photoFrame, screen: screen) }
        }
    }

    private func reset() { zoom = PhotoZoom(); dragStart = nil; zoomed = false }

    /// Pulling the frame by the name or the caption works like pulling it by the photo.
    private var tossDrag: some Gesture {
        DragGesture()
            .onChanged { if !flying && !zoomed { toss = $0.translation } }
            .onEnded { if !flying && !zoomed { endToss($0.translation, flick: $0.predictedEndTranslation) } }
    }

    /// Pulled far or flicked hard: toss it away to close. Otherwise it springs back.
    private func endToss(_ moved: CGSize, flick: CGSize) {
        if hypot(moved.width, moved.height) > 140 || hypot(flick.width, flick.height) > 500 {
            fly(towards: flick)
        } else {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) { toss = .zero }
        }
    }

    /// Send the frame off-screen in the direction it was thrown, then close.
    private func fly(towards direction: CGSize) {
        let length = max(hypot(direction.width, direction.height), 1)
        let far: CGFloat = 1100
        withAnimation(.easeIn(duration: 0.22)) {
            flying = true          // adds a little extra spin on the way out
            toss = CGSize(width: direction.width / length * far, height: direction.height / length * far)
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(230))   // card is off-screen, room has faded
            // close instantly: everything is already gone, so iOS's own slide-down would
            // just flash an empty screen (that was the glitch)
            UIView.setAnimationsEnabled(false)
            var quiet = Transaction(); quiet.disablesAnimations = true
            withTransaction(quiet) { dismiss() }
            try? await Task.sleep(for: .milliseconds(450))
            UIView.setAnimationsEnabled(true)
        }
    }

}

/// ☾ ✧ (=^･ω･^=) ✧ ☽ — line-art moons and stars around a little ascii cat.
private struct Doodles: View {
    @Environment(\.theme) private var theme
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "moon")
            Image(systemName: "sparkle").font(.system(size: 11, weight: .light))
            Image(systemName: "star").font(.system(size: 12, weight: .light))
            Text("=^･ω･^=").font(PhFont.mono(15))
            Image(systemName: "star").font(.system(size: 12, weight: .light))
            Image(systemName: "sparkle").font(.system(size: 11, weight: .light))
            Image(systemName: "moon").scaleEffect(x: -1)
        }
        .font(.system(size: 15, weight: .light))
        .foregroundStyle(theme.softInk)
        .accessibilityHidden(true)
    }
}
