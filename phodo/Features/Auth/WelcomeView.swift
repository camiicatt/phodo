import SwiftUI

/// Everything before you're signed in: what phodo is, then sign in. The intro shows
/// until someone taps "get started"; after that, signing out goes straight to sign-in.
struct SignedOutView: View {
    @Environment(AppStore.self) private var store
    @AppStorage("seenWelcome") private var seenWelcome = false

    var body: some View {
        Group {
            // a message to show (a bad email link, "your account is deleted") lives on the sign-in page
            if seenWelcome || store.loadError != nil {
                AuthView { withAnimation(Motion.page) { store.loadError = nil; seenWelcome = false } }
                    .transition(.pageSlide(1))
            } else {
                WelcomeView { withAnimation(Motion.page) { seenWelcome = true } }
                    .transition(.pageSlide(-1))
            }
        }
    }
}

/// What phodo is, in four cards you swipe through. "get started" is always there,
/// so nobody has to sit through it.
struct WelcomeView: View {
    @Environment(\.theme) private var theme
    let start: () -> Void
    @State private var page: Int? = 0

    private struct Card { let title: String; let note: String }
    private let cards = [
        Card(title: "one pic\na day",
             note: "something small from your day. no streaks."),
        Card(title: "just for\nyour people",
             note: "friends, everyone, or just you. you pick who sees it."),
        Card(title: "make a\nscrapbook", note: "save pics you love, yours or a friend's."),
        Card(title: "then look\nback on it",
             note: "your week plays back every monday."),
    ]

    var body: some View {
        VStack(spacing: 0) {
            Text("phodo").font(PhFont.title(34))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Metrics.margin).padding(.top, 12)
                .accessibilityAddTraits(.isHeader)

            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(cards.indices, id: \.self) { i in
                        VStack(alignment: .leading, spacing: 14) {
                            WelcomeArt(page: i)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .accessibilityHidden(true)
                            Text(cards[i].title).font(PhFont.title(46))
                                .lineLimit(2).minimumScaleFactor(0.7)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(cards[i].note).font(PhFont.mono(15)).foregroundStyle(theme.softInk)
                                .lineSpacing(3)
                                // same height on every card, so the titles line up as you swipe
                                .frame(maxWidth: .infinity, minHeight: 48, alignment: .topLeading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.horizontal, Metrics.margin)
                        .readableWidth(560)
                        .containerRelativeFrame(.horizontal)
                        .id(i)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $page)
            .scrollIndicators(.hidden)

            VStack(spacing: 18) {
                HStack(spacing: 8) {
                    ForEach(cards.indices, id: \.self) { i in
                        Capsule().fill(theme.ink.opacity(i == page ? 1 : 0.25))
                            .frame(width: i == page ? 22 : 8, height: 8)
                    }
                }
                .animation(Motion.slide, value: page)
                .accessibilityHidden(true)
                Button("get started", action: start).buttonStyle(PrimaryButtonStyle())
                Button("i already have an account", action: start)
                    .font(PhFont.mono(15)).foregroundStyle(theme.ink)
                    .frame(minHeight: 44)
            }
            .padding(.horizontal, Metrics.margin).padding(.top, 14).padding(.bottom, 4)
            .readableWidth(560)
        }
        .foregroundStyle(theme.ink)
        .background(theme.bg.ignoresSafeArea())
        .tint(theme.ink)
        .sensoryFeedback(.selection, trigger: page)
    }
}

/// The picture on each card: real pics as taped-down instant photos in the theme's colors.
/// (Assets: Intro…, square crops with no location info.)
private struct WelcomeArt: View {
    @Environment(\.theme) private var theme
    let page: Int

    var body: some View {
        GeometryReader { geo in
            let w = min(geo.size.width, geo.size.height * 0.95)
            ZStack {
                switch page {
                case 0:
                    card("IntroCoffee", "slow morning", w * 0.66).rotationEffect(.degrees(-4))
                case 1:
                    // the top pic lies over the lower two, so every caption shows
                    card("IntroSunset", "last swim", w * 0.44).rotationEffect(.degrees(-6)).offset(x: -w * 0.25, y: w * 0.2)
                    card("IntroGlass", "look up", w * 0.44).rotationEffect(.degrees(5)).offset(x: w * 0.25, y: w * 0.22)
                    card("IntroFriends", "us ✌︎", w * 0.48).rotationEffect(.degrees(-2)).offset(y: -w * 0.2)
                case 2:
                    scrapbook(w * 0.84).rotationEffect(.degrees(-2))
                default:
                    // thursday's missing on purpose: skipping a day is fine
                    let week = [("IntroCoffee", "mon"), ("IntroGlass", "tue"), ("IntroFood", "wed"),
                                ("IntroFriends", "fri"), ("IntroSunset", "sat")]
                    let tilts: [Double] = [-6, 3, 7, 5, -4]
                    ForEach(week.indices, id: \.self) { i in
                        card(week[i].0, week[i].1, w * 0.33).rotationEffect(.degrees(tilts[i]))
                            .offset(x: (i < 3 ? CGFloat(i - 1) : CGFloat(i) - 3.5) * w * 0.34,
                                    y: (i < 3 ? -1 : 1) * w * 0.22)
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    /// An open scrapbook page: its tags along the top, pics stuck in at angles.
    private func scrapbook(_ width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: width * 0.07) {
            HStack(spacing: 8) {
                TagChip(text: "#food", selected: true)
                TagChip(text: "#trips")
                TagChip(text: "+ new", dashed: true)
            }
            .fixedSize()
            HStack(alignment: .top, spacing: width * 0.05) {
                card("IntroFood", "worth the line", width * 0.42).rotationEffect(.degrees(-3))
                card("IntroCafe", "coffee run", width * 0.42).rotationEffect(.degrees(4)).offset(y: width * 0.07)
            }
            .frame(maxWidth: .infinity)
        }
        .padding(width * 0.06).padding(.bottom, width * 0.06)
        .frame(width: width)
        .background(RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous).fill(theme.sunken))
        .overlay(RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous)
            .strokeBorder(theme.ink, lineWidth: Metrics.line))
    }

    private func card(_ pic: String, _ caption: String, _ width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: width * 0.05) {
            PhotoTile(image: UIImage(named: pic))
            Text(caption).font(PhFont.mono(max(11, width * 0.075))).lineLimit(1)
        }
        .padding(width * 0.06)
        .frame(width: width)
        .background(RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous).fill(theme.card))
        .overlay(RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous)
            .strokeBorder(theme.ink, lineWidth: Metrics.line))
        .overlay(alignment: .top) {
            WashiTape().scaleEffect(min(1, width / 200)).offset(y: -14).rotationEffect(.degrees(-4))
        }
    }
}
