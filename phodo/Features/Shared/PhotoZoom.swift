import SwiftUI
import UIKit

/// Where a zoomed photo is: how big, and how far from its normal spot. Just the math
/// (screen points), so it can be tested. `PhotoViewer` draws it, `ZoomTouches` feeds it.
struct PhotoZoom: Equatable {
    static let most: CGFloat = 5
    var scale: CGFloat = 1
    var offset: CGSize = .zero

    /// Grow by `factor` while the bit of photo that was under `from` ends up under `to`,
    /// so it stays glued to your fingers. `center` is the photo's middle when not zoomed.
    mutating func pinch(by factor: CGFloat, from: CGPoint, to: CGPoint, center: CGPoint) {
        let next = min(Self.most * 1.25, max(0.8, scale * factor))   // a little give at both ends
        let grow = next / scale
        offset = CGSize(width: to.x - center.x - grow * (from.x - center.x - offset.width),
                        height: to.y - center.y - grow * (from.y - center.y - offset.height))
        scale = next
    }

    /// The nearest place it's allowed to rest: at most 5x, and never showing empty space
    /// where there could be photo (or centered, in a direction where it's smaller than the screen).
    func settled(photo: CGRect, screen: CGSize) -> PhotoZoom {
        var z = self
        if scale > Self.most {   // shrink around the middle of the screen
            let mid = CGPoint(x: screen.width / 2, y: screen.height / 2)
            z.pinch(by: Self.most / scale, from: mid, to: mid, center: CGPoint(x: photo.midX, y: photo.midY))
        }
        z.offset.width = Self.nearest(z.offset.width, middle: photo.midX, length: photo.width * z.scale, room: screen.width)
        z.offset.height = Self.nearest(z.offset.height, middle: photo.midY, length: photo.height * z.scale, room: screen.height)
        return z
    }

    /// Dragging past an edge still moves, just slower, like everywhere else on iPhone.
    func stretched(photo: CGRect, screen: CGSize) -> PhotoZoom {
        let rest = settled(photo: photo, screen: screen)
        var z = self
        z.offset.width = rest.offset.width + (offset.width - rest.offset.width) * 0.35
        z.offset.height = rest.offset.height + (offset.height - rest.offset.height) * 0.35
        return z
    }

    private static func nearest(_ offset: CGFloat, middle: CGFloat, length: CGFloat, room: CGFloat) -> CGFloat {
        guard length > room else { return room / 2 - middle }
        return min(length / 2, max(room - length / 2, middle + offset)) - middle
    }
}

/// An invisible layer over the photo that reads pinches, drags and double-taps with UIKit.
/// SwiftUI's own pinch and drag can't tell each other apart, which made zooming jump around.
/// All points are in the window, so they don't change as the photo grows.
struct ZoomTouches: UIViewRepresentable {
    enum Touch {
        case pinchBegan
        case pinched(by: CGFloat, from: CGPoint, to: CGPoint)
        case pinchEnded
        case dragged(CGSize)
        /// `flick`: where it would coast to if you let it.
        case dragEnded(CGSize, flick: CGSize)
        case dragCancelled
        case doubleTapped(CGPoint)
    }
    let on: (Touch) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(on: on) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView(), c = context.coordinator
        view.isAccessibilityElement = false
        c.pinch = UIPinchGestureRecognizer(target: c, action: #selector(Coordinator.pinched))
        c.pan = UIPanGestureRecognizer(target: c, action: #selector(Coordinator.panned))
        c.pan.maximumNumberOfTouches = 1
        let double = UITapGestureRecognizer(target: c, action: #selector(Coordinator.doubleTapped))
        double.numberOfTapsRequired = 2
        for g in [c.pinch!, c.pan!, double] { g.delegate = c; view.addGestureRecognizer(g) }
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { context.coordinator.on = on }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var on: (Touch) -> Void
        var pinch: UIPinchGestureRecognizer!
        var pan: UIPanGestureRecognizer!
        private var last = CGPoint.zero
        private var fingers = 0

        init(on: @escaping (Touch) -> Void) { self.on = on }

        @objc func pinched(_ g: UIPinchGestureRecognizer) {
            let point = g.location(in: nil)
            switch g.state {
            case .began:
                on(.pinchBegan)
                pan.isEnabled = false; pan.isEnabled = true   // a pinch is never also a drag
                last = point; fingers = g.numberOfTouches; g.scale = 1
            case .changed:
                // a finger came off or went down: the middle point leaps, the photo shouldn't
                if g.numberOfTouches != fingers { fingers = g.numberOfTouches; last = point }
                on(.pinched(by: g.scale, from: last, to: point))
                last = point; g.scale = 1
            case .ended, .cancelled, .failed: on(.pinchEnded)
            default: break
            }
        }

        @objc func panned(_ g: UIPanGestureRecognizer) {
            let t = g.translation(in: nil), moved = CGSize(width: t.x, height: t.y)
            switch g.state {
            case .changed: on(.dragged(moved))
            case .ended:
                let v = g.velocity(in: nil)
                on(.dragEnded(moved, flick: CGSize(width: t.x + v.x * 0.25, height: t.y + v.y * 0.25)))
            case .cancelled, .failed: on(.dragCancelled)
            default: break
            }
        }

        @objc func doubleTapped(_ g: UITapGestureRecognizer) { on(.doubleTapped(g.location(in: nil))) }

        /// A drag can turn into a pinch (the second finger always lands a moment later).
        func gestureRecognizer(_ a: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith b: UIGestureRecognizer) -> Bool {
            (a === pinch && b === pan) || (a === pan && b === pinch)
        }
    }
}
