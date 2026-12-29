import StoreKit
import SwiftUI

/// "draw your own": a little pixel grid where you draw one repeat of your trim,
/// in your ink and accent colors. It repeats along your name and around your pics.
struct TrimDrawSheet: View {
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    /// The trim it starts from (your current drawn one, if you have one).
    let start: PixelTrim?
    let onUse: (PixelTrim) -> Void

    @State private var grid: [[Character]]
    @State private var width: Int
    @State private var pen: Character = "x"
    /// What this drag paints: the pen, or "." when it started on a pixel already in that color.
    @State private var stroke: Character?
    @State private var strokes = 0

    private static let rows = PixelTrim.maxHeight, columns = PixelTrim.maxWidth

    init(start: PixelTrim?, onUse: @escaping (PixelTrim) -> Void) {
        self.start = start
        self.onUse = onUse
        var g = Array(repeating: Array(repeating: Character("."), count: Self.columns), count: Self.rows)
        var w = 8
        if let start, start.isCustom {
            w = max(3, start.tile.first?.count ?? 8)
            for (y, row) in start.tile.prefix(Self.rows).enumerated() {
                for (x, ch) in row.prefix(Self.columns).enumerated() { g[y][x] = ch }
            }
        } else {
            // a little heart to start from, so it's clear what the grid is for
            for (y, row) in [".o.o..", "ooooo.", ".ooo..", "..o..."].enumerated() {
                for (x, ch) in row.enumerated() { g[y + 1][x] = ch }
            }
            w = 7
        }
        _grid = State(initialValue: g)
        _width = State(initialValue: w)
    }

    /// The drawing as a trim (just the columns inside the width). nil = nothing drawn.
    private var trim: PixelTrim? { PixelTrim(drawing: grid.map { Array($0.prefix(width)) }) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Text("draw your\ntrim").font(PhFont.title(40))
                    Spacer()
                    Button("cancel") { dismiss() }.font(PhFont.mono(15))
                }
                Text("draw one piece. it repeats under your name and around your pics.")
                    .font(PhFont.mono(13)).foregroundStyle(theme.softInk)

                canvas

                HStack(spacing: 10) {
                    penButton("x", label: "ink")
                    penButton("o", label: "accent")
                    penButton(".", label: "erase")
                    Spacer(minLength: 0)
                    Button {
                        withAnimation(.snappy) { grid = grid.map { $0.map { _ in "." } } }
                    } label: { TagChip(text: "clear", selected: false) }
                    .buttonStyle(SquishStyle())
                }

                HStack {
                    Text("space between repeats").font(PhFont.mono(14))
                    Spacer()
                    stepButton("minus", enabled: width > 3) { width -= 1 }
                    Text("\(width)").font(PhFont.mono(15)).frame(width: 28)
                    stepButton("plus", enabled: width < Self.columns) { width += 1 }
                }

                FieldLabel("preview")
                preview

                Button("use this trim") {
                    if let trim { onUse(trim); dismiss() }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(trim == nil)
            }
            .foregroundStyle(theme.ink)
            .padding(.top, 28).padding(.bottom, 24)
        }
        .inkScrollBar()
        .phodoPage()
        .sensoryFeedback(.impact(weight: .light, intensity: 0.6), trigger: strokes)
    }

    // MARK: pieces

    /// The drawing grid. Columns past the width are dimmed (they're not part of the trim).
    private var canvas: some View {
        GeometryReader { g in
            let cell = floor(g.size.width / CGFloat(Self.columns))
            Canvas { ctx, _ in
                for y in 0..<Self.rows {
                    for x in 0..<Self.columns {
                        let rect = CGRect(x: CGFloat(x) * cell, y: CGFloat(y) * cell, width: cell, height: cell)
                        let inside = x < width
                        ctx.fill(Path(rect), with: .color(inside ? theme.card : theme.chip.opacity(0.5)))
                        switch grid[y][x] {
                        case "x": ctx.fill(Path(rect.insetBy(dx: 1, dy: 1)), with: .color(theme.ink.opacity(inside ? 1 : 0.3)))
                        case "o": ctx.fill(Path(rect.insetBy(dx: 1, dy: 1)), with: .color(theme.accent.opacity(inside ? 1 : 0.3)))
                        default: break
                        }
                        ctx.stroke(Path(rect), with: .color(theme.ink.opacity(0.12)), lineWidth: 0.5)
                    }
                }
                // where the repeat ends
                let edge = CGFloat(width) * cell
                ctx.stroke(Path { $0.move(to: CGPoint(x: edge, y: 0)); $0.addLine(to: CGPoint(x: edge, y: CGFloat(Self.rows) * cell)) },
                           with: .color(theme.ink), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
            }
            .frame(width: cell * CGFloat(Self.columns), height: cell * CGFloat(Self.rows))
            .overlay(Rectangle().strokeBorder(theme.ink, lineWidth: Metrics.line))
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in paint(at: v.location, cell: cell) }
                    .onEnded { _ in stroke = nil }
            )
        }
        .aspectRatio(CGFloat(Self.columns) / CGFloat(Self.rows), contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel("drawing grid, \(Self.columns) by \(Self.rows) pixels")
    }

    private func paint(at point: CGPoint, cell: CGFloat) {
        let x = Int(point.x / cell), y = Int(point.y / cell)
        guard (0..<Self.columns).contains(x), (0..<Self.rows).contains(y) else { return }
        if stroke == nil {
            // starting on a pixel that's already this color erases instead
            stroke = (pen != "." && grid[y][x] == pen) ? "." : pen
            strokes += 1
        }
        if let stroke, grid[y][x] != stroke { grid[y][x] = stroke }
    }

    private var preview: some View {
        VStack(spacing: 18) {
            if let trim {
                PixelTrimView(trim: trim, pixel: 3)
                TrimFrame(trim: trim, pixel: 2) {
                    Rectangle().fill(theme.photoTint)
                        .frame(width: 150, height: 150)
                        .overlay(Text("your pic").font(PhFont.mono(12)).foregroundStyle(theme.softInk))
                }
                .frame(maxWidth: .infinity)
            } else {
                Text("draw something to see it here").font(PhFont.mono(13)).foregroundStyle(theme.softInk)
                    .frame(maxWidth: .infinity, minHeight: 80)
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous).fill(theme.card))
        .overlay(RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous).strokeBorder(theme.ink, lineWidth: Metrics.line))
    }

    private func penButton(_ ch: Character, label: String) -> some View {
        Button { pen = ch } label: {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(ch == "x" ? theme.ink : ch == "o" ? theme.accent : theme.card)
                    .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(theme.ink, lineWidth: 1))
                    .frame(width: 14, height: 14)
                Text(label).font(PhFont.mono(13))
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(Pill().fill(pen == ch ? theme.card : theme.chip))
            .overlay(Pill().strokeBorder(theme.ink, lineWidth: pen == ch ? 2 : Metrics.line))
        }
        .buttonStyle(SquishStyle())
        .accessibilityAddTraits(pen == ch ? .isSelected : [])
    }

    private func stepButton(_ symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button { withAnimation(.snappy) { action() } } label: {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
                .frame(width: 34, height: 34)
                .background(Pill().fill(theme.card))
                .overlay(Pill().strokeBorder(theme.ink, lineWidth: Metrics.line))
        }
        .buttonStyle(SquishStyle())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .accessibilityLabel(symbol == "plus" ? "more space" : "less space")
    }
}

/// What you see before you've unlocked drawing: what it is, the price, buy and restore.
struct TrimUnlockSheet: View {
    @Environment(Purchases.self) private var purchases
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    /// Runs once it's unlocked, just before this closes (the picker then opens the grid).
    let onUnlocked: () -> Void

    @State private var message: String?
    @State private var unlocked = 0

    /// A sample drawn trim, to show what you could make.
    private static let sample = PixelTrim(rawValue: "custom:..o.....o/.ooo...ooo/..o..x..o/.....x...")

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Text("draw your\nown trim").font(PhFont.title(40))
                Spacer()
                Button("not now") { dismiss() }.font(PhFont.mono(15))
            }
            if let sample = Self.sample {
                TrimFrame(trim: sample, pixel: 2) {
                    Rectangle().fill(theme.photoTint).frame(width: 130, height: 130)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
            Text("it frames your pics and sits under your name.")
                .font(PhFont.mono(13)).foregroundStyle(theme.softInk)
            Text("pay once, yours for good.")
                .font(PhFont.mono(13)).foregroundStyle(theme.softInk)

            Spacer(minLength: 0)

            if let product = purchases.drawTrim {
                Button(purchases.buying == product.id ? "…" : "unlock for \(product.displayPrice)") {
                    Task { await buy(product) }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(purchases.buying != nil)
            } else {
                Button("couldn't reach the app store. try again") { Task { await purchases.load() } }
                    .buttonStyle(OutlineButtonStyle())
            }
            if let message {
                Text(message).font(PhFont.mono(13)).frame(maxWidth: .infinity)
            }
            Button("restore purchases") { Task { await restore() } }
                .font(PhFont.mono(14)).foregroundStyle(theme.softInk)
                .frame(maxWidth: .infinity)
        }
        .foregroundStyle(theme.ink)
        .padding(.top, 28).padding(.bottom, 20)
        .phodoPage()
        .sensoryFeedback(.success, trigger: unlocked)
        .task { if purchases.products.isEmpty { await purchases.load() } }
        .onChange(of: purchases.ownsDrawing) { _, owns in if owns { finish() } }
    }

    private func buy(_ product: Product) async {
        message = nil
        do {
            switch try await purchases.buy(product) {
            case .bought: if purchases.ownsDrawing { finish() }
            case .pending: message = "waiting for approval. it unlocks as soon as it's ok'd"
            case .cancelled: break
            }
        } catch {
            message = error.localizedDescription.lowercased()
        }
    }

    private func restore() async {
        message = nil
        do {
            try await purchases.restore()
            if purchases.ownsDrawing { finish() } else { message = "nothing to restore on this apple account" }
        } catch {
            message = "couldn't restore: \(error.localizedDescription.lowercased())"
        }
    }

    private func finish() {
        guard unlocked == 0 else { return }
        unlocked += 1
        onUnlocked()
        dismiss()
    }
}

/// "support phodo" in settings: three tips (Apple in-app purchases) and restore.
struct TipJar: View {
    @Environment(Purchases.self) private var purchases
    @Environment(\.theme) private var theme
    @State private var message: String?

    private static let names = ["app.phodo.tip.small": "small tip ☾",
                                "app.phodo.tip.medium": "medium tip ✌︎",
                                "app.phodo.tip.large": "big tip ♡"]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("made by one person, no ads.")
                .font(PhFont.mono(12)).foregroundStyle(theme.softInk)
            if purchases.tips.isEmpty {
                Button("couldn't reach the app store. try again") { Task { await purchases.load() } }
                    .font(PhFont.mono(13))
            } else {
                HStack(spacing: 10) {
                    ForEach(purchases.tips, id: \.id) { tip in
                        Button { Task { await give(tip) } } label: {
                            VStack(spacing: 4) {
                                Text(Self.names[tip.id] ?? tip.displayName).font(PhFont.mono(12)).lineLimit(1)
                                    .minimumScaleFactor(0.8)
                                Text(purchases.buying == tip.id ? "…" : tip.displayPrice).font(PhFont.bold(17))
                            }
                            .frame(maxWidth: .infinity).padding(.vertical, 12)
                            .background(RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous).fill(theme.card))
                            .overlay(RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous)
                                .strokeBorder(theme.ink, lineWidth: Metrics.line))
                        }
                        .buttonStyle(SquishStyle())
                        .disabled(purchases.buying != nil)
                        .accessibilityLabel("\(Self.names[tip.id] ?? tip.displayName), \(tip.displayPrice)")
                    }
                }
            }
            if purchases.tipsGiven > 0 {
                Text("thank you, truly ☾").font(PhFont.mono(13))
                    .transition(.opacity)
            } else if let message {
                Text(message).font(PhFont.mono(12)).foregroundStyle(theme.softInk)
            }
            Button("restore purchases") {
                Task {
                    do {
                        try await purchases.restore()
                        message = purchases.ownsDrawing ? "restored: you can draw your own trim" : "nothing to restore on this apple account"
                    } catch { message = "couldn't restore: \(error.localizedDescription.lowercased())" }
                }
            }
            .font(PhFont.mono(13)).foregroundStyle(theme.softInk)
        }
        .foregroundStyle(theme.ink)
        .animation(.easeOut(duration: 0.2), value: purchases.tipsGiven)
        .sensoryFeedback(.success, trigger: purchases.tipsGiven)
        .task { if purchases.products.isEmpty { await purchases.load() } }
    }

    private func give(_ tip: Product) async {
        message = nil
        do {
            if case .pending = try await purchases.buy(tip) { message = "waiting for approval" }
        } catch {
            message = error.localizedDescription.lowercased()
        }
    }
}
