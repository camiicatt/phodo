import SwiftUI

/// "12 ♥ · 4 saves · 6 friends" — totals only, never who.
struct StatsRow: View {
    @Environment(\.theme) private var theme
    let stats: ProfileStats

    var body: some View {
        HStack(spacing: 18) {
            stat("\(stats.likes)", "♥ loves")
            stat("\(stats.saves)", stats.saves == 1 ? "save" : "saves")
            stat("\(stats.friends)", stats.friends == 1 ? "friend" : "friends")
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private func stat(_ number: String, _ label: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(number).font(PhFont.bold(20)).foregroundStyle(theme.ink)
            Text(label).font(PhFont.mono(13)).foregroundStyle(theme.softInk)
        }
    }
}

/// Someone else's profile: what you're allowed to see of their posts,
/// their public boards, totals, and add / accept friend.
struct PersonProfileView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss

    let person: Person
    @State private var full: Person?
    @State private var managingFriend = false
    @State private var friendTaps = 0        // a little tap you feel when you add someone
    @State private var friendSheetHeight: CGFloat = 190
    @State private var posts: [Post] = []
    @State private var boards: [Board] = []
    @State private var boardPosts: [UUID: Post] = [:]
    @State private var stats = ProfileStats()
    @State private var mode = 0              // 0 pics, 1 journal, 2 scrapbooks
    @State private var openDay: OpenDay?
    @State private var selectedBoard: UUID?
    @State private var loading = true

    private var shown: Person { full ?? person }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Spacer()
                    Button("done") { dismiss() }.font(PhFont.bold(17))
                }
                ProfileCover(person: shown, stats: stats, kaomoji: shown.face,
                             trim: PixelTrim(rawValue: shown.nameTrim),
                             note: shown.location, bio: shown.bio) {
                    // friend button up top, the bell underneath it (bottom right of the header)
                    VStack(alignment: .trailing, spacing: 22) {
                        friendButton
                        if store.status(of: person.id) == .friends { BellButton(person: shown, size: 32) }
                    }
                }
                if store.status(of: person.id) == .friends && !store.hasBell(person.id) {
                    Text("pings off for @\(shown.username). tap the bell to turn them back on")
                        .font(PhFont.mono(12)).foregroundStyle(theme.softInk)
                }
                NotebookTabs(tabs: [("photo.on.rectangle", "pics"), ("calendar", "journal"), ("book.closed", "scrapbooks")],
                             selection: $mode)

                if loading {
                    ProgressView().frame(maxWidth: .infinity)
                } else if mode != 2 {
                    if posts.isEmpty {
                        Text(store.status(of: person.id) == .friends
                             ? "nothing posted yet"
                             : "add @\(shown.username) to see their friends-only posts")
                            .font(PhFont.mono(14)).foregroundStyle(theme.softInk)
                    } else if mode == 1 {
                        // only the days with posts you're allowed to see light up
                        JournalCalendar(posts: posts) { openDay = OpenDay(day: $0) }
                    } else {
                        Masonry(items: posts, weight: { ($0.hasPhoto ? $0.aspect : 0.2) + 0.35 }) { post in
                            PostCard(post: post, showDate: true)
                        }
                    }
                } else {
                    boardsSection
                }
            }
            .foregroundStyle(theme.ink)
            .padding(.top, 20).padding(.bottom, 24)
        }
        .inkScrollBar()
        .phodoPage()
        .sheet(isPresented: $managingFriend) {
            FriendOptionsSheet(person: shown, height: $friendSheetHeight) {
                Task { await store.removeConnection(person.id) }
            }
            .environment(\.theme, theme)
            .presentationDetents([.height(friendSheetHeight)])
            .presentationBackground(theme.bg)
        }
        .sheet(item: $openDay) { open in
            DaySheet(day: open.day, posts: posts).environment(\.theme, theme).presentationDetents([.large])
        }
        .holdMenuHost()
        // here, not on the button: the button turns into "request sent" right away
        .sensoryFeedback(.impact(weight: .light, intensity: 0.8), trigger: friendTaps)
        .task { await load() }
    }

    @ViewBuilder
    private var friendButton: some View {
        switch store.status(of: person.id) {
        // every state is a fixed-size circle icon, so a long name can't squeeze it
        // into an empty box (text pills got crushed to nothing next to long names)
        case nil:
            Button {
                friendTaps += 1
                Task { await store.addFriend(shown) }
            } label: { friendCircle("person.badge.plus", filled: true) }
                .buttonStyle(SquishStyle())
                .accessibilityLabel("add friend")
        case .outgoing:
            Button { Task { await store.removeConnection(person.id) } } label: { friendCircle("person.badge.clock") }
                .buttonStyle(SquishStyle())
                .accessibilityLabel("request sent. tap to cancel")
        case .incoming:
            Button { Task { await store.accept(person.id); await load() } } label: { friendCircle("person.fill.checkmark", filled: true) }
                .buttonStyle(SquishStyle())
                .accessibilityLabel("accept friend request")
        case .friends:
            Button { managingFriend = true } label: { friendCircle("person.fill.checkmark") }
                .buttonStyle(SquishStyle())
                .accessibilityLabel("friends. options")
        }
    }

    private func friendCircle(_ symbol: String, filled: Bool = false) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 13, weight: .regular))
            .foregroundStyle(filled ? theme.bg : theme.ink)
            .frame(width: 32, height: 32)
            .background(Circle().fill(filled ? theme.ink : theme.card))
            .overlay(Circle().strokeBorder(theme.ink, lineWidth: Metrics.line))
            .fixedSize()
    }


    @ViewBuilder
    private var boardsSection: some View {
        if boards.isEmpty {
            Text("no public scrapbooks").font(PhFont.mono(14)).foregroundStyle(theme.softInk)
        } else {
            let board = boards.first { $0.id == selectedBoard } ?? boards[0]
            let items = board.postIDs.compactMap { boardPosts[$0] }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(boards) { b in
                        Button { selectedBoard = b.id } label: { TagChip(text: "#\(b.name)", selected: b.id == board.id) }
                            .buttonStyle(SquishStyle())
                    }
                }
                .padding(1)
            }
            if items.isEmpty {
                Text("nothing you can see in here yet").font(PhFont.mono(14)).foregroundStyle(theme.softInk)
            } else {
                Masonry(items: items, weight: { ($0.hasPhoto ? $0.aspect : 0.2) + 0.4 }) { post in
                    PostCard(post: post, showAuthor: true)
                }
            }
        }
    }

    private func load() async {
        async let f = store.profile(of: person.id)
        async let p = store.posts(by: person.id)
        async let b = store.publicBoards(of: person.id)
        async let s = store.stats(for: person.id)
        full = await f
        posts = await p
        boards = await b
        stats = await s
        // posts inside their public boards (only the ones I'm allowed to see come back)
        let saved = await store.posts(ids: Array(Set(boards.flatMap(\.postIDs))))
        boardPosts = Dictionary(saved.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        await store.noteLikes(for: posts + saved)
        loading = false
    }
}

/// Tapping "friends ✓" on someone's profile: a small sheet in phodo's style
/// (instead of the system menu) with the option to remove them.
private struct FriendOptionsSheet: View {
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    let person: Person
    @Binding var height: CGFloat
    let remove: () -> Void
    @State private var sure = false

    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 12) {
                Avatar(person: person, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text("@\(person.username)").font(PhFont.bold(20))
                    Text(sure ? "you'll stop seeing each other's friends-only posts"
                              : "you two are friends ☾")
                        .font(PhFont.mono(12)).foregroundStyle(theme.softInk)
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 22)

            if sure {
                Button("yes, remove @\(person.username)") { remove(); dismiss() }
                    .buttonStyle(PrimaryButtonStyle())
                Button("never mind") { withAnimation(.snappy) { sure = false } }
                    .font(PhFont.mono(14)).foregroundStyle(theme.softInk)
            } else {
                Button("remove friend") { withAnimation(.snappy) { sure = true } }
                    .buttonStyle(OutlineButtonStyle())
                Button("cancel") { dismiss() }
                    .font(PhFont.mono(14)).foregroundStyle(theme.softInk)
            }
        }
        .foregroundStyle(theme.ink)
        .padding(.horizontal, Metrics.margin)
        .padding(.bottom, 12)
        // the sheet is exactly as tall as what's in it
        .background(GeometryReader { geo in
            Color.clear
                .onAppear { height = geo.size.height }
                .onChange(of: geo.size.height) { _, h in height = h }
        })
        .frame(maxHeight: .infinity, alignment: .top)
        .sensoryFeedback(.warning, trigger: sure) { _, now in now }
    }
}

/// The compact friend button on someone's profile (add / requested / accept / friends).
private struct ProfilePill: View {
    @Environment(\.theme) private var theme
    let text: String
    var filled = false
    var chevron = false

    var body: some View {
        HStack(spacing: 6) {
            Text(text)
            if chevron { Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold)) }
        }
        .font(PhFont.bold(14))
        .foregroundStyle(filled ? theme.bg : theme.ink)
        .padding(.horizontal, 14).frame(height: 32)
        .background(Pill().fill(filled ? theme.ink : theme.card))
        .overlay(Pill().strokeBorder(theme.ink, lineWidth: Metrics.line))
        .contentShape(Pill())
    }
}
