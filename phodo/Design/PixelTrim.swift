import SwiftUI

/// Cross-stitch style pixel trims people can put under their name.
/// Each one is a small repeating tile: "x" = ink, "o" = the theme's accent, "." = empty.
///
/// A trim is either one of the 6 premade ones (saved by name, like "hearts") or one
/// you drew yourself (a paid unlock), saved as its pattern: "custom:.o.o/oxxo/.o.o".
struct PixelTrim: Identifiable, Hashable {
    /// What's saved on your profile (`name_trim`).
    let rawValue: String
    let tile: [String]

    var id: String { rawValue }
    var isCustom: Bool { rawValue.hasPrefix(Self.customPrefix) }
    /// "diamonds" is now drawn as little flowers (the saved name stays, so profiles that
    /// picked it keep working and the database list doesn't change).
    var label: String {
        if isCustom { return "your own" }
        return rawValue == "diamonds" ? "flowers" : rawValue
    }

    static let hearts = PixelTrim(preset: "hearts"), zigzag = PixelTrim(preset: "zigzag"),
               diamonds = PixelTrim(preset: "diamonds"), scallop = PixelTrim(preset: "scallop"),
               sparkles = PixelTrim(preset: "sparkles"), stitches = PixelTrim(preset: "stitches")
    /// The free, premade ones, in picker order.
    static let allCases: [PixelTrim] = [hearts, zigzag, diamonds, scallop, sparkles, stitches]

    // MARK: drawn trims

    static let customPrefix = "custom:"
    /// The drawing grid: up to 12 pixels across, 6 down (the database allows the same).
    static let maxWidth = 12, maxHeight = 6

    /// Reads a saved trim: a premade name, or a drawn pattern. "" or anything else → nil.
    init?(rawValue: String) {
        if rawValue.hasPrefix(Self.customPrefix) {
            guard let tile = Self.parse(String(rawValue.dropFirst(Self.customPrefix.count))) else { return nil }
            self.rawValue = rawValue
            self.tile = tile
        } else {
            guard let tile = Self.presetTile(rawValue) else { return nil }
            self.rawValue = rawValue
            self.tile = tile
        }
    }

    private init(preset name: String) {
        rawValue = name
        tile = Self.presetTile(name)!
    }

    /// A drawn trim from a grid of pixels ("." "x" "o"). Empty rows at the top and bottom
    /// are dropped so it sits snug; nil if nothing is drawn.
    init?(drawing grid: [[Character]]) {
        var rows = grid.prefix(Self.maxHeight).map { String($0.prefix(Self.maxWidth)).replacingOccurrences(of: " ", with: ".") }
        while let first = rows.first, !first.contains(where: { $0 != "." }) { rows.removeFirst() }
        while let last = rows.last, !last.contains(where: { $0 != "." }) { rows.removeLast() }
        guard !rows.isEmpty else { return nil }
        self.init(rawValue: Self.customPrefix + rows.joined(separator: "/"))
    }

    /// "row/row/row" → rows, all padded to the same width. Only ".", "x", "o" allowed.
    private static func parse(_ body: String) -> [String]? {
        let rows = body.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard (1...maxHeight).contains(rows.count),
              rows.allSatisfy({ (1...maxWidth).contains($0.count) && $0.allSatisfy { ".xo".contains($0) } }),
              rows.contains(where: { $0.contains(where: { $0 != "." }) }) else { return nil }
        let width = rows.map(\.count).max()!
        return rows.map { $0.padding(toLength: width, withPad: ".", startingAt: 0) }
    }

    private static func presetTile(_ name: String) -> [String]? {
        switch name {
        case "hearts":
            return [
                ".oo.oo.....",
                "ooooooo....",
                "ooooooo..x.",
                ".ooooo.....",
                "..ooo......",
                "...o.......",
            ]
        case "zigzag":
            return [
                "o.....",
                ".o...o",
                "..o.o.",
                "...o..",
            ]
        case "diamonds":   // flowers
            return [
                "...o......",
                "..o.o.....",
                "...o......",
                ".x.x.x....",
                "..xxx.....",
                "...x......",
            ]
        case "scallop":
            return [
                ".xxxx.",
                "x....x",
                "..o...",
            ]
        case "sparkles":
            return [
                "..o.......",
                "..o.......",
                "oo.oo...x.",
                "..o.......",
                "..o.......",
            ]
        case "stitches":
            return [
                "x.x.",
                ".o..",
                "x.x.",
            ]
        default:
            return nil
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
