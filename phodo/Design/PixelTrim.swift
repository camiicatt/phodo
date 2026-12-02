import SwiftUI

/// Cross-stitch style pixel trims people can put under their name.
/// Each one is a small repeating tile: "x" = ink, "o" = the theme's accent, "." = empty.
enum PixelTrim: String, CaseIterable, Identifiable {
    case hearts, zigzag, diamonds, scallop, sparkles, stitches

    var id: String { rawValue }
    /// "diamonds" is now drawn as little flowers (the saved name stays, so profiles that
    /// picked it keep working and the database list doesn't change).
    var label: String { self == .diamonds ? "flowers" : rawValue }

    var tile: [String] {
        switch self {
        case .hearts:
            return [
                ".oo.oo.....",
                "ooooooo....",
                "ooooooo..x.",
                ".ooooo.....",
                "..ooo......",
                "...o.......",
            ]
        case .zigzag:
            return [
                "o.....",
                ".o...o",
                "..o.o.",
                "...o..",
            ]
        case .diamonds:   // flowers
            return [
                "...o......",
                "..o.o.....",
                "...o......",
                ".x.x.x....",
                "..xxx.....",
                "...x......",
            ]
        case .scallop:
            return [
                ".xxxx.",
                "x....x",
                "..o...",
            ]
        case .sparkles:
            return [
                "..o.......",
                "..o.......",
                "oo.oo...x.",
                "..o.......",
                "..o.......",
            ]
        case .stitches:
            return [
                "x.x.",
                ".o..",
                "x.x.",
            ]
        }
    }
}

/// Draws a trim as crisp square pixels, repeated across the width it's given.
struct PixelTrimView: View {
    @Environment(\.theme) private var theme
    let trim: PixelTrim
    var pixel: CGFloat = 2.5
    /// A thin page-colored outline around each pixel, so it reads on top of a photo.
    var halo = false

    var body: some View {
        let rows = trim.tile
        Canvas { ctx, size in
            let w = rows.first?.count ?? 1
            let tileWidth = CGFloat(w) * pixel
            let repeats = Int(size.width / tileWidth)
            // center the whole run so both ends look the same
            let start = (size.width - CGFloat(repeats) * tileWidth) / 2
            for r in 0..<repeats {
                for (y, row) in rows.enumerated() {
                    for (x, ch) in row.enumerated() where ch != "." {
                        let rect = CGRect(x: start + CGFloat(r) * tileWidth + CGFloat(x) * pixel,
                                          y: CGFloat(y) * pixel, width: pixel, height: pixel)
                        if halo {
                            ctx.fill(Path(rect.insetBy(dx: -0.8, dy: -0.8)), with: .color(theme.bg.opacity(0.85)))
                        }
                        ctx.fill(Path(rect), with: .color(ch == "o" ? theme.accent : theme.ink))
                    }
                }
            }
        }
        .frame(height: CGFloat(rows.count) * pixel)
        .accessibilityHidden(true)
    }
}

/// A frame around a picture made from a trim, running along all four sides,
/// with a little accent square in each corner. No trim → just the picture.
struct TrimFrame<Content: View>: View {
    @Environment(\.theme) private var theme
    let trim: PixelTrim?
    var pixel: CGFloat = 2
    @ViewBuilder var content: Content

    private var band: CGFloat { trim.map { CGFloat($0.tile.count) * pixel } ?? 0 }

    var body: some View {
        // just the trim around the picture: no paper behind it, no outline
        content
            .padding(trim == nil ? 0 : band + 4)
            .overlay {
                if let trim { TrimBorder(trim: trim, pixel: pixel) }
            }
    }
}

/// The trim drawn around the edges of whatever it's on.
struct TrimBorder: View {
    @Environment(\.theme) private var theme
    let trim: PixelTrim
    var pixel: CGFloat = 2.5
    var halo = false

    var body: some View {
        GeometryReader { g in
            let t = CGFloat(trim.tile.count) * pixel
            let w = g.size.width, h = g.size.height
            ZStack {
                PixelTrimView(trim: trim, pixel: pixel, halo: halo)
                    .frame(width: max(w - 2 * t - 4, 0))
                    .position(x: w / 2, y: t / 2)
                PixelTrimView(trim: trim, pixel: pixel, halo: halo)
                    .frame(width: max(w - 2 * t - 4, 0))
                    .rotationEffect(.degrees(180))
                    .position(x: w / 2, y: h - t / 2)
                PixelTrimView(trim: trim, pixel: pixel, halo: halo)
                    .frame(width: max(h - 2 * t - 4, 0))
                    .rotationEffect(.degrees(-90))
                    .position(x: t / 2, y: h / 2)
                PixelTrimView(trim: trim, pixel: pixel, halo: halo)
                    .frame(width: max(h - 2 * t - 4, 0))
                    .rotationEffect(.degrees(90))
                    .position(x: w - t / 2, y: h / 2)
                // corners
                ForEach(0..<4, id: \.self) { i in
                    Rectangle().fill(theme.accent)
                        .frame(width: pixel * 2, height: pixel * 2)
                        .position(x: i % 2 == 0 ? t / 2 : w - t / 2, y: i < 2 ? t / 2 : h - t / 2)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
