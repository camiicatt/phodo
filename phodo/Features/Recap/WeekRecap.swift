import SwiftUI

/// The start-of-the-week recap: last week's pics as taped-down instant photos.
/// Each tap tosses the current one back into a corner and pops the next one up
/// in the middle. After the last one they all spread out to fill the screen,
/// with a little replay button and "on to the next week" at the bottom.
struct WeekRecap: View {
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.introPlaying) private var introPlaying
    let posts: [Post]          // oldest first, at most 7
    let done: () -> Void

    /// Which photo is in the middle. -1 before the first one pops in; `posts.count` = the end.
    @State private var current = -1
    @State private var images: [UUID: UIImage] = [:]
    /// Each photo's random lean and nudge, rolled when the recap opens and again on replay.
    @State private var wobble: [Wobble] = []
    @State private var memo = CollageMemo()

    struct Wobble {
        var center: Double      // the slight lean while it's in the middle
        var ring: Double        // tossed to the edge
        var collage: Double     // spread out at the end
        var dx: CGFloat, dy: CGFloat

        /// Mostly a gentle lean, now and then a bigger one, leaning either way.
        static func roll(_ i: Int) -> Wobble {
            func lean(_ small: ClosedRange<Double>, _ big: ClosedRange<Double>) -> Double {
                let amount = Double.random(in: 0...1) < 0.25 ? Double.random(in: big) : Double.random(in: small)
                return Bool.random() ? amount : -amount
            }
            return Wobble(center: lean(1.5...3.5, 3.5...5),
                          ring: lean(4...9, 10...14),
                          collage: lean(3.5...7, 8...11),
                          dx: .random(in: -8...8), dy: .random(in: -8...8))
        }
    }

    private func wob(_ i: Int) -> Wobble { i < wobble.count ? wobble[i] : Wobble(center: -1.2, ring: 0, collage: 0, dx: 0, dy: 0) }
    private func reroll() { wobble = posts.indices.map(Wobble.roll) }

    private var finished: Bool { current >= posts.count }

    var body: some View {
        // header on top, photos in their own box below it, buttons under that:
        // stacked, not layered, so a photo can never sit over the title or ✕
        VStack(spacing: 0) {
            header
            GeometryReader { geo in
                let size = geo.size
                ZStack {
                    ForEach(Array(posts.enumerated()), id: \.element.id) { i, post in
                        card(post)
                            .frame(width: cardWidth(size))
                            .modifier(Placement(spot: spot(for: i, in: size, post: post)))
                            .zIndex(layer(i, in: size))
                            .animation(i == current ? popIn : toss, value: current)
                    }
                }
                .frame(width: size.width, height: size.height)
            }
            .padding(.horizontal, 6).padding(.top, 10)
            ZStack(alignment: .bottom) {
                Text("tap to flip").font(PhFont.mono(13)).foregroundStyle(theme.ink.opacity(0.7))
                    .padding(.bottom, 8)
                    .opacity(current <= 0 ? 1 : 0)
                if finished { footer.transition(.move(edge: .bottom).combined(with: .opacity)) }
            }
            .frame(height: finished ? 76 : 30, alignment: .bottom)
            .animation(.spring(response: 0.4, dampingFraction: 0.8), value: finished)
            .animation(.easeOut(duration: 0.3), value: current)
        }
        .background(theme.frame.ignoresSafeArea())
        .contentShape(Rectangle())
        .onTapGesture { advance() }
        .sensoryFeedback(.impact(weight: .light), trigger: current) { _, now in now >= 0 && now < posts.count }
        .sensoryFeedback(.success, trigger: finished) { _, now in now }
        .task {
            for post in posts {
                if let img = post.image {
                    images[post.id] = img
                } else if let saved = await RecentPhotos.shared.image(for: post.id) {
                    images[post.id] = saved
                }
            }
        }
        .task(id: introPlaying) {
            // opened with the app: wait for the cat intro to finish, then the first one pops
            guard !introPlaying, current < 0 else { return }
            reroll()
            try? await Task.sleep(for: .milliseconds(250))
            current = 0
            #if DEBUG
            if ShotData.screen == "recap" { current = 7 }   // screenshots: straight to the end
            #endif
        }
        // more photos arrived after it opened (saved copies first, then the full list): tilt those too
        .onChange(of: posts.count) { _, n in
            if wobble.count < n { wobble += (wobble.count..<n).map(Wobble.roll) }
        }
        .accessibilityAction(named: "next") { advance() }
        .preferredColorScheme(theme.isDark ? .dark : .light)
    }

    /// Everything flies back to the middle, then it starts over from the first one.
    private func replay() {
        withAnimation(.easeOut(duration: 0.25)) { current = -1 }
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            reroll()                                          // every replay lands a little differently
            current = 0
        }
    }

    private func advance() {
        guard current >= 0, !finished else { return }
        withAnimation(.easeOut(duration: 0.25)) { current += 1 }
    }

    // MARK: motion

    private var popIn: Animation {
        reduceMotion ? .easeOut(duration: 0.2)
            : .spring(response: 0.42, dampingFraction: 0.62).delay(0.12)   // a little bounce, just after the toss
    }
    private var toss: Animation {
        reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.5, dampingFraction: 0.78)
    }

    /// Where photo `i` sits right now: waiting (small, hidden), in the middle, or tossed into a corner.
    private func spot(for i: Int, in size: CGSize, post: Post) -> Placement.Spot {
        if i > current { return .init(x: 0, y: 30, scale: 0.55, angle: 0, opacity: 0) }
        if i == current { return .init(x: 0, y: 0, scale: 1, angle: wob(i).center, opacity: 1) }
        if finished { return collage(i, in: size, post: post) }

        // around the whole screen like a ring: top row, down the sides, bottom row,
        // spread evenly over 8 spots, small enough that neighbors only just overlap
        let spots: [(CGFloat, CGFloat)] = [(-1, -1), (0, -1), (1, -1), (1, 0), (1, 1), (0, 1), (-1, 1), (-1, 0)]
        let (sx, sy) = spots[Int(Double(i) * Double(spots.count) / Double(max(posts.count, 1)))]
        let scale = tossedScale(size)
        let w = cardWidth(size) * scale, h = cardHeight(size, post) * scale
        let x = sx * (size.width / 2 - w / 2 - 6) + wob(i).dx
        let y = sy * (size.height / 2 - h / 2 - 4) + wob(i).dy
        return inside(.init(x: x, y: y, scale: scale, angle: wob(i).ring, opacity: 1), size, post)
    }

    /// The end: every photo laid out to fill the screen, as big as it can be with
    /// neighbors only just overlapping. The layout is picked for this week's photos
    /// on this screen (see `CollageLayout`).
    private func collage(_ i: Int, in size: CGSize, post: Post) -> Placement.Spot {
        let layout = collageLayout(size)
        guard let place = layout.places[i] else { return .init(x: 0, y: 0, scale: 0.4, angle: 0, opacity: 1) }
        return inside(.init(x: place.x + wob(i).dx * 0.4, y: place.y + wob(i).dy * 0.4,
                            scale: layout.scale, angle: wob(i).collage, opacity: 1), size, post)
    }

    private func collageLayout(_ size: CGSize) -> CollageLayout {
        let key = "\(Int(size.width))x\(Int(size.height))-\(posts.count)"
        if memo.key != key || memo.layout == nil {
            memo.key = key
            memo.layout = CollageLayout(size: size, cardWidth: cardWidth(size),
                                        heights: posts.map { cardHeight(size, $0) })
        }
        return memo.layout!
    }

    /// Who sits on top where cards overlap. A card's caption is along its bottom and
    /// only tape is along its top, so upper rows lie over lower ones (captions stay
    /// readable); side by side, a card with a caption goes over one without.
    private func layer(_ i: Int, in size: CGSize) -> Double {
        if i == current { return 100 }
        guard finished, let place = collageLayout(size).places[i] else { return Double(i) }
        return Double(10 - place.row) * 10 + (posts[i].caption.isEmpty ? 0 : 5) + Double(i) * 0.1
    }

    /// Pull a spot back in so the whole tilted card, tape included, stays inside the photo box.
    private func inside(_ spot: Placement.Spot, _ size: CGSize, _ post: Post) -> Placement.Spot {
        let w = cardWidth(size) * spot.scale, h = cardHeight(size, post) * spot.scale
        let a = abs(spot.angle) * .pi / 180
        let halfW = (w * cos(a) + h * sin(a)) / 2
        let halfH = (w * sin(a) + h * cos(a)) / 2
        let tape = 16 * spot.scale                       // the tape sticks up above the frame
        var s = spot
        s.x = min(max(s.x, -size.width / 2 + halfW), size.width / 2 - halfW)
        s.y = min(max(s.y, -size.height / 2 + halfH + tape), size.height / 2 - halfH)
        return s
    }

    /// Three across the top fit the width with a slight overlap, and three down the side fit the height.
    private func tossedScale(_ size: CGSize) -> CGFloat {
        let tallest = posts.map { cardHeight(size, $0) }.max() ?? cardWidth(size)
        let across = (size.width + 24) / (3 * cardWidth(size))
        let down = (size.height + 18) / (3 * tallest)
        return min(across, down, 0.45)
    }

    private func cardWidth(_ size: CGSize) -> CGFloat { min(size.width * 0.74, 330) }

    /// Photos taller than 4:3 are trimmed, so every card fits on the screen.
    private func shownAspect(_ post: Post) -> CGFloat { min(max(post.aspect, 0.6), 1.3) }

    private func cardHeight(_ size: CGSize, _ post: Post) -> CGFloat {
        (cardWidth(size) - 28) * shownAspect(post) + 76
    }

    // MARK: pieces

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(finished ? "your week on replay" : "your week").font(PhFont.bold(26))
                    .contentTransition(.opacity)
                    .animation(.easeOut(duration: 0.25), value: finished)
                Text(range).font(PhFont.mono(13)).opacity(0.75)
            }
            Spacer()
            Text("\(min(max(current + 1, 1), posts.count))/\(posts.count)")
                .font(PhFont.mono(14)).opacity(finished ? 0 : 0.75)
                .contentTransition(.numericText())
                .animation(.easeOut(duration: 0.2), value: current)
            Button(action: done) {
                Image(systemName: "xmark").font(.system(size: 16, weight: .medium))
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(theme.card))
                    .overlay(Circle().strokeBorder(theme.ink, lineWidth: Metrics.line))
            }
            .buttonStyle(SquishStyle())
            .accessibilityLabel("close")
            .padding(.leading, 8)
        }
        .foregroundStyle(theme.ink)
        .padding(.horizontal, Metrics.margin).padding(.top, 8)
    }

    /// "nov 10 – 16" (or "nov 28 – dec 4").
    private var range: String {
        guard let first = posts.first?.day.date,
              let start = Calendar.recapWeek.dateInterval(of: .weekOfYear, for: first)?.start,
              let end = Calendar.recapWeek.date(byAdding: .day, value: 6, to: start) else { return "" }
        let sameMonth = Calendar.recapWeek.isDate(start, equalTo: end, toGranularity: .month)
        let a = start.formatted(.dateTime.month(.abbreviated).day())
        let b = sameMonth ? end.formatted(.dateTime.day()) : end.formatted(.dateTime.month(.abbreviated).day())
        return "\(a) – \(b)".lowercased()
    }

    /// The same taped-down instant photo as opening a post.
    private func card(_ post: Post) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            photo(post)
                .aspectRatio(1 / shownAspect(post), contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(theme.ink, lineWidth: Metrics.line))
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(post.day.date.formatted(.dateTime.weekday(.abbreviated)).lowercased())
                    .font(PhFont.bold(17))
                Text(post.day.short).font(PhFont.mono(13)).opacity(0.75)
                Spacer(minLength: 0)
            }
            Text(post.caption.isEmpty ? " " : post.caption)
                .font(PhFont.body(15)).lineLimit(1)
                .opacity(post.caption.isEmpty ? 0 : 1)
        }
        .foregroundStyle(theme.ink)
        .padding(.horizontal, 14).padding(.top, 16).padding(.bottom, 14)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous).fill(theme.bg)
                .shadow(color: theme.ink.opacity(0.14), radius: 12, y: 6)
        )
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(theme.ink, lineWidth: 1.5))
        .overlay(alignment: .top) { WashiTape().offset(y: -15).rotationEffect(.degrees(-4)) }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func photo(_ post: Post) -> some View {
        let tint = post.tint ?? theme.photoTint
        if let image = images[post.id] ?? post.image {
            tint.overlay { Image(uiImage: image).resizable().scaledToFill() }
        } else {
            tint.overlay { CachedImage(url: post.fullURL) { CachedImage(url: post.thumbURL) } }
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Button(action: replay) {
                Image(systemName: "arrow.counterclockwise").font(.system(size: 17, weight: .medium))
                    .foregroundStyle(theme.ink)
                    .frame(width: 52, height: 52)
                    .background(Circle().fill(theme.card))
                    .overlay(Circle().strokeBorder(theme.ink, lineWidth: Metrics.line))
            }
            .buttonStyle(SquishStyle())
            .accessibilityLabel("replay")

            Button(action: done) {
                HStack(spacing: 8) {
                    Text("on to the next week")
                    Image(systemName: "arrow.right").font(.system(size: 17, weight: .semibold))
                }
            }
            .buttonStyle(PrimaryButtonStyle())
        }
        .padding(.horizontal, Metrics.margin).padding(.bottom, 8)
    }
}

/// Moves, shrinks, tilts and fades a card, all from one value so it animates as one.
private struct Placement: ViewModifier {
    struct Spot { var x, y, scale: CGFloat; var angle: Double; var opacity: Double }
    let spot: Spot
    func body(content: Content) -> some View {
        content
            .rotationEffect(.degrees(spot.angle))
            .scaleEffect(spot.scale)
            .offset(x: spot.x, y: spot.y)
            .opacity(spot.opacity)
    }
}

/// Remembers the end layout so it's worked out once, not on every frame.
private final class CollageMemo {
    var key = ""
    var layout: CollageLayout?
}

/// Lays the end-of-recap photos out in rows to fill the box.
///
/// Tries every way of splitting them into rows (1 to 3 per row, depending on what
/// fits this screen's width) and every way of sharing the photos between those rows,
/// keeping the one where the photos come out biggest. Each row is only as tall as its
/// tallest photo, so tall photos end up sharing a row and short ones too, which cuts
/// the overlap. Among equally good layouts it keeps the one closest to day order.
struct CollageLayout {
    struct Place { var x, y: CGFloat; var row: Int }
    private(set) var places: [Int: Place] = [:]
    private(set) var scale: CGFloat = 0.4

    /// How much neighbors may overlap, in points (a little, on purpose).
    static let overlap: CGFloat = 14
    /// Tape sticking up above each card.
    static let tape: CGFloat = 16

    init(size: CGSize, cardWidth: CGFloat, heights: [CGFloat]) {
        let n = heights.count
        guard n > 0 else { return }
        // wider screens fit 3 across; phones mostly 2, with 3 only in a row of short ones
        let widest = size.width >= 600 ? 4 : 3
        var best: (score: CGFloat, scale: CGFloat, rows: [[Int]])?

        for plan in Self.plans(n, maxPerRow: widest) {
            Self.share(Array(0..<n), into: plan) { rows in
                let across = CGFloat(rows.map(\.count).max() ?? 1)
                let fitW = (size.width + Self.overlap * (across - 1)) / (across * cardWidth)
                let tall = rows.reduce(CGFloat(0)) { sum, row in sum + (row.map { heights[$0] }.max() ?? 0) + Self.tape }
                let fitH = (size.height + Self.overlap * CGFloat(rows.count - 1)) / tall
                let scale = min(fitW, fitH, 0.92) * 0.97          // a touch of room for the tilt
                // keep close to day order: how far each photo moved from its place
                let order = rows.flatMap { $0 }
                let moved = order.enumerated().reduce(0) { $0 + abs($1.offset - $1.element) }
                let score = scale - CGFloat(moved) * 0.002
                if best == nil || score > best!.score { best = (score, scale, rows) }
            }
        }
        guard let best else { return }
        scale = best.scale

        // rows top to bottom, each as tall as its tallest photo; spare room goes between them
        let rowH = best.rows.map { row in ((row.map { heights[$0] }.max() ?? 0) + Self.tape) * scale }
        let spare = (size.height - rowH.reduce(0, +)) / CGFloat(best.rows.count + 1)
        var top = -size.height / 2 + max(spare, -Self.overlap / 2)
        for (r, row) in best.rows.enumerated() {
            let slotW = size.width / CGFloat(row.count)
            for (c, i) in row.enumerated() {
                places[i] = Place(x: -size.width / 2 + slotW * (CGFloat(c) + 0.5),
                                  y: top + rowH[r] / 2 + Self.tape * scale / 2, row: r)
            }
            top += rowH[r] + (spare > 0 ? spare : -Self.overlap)
        }
    }

    /// Every way to split n photos into rows of 1...maxPerRow, at most 4 rows,
    /// no row more than one photo wider than another (keeps it tidy).
    private static func plans(_ n: Int, maxPerRow: Int) -> [[Int]] {
        var out: [[Int]] = []
        func go(_ left: Int, _ rows: [Int]) {
            if left == 0 {
                if let lo = rows.min(), let hi = rows.max(), hi - lo <= 1 { out.append(rows) }
                return
            }
            guard rows.count < 4 else { return }
            for k in 1...min(maxPerRow, left) { go(left - k, rows + [k]) }
        }
        go(n, [])
        return out
    }

    /// Every way to deal the photos (kept in day order inside a row) into rows of these sizes.
    private static func share(_ items: [Int], into plan: [Int], _ visit: ([[Int]]) -> Void) {
        func go(_ r: Int, _ left: [Int], _ rows: [[Int]]) {
            if r == plan.count { visit(rows); return }
            for pick in combos(left, plan[r]) {
                go(r + 1, left.filter { !pick.contains($0) }, rows + [pick])
            }
        }
        go(0, items, [])
    }

    private static func combos(_ items: [Int], _ k: Int) -> [[Int]] {
        if k == 0 { return [[]] }
        guard items.count >= k else { return [] }
        let head = items[0], rest = Array(items.dropFirst())
        return combos(rest, k - 1).map { [head] + $0 } + combos(rest, k)
    }
}

/// True while the cat stretch plays at launch (set in `ThemedRoot`).
private struct IntroPlayingKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var introPlaying: Bool {
        get { self[IntroPlayingKey.self] }
        set { self[IntroPlayingKey.self] = newValue }
    }
}

extension Calendar {
    /// Recap weeks run Monday to Sunday everywhere, so the recap of the week that just
    /// ended shows on Monday (the phone's own calendar starts weeks on Sunday in the US).
    static var recapWeek: Calendar {
        var cal = Calendar.current
        cal.firstWeekday = 2      // Monday
        cal.minimumDaysInFirstWeek = 4
        return cal
    }
}
