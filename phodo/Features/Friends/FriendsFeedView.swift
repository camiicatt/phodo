import SwiftUI

/// The two sides of the feed tab, left to right.
enum FeedPage: Int, CaseIterable, Identifiable {
    case friends, everyone
    var id: Int { rawValue }
    var title: String { self == .friends ? "friends" : "everyone" }
}

/// Tab 1: your friends' posts from the last day, and a swipe away, posts shared with
/// "everyone". Opens on friends (or on everyone, if you haven't added anyone yet).
struct FriendsFeedView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.theme) private var theme
    @State private var page: FeedPage?
    /// How far across the swipe is. Only the header reads it, so the feeds don't redraw as you drag.
    @State private var swipe = FeedSwipe()
    /// "grid" = two-column masonry, "list" = one big post at a time. Set in settings.
    @AppStorage("feedStyle") private var feedStyle = "grid"
    @State private var showFriends = false
    @State private var showSearch = false
    @Environment(\.scenePhase) private var scenePhase

    init(start: FeedPage = .friends) {
        _page = State(initialValue: start)
    }

    var body: some View {
        VStack(spacing: 0) {
            FeedHeader(page: page ?? .friends, swipe: swipe, requests: store.incoming.count,
                       pick: go, search: { showSearch = true }, addFriends: { showFriends = true })
            pages
        }
        .foregroundStyle(theme.ink)
        .background(theme.bg.ignoresSafeArea())
        .tint(theme.ink)
        .sensoryFeedback(.selection, trigger: page)
        // looked at it → those posts aren't "new" anymore next time
        .onDisappear { if page == .friends { store.markFeedSeen() } }
        .onChange(of: page) { old, _ in if old == .friends { store.markFeedSeen() } }
        .onChange(of: scenePhase) { _, phase in if phase == .background && page == .friends { store.markFeedSeen() } }
        .sheet(isPresented: $showFriends) {
            FriendFinder().environment(\.theme, theme.shaded).presentationDetents([.large])
                .presentationBackground(theme.shade)
        }
        .sheet(isPresented: $showSearch) {
            SearchSheet().environment(\.theme, theme.shaded).presentationDetents([.large])
                .presentationBackground(theme.shade)
        }
    }

    private func go(_ to: FeedPage) {
        withAnimation(Motion.page) { page = to }
    }

    /// Both feeds side by side. Both stay alive, so each keeps its place when you swipe away.
    private var pages: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 0) {
                ForEach(FeedPage.allCases) { p in
                    ScrollView {
                        VStack(spacing: 18) {
                            if p == .friends { friendsFeed } else { exploreFeed }
                        }
                        .padding(.horizontal, Metrics.margin)
                        .padding(.top, 18).padding(.bottom, 24)
                    }
                    .catRefreshable { await store.load() }   // the cat circle instead of the grey spinner
                    .inkScrollBar(outset: 0)
                    .nappingCat("CatLoaf", width: 160, inset: Metrics.margin,
                                when: (p == .friends ? store.feed : store.explore).isEmpty)
                    .containerRelativeFrame(.horizontal)
                    .id(p)
                    .accessibilityHidden(page != p)
                }
            }
            .scrollTargetLayout()
            .onGeometryChange(for: CGFloat.self) { g in
                // 0 on friends, 1 on everyone, in between while swiping
                let one = g.size.width / CGFloat(FeedPage.allCases.count)
                return one > 0 ? -g.frame(in: .named("feedPages")).minX / one : 0
            } action: { swipe.progress = min(max($0, 0), 1) }
        }
        .coordinateSpace(.named("feedPages"))
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $page)
        .scrollIndicators(.hidden)
    }

    @ViewBuilder
    private var friendsFeed: some View {
        if store.feed.isEmpty && store.friends.isEmpty {
            emptyState(title: "it's quiet in here", note: nil,
                       button: "find friends") { showFriends = true }
            toEveryone
        } else if store.feed.isEmpty {
            emptyState(title: "no one's posted yet", note: "you go first ✌︎", button: nil) {}
            toEveryone
        } else {
            posts(store.feed)
            endNote("that's everyone ✌︎", "go touch grass")
            toEveryone
        }
    }

    /// Caught up with your friends → slide over to everyone else, if you want to.
    @ViewBuilder
    private var toEveryone: some View {
        if !store.explore.isEmpty {
            Button { go(.everyone) } label: {
                HStack(spacing: 8) {
                    Text("see what everyone's up to")
                    Image(systemName: "arrow.right").font(.system(size: 14, weight: .regular))
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(OutlineButtonStyle())
        }
    }

    @ViewBuilder
    private var exploreFeed: some View {
        if store.friends.isEmpty { addFriendsNudge }
        if store.explore.isEmpty {
            emptyState(title: "nothing here yet",
                       note: nil, button: nil) {}
        } else {
            posts(store.explore)
            endNote("that's all for now", "hold a post to save it or add someone")
        }
    }

    /// New here: this is the page you land on, so point at the better half.
    private var addFriendsNudge: some View {
        Button { showFriends = true } label: {
            HStack(spacing: 12) {
                Text("add your people").font(PhFont.bold(18))
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 14, weight: .light)).foregroundStyle(theme.softInk)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous).fill(theme.card))
            .overlay(RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous)
                .strokeBorder(theme.ink, lineWidth: Metrics.line))
            .contentShape(Rectangle())
        }
        .buttonStyle(SquishStyle())
    }

    /// Grid (masonry, two columns) or list (one big post at a time), per the toggle.
    @ViewBuilder
    private func posts(_ items: [Post]) -> some View {
        if feedStyle == "list" {
            LazyVStack(spacing: 28) {
                ForEach(items) { post in PostCard(post: post, showAuthor: true, large: true) }
            }
        } else {
            Masonry(items: items, weight: { ($0.hasPhoto ? $0.aspect : 0.2) + 0.45 }) { post in
                PostCard(post: post, showAuthor: true)
            }
        }
    }

    private func emptyState(title: String, note: String?, button: String?, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(PhFont.bold(24))
            if let note { Text(note).font(PhFont.mono(14)).foregroundStyle(theme.softInk) }
            if let button {
                Button(button, action: action).buttonStyle(PrimaryButtonStyle()).padding(.top, 10)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func endNote(_ title: String, _ note: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            InkLine()
            Text(title).font(PhFont.bold(24)).padding(.top, 10)
            Text(note).font(PhFont.mono(14)).foregroundStyle(theme.softInk)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Where the sideways swipe is: 0 = friends, 1 = everyone.
@MainActor @Observable
final class FeedSwipe {
    var progress: CGFloat = 0
}

/// "friends  everyone" in big type, staying put while the feeds slide underneath. The
/// words fade and the line under them moves with your finger, so the swipe shows itself.
private struct FeedHeader: View {
    @Environment(\.theme) private var theme
    let page: FeedPage
    let swipe: FeedSwipe
    let requests: Int
    let pick: (FeedPage) -> Void
    let search: () -> Void
    let addFriends: () -> Void
    @State private var widths: [FeedPage: CGFloat] = [:]

    private let gap: CGFloat = 16

    var body: some View {
        let t = swipe.progress
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                HStack(spacing: gap) {
                    ForEach(FeedPage.allCases) { p in
                        let near = p == .friends ? 1 - t : t       // 1 = this page is showing
                        Button { pick(p) } label: {
                            Text(p.title).font(PhFont.title(27)).lineLimit(1).fixedSize()
                                .opacity(0.38 + 0.62 * near)
                                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { widths[p] = $0 }
                                .frame(minHeight: 52)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(SquishStyle())
                        .accessibilityAddTraits(page == p ? .isSelected : [])
                    }
                }
                Spacer(minLength: 0)
                IconButton(symbol: "magnifyingglass", action: search)
                    .accessibilityLabel("search tags and people")
                IconButton(symbol: "person.badge.plus", badge: requests, action: addFriends)
                    .accessibilityLabel(requests == 0 ? "add friends" : "add friends, \(requests) requests")
            }
            .padding(.top, 10).padding(.bottom, 8)
            InkLine()
                .overlay(alignment: .bottomLeading) {
                    let a = widths[.friends] ?? 0, b = widths[.everyone] ?? 0
                    Rectangle().fill(theme.ink)
                        .frame(width: a + (b - a) * t, height: 4)
                        .offset(x: (a + gap) * t)
                }
        }
        .foregroundStyle(theme.ink)
        .padding(.horizontal, Metrics.margin)
        // the same darker band as the other screens' headers, up under the status bar
        .background { theme.sunken.padding(.top, -400) }
    }
}

/// Add friends: search by @username, answer requests, see who you may know, invite people.
/// The friends you already have live in `FriendsSheet`, off your profile.
struct FriendFinder: View {
    @Environment(AppStore.self) private var store
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [Person] = []
    @State private var searching = false
    @State private var viewing: Person?
    @State private var suggested: [Suggestion] = []
    /// Requests seen while this is open, so one you accept stays put and says "friends ✓".
    @State private var asked: Set<UUID> = []

    private var requests: [Connection] {
        store.connections.filter { $0.status == .incoming || ($0.status == .friends && asked.contains($0.id)) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Text("add friends").font(PhFont.title(34))
                    Spacer()
                    Button("done") { dismiss() }.font(PhFont.bold(17))
                }

                VStack(spacing: 8) {
                    HStack {
                        Text("@").font(PhFont.body(20)).foregroundStyle(theme.softInk)
                        TextField("", text: $query, prompt: Text("find by username").foregroundStyle(theme.softInk.opacity(0.7)))
                            .font(PhFont.body(20)).textInputAutocapitalization(.never).autocorrectionDisabled()
                        if searching { ProgressView() }
                    }
                    InkLine()
                }
                .task(id: query) { await runSearch() }

                if !query.isEmpty {
                    // searching: just the results
                    if results.isEmpty && !searching {
                        Text("no one called @\(Username.clean(query)) yet").font(PhFont.mono(13)).foregroundStyle(theme.softInk)
                    }
                    ForEach(results) { person in row(person) }
                } else {
                    if !requests.isEmpty {
                        FieldLabel("asked to be friends")
                        ForEach(requests) { c in row(c.person) }
                    }

                    // still shown after you tap "add" (the button turns into "requested")
                    if !suggested.isEmpty {
                        FieldLabel("people you may know")
                        ForEach(suggested) { s in
                            row(s.person, note: s.mutual == 1 ? "1 mutual friend" : "\(s.mutual) mutual friends")
                        }
                    }

                    let shown = Set(suggested.map(\.person.id))
                    let waiting = store.connections.filter { $0.status == .outgoing && !shown.contains($0.id) }
                    if !waiting.isEmpty {
                        FieldLabel("waiting on them")
                        ForEach(waiting) { c in row(c.person) }
                    }
                }
            }
            .foregroundStyle(theme.ink)
            .padding(.top, 24).padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .inkScrollBar()
        .phodoPage()
        // always there at the bottom while the list scrolls under it
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 12) {
                InkLine()
                ShareLink(item: URL(string: "https://phodo.app")!,
                          message: Text("add me on phodo, i'm @\(store.me.username) 🐈 one pic a day, just for your people")) {
                    Text("invite people to phodo").frame(maxWidth: .infinity)
                }
                .buttonStyle(OutlineButtonStyle())
            }
            .padding(.horizontal, Metrics.margin)
            .padding(.bottom, 8)
            .background(theme.bg.ignoresSafeArea())
        }
        .onChange(of: store.incoming.map(\.id), initial: true) { _, ids in asked.formUnion(ids) }
        .task {
            await store.refreshConnections()
            suggested = await store.suggestions()
        }
        .sheet(item: $viewing) { PersonProfileView(person: $0).environment(\.theme, theme) }
    }

    private func row(_ person: Person, note: String? = nil) -> some View {
        PersonRow(person: person, note: note) { viewing = $0 }
    }

    private func runSearch() async {
        let q = Username.clean(query)
        guard !q.isEmpty else { results = []; return }
        try? await Task.sleep(for: .milliseconds(300))   // wait until they stop typing
        guard !Task.isCancelled else { return }
        searching = true
        results = await store.search(q)
        searching = false
    }
}

/// @name + their add / requested / accept / friends button. Tap the name for their profile.
struct PersonRow: View {
    @Environment(AppStore.self) private var store
    @Environment(\.theme) private var theme
    let person: Person
    var note: String? = nil
    let open: (Person) -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button { open(person) } label: {
                HStack(spacing: 12) {
                    Avatar(person: person, size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("@\(person.username)").font(PhFont.bold(17))
                        if let note {
                            Text(note).font(PhFont.mono(13)).foregroundStyle(theme.softInk)
                        } else if !person.displayName.isEmpty && person.displayName != person.username {
                            Text(person.displayName).font(PhFont.mono(13)).foregroundStyle(theme.softInk)
                        }
                    }
                }
            }
            .buttonStyle(.plain)
            Spacer()
            action
        }
    }

    @ViewBuilder
    private var action: some View {
        switch store.status(of: person.id) {
        case nil:
            Button { Task { await store.addFriend(person) } } label: { TagChip(text: "add", selected: true) }
                .buttonStyle(SquishStyle())
        case .outgoing:
            Button { Task { await store.removeConnection(person.id) } } label: { TagChip(text: "requested") }
                .buttonStyle(SquishStyle()).accessibilityHint("cancels the request")
        case .incoming:
            HStack(spacing: 6) {
                Button { Task { await store.accept(person.id) } } label: { TagChip(text: "accept", selected: true) }
                Button { Task { await store.removeConnection(person.id) } } label: { TagChip(text: "✕", dashed: true) }
                    .accessibilityLabel("decline")
            }
            .buttonStyle(.plain)
        case .friends:
            HStack(spacing: 6) {
                BellButton(person: person).scaleEffect(0.85)   // on by default; tap to mute their posts
                Menu {
                    Button("remove friend", role: .destructive) { Task { await store.removeConnection(person.id) } }
                } label: { TagChip(text: "friends ✓") }
            }
        }
    }
}
