import SwiftUI
import UserNotifications

/// App-wide state. Screens read from here and call its methods; it talks to the
/// backend through `AccountService`, `PostService` and `SocialService`
/// (Supabase if configured, otherwise in-memory mocks).
@MainActor
@Observable
final class AppStore {
    enum Phase: Equatable {
        case loading       // checking for a saved session
        case signedOut     // → AuthView
        case needsProfile  // signed in, no username yet → OnboardingView
        case ready         // → tabs
    }

    var phase: Phase = .loading
    var me: Person
    var myPosts: [Post] = [] {
        didSet { if isLive { SavedPosts.save(myPosts, for: me.id) } }   // so they're there at the next launch
    }
    var feed: [Post] = []          // friends, last 24h
    var explore: [Post] = []       // "everyone" posts
    var connections: [Connection] = []
    var boards: [Board] = []
    private var boardPosts: [UUID: Post] = [:]   // saved posts not already loaded elsewhere
    var liked: Set<UUID> = []                    // posts I've ♥'d
    var likeCounts: [UUID: Int] = [:]            // ♥ from others, on MY posts only
    var commentCounts: [UUID: Int] = [:]         // how many comments each loaded post has
    private(set) var commentsByPost: [UUID: [Comment]] = [:]   // loaded comment threads, so sheets open instantly
    var myStats = ProfileStats()
    var muted: Set<UUID> = []                    // friends whose "posted" pushes I turned off (rest are on)
    /// When I last looked at the friends feed; only posts after this count as "new".
    var feedSeenAt: Date = (UserDefaults.standard.object(forKey: "feedSeenAt") as? Date) ?? .distantPast
    /// New comments from other people on my posts, per post (counted on the app icon only).
    private(set) var newCommentsByPost: [UUID: Int] = [:]
    var newCommentCount: Int { newCommentsByPost.values.reduce(0, +) }
    /// When I last opened each of my posts' comments.
    private var commentsSeen: [String: Date] = [:]
    /// Comments before this never count as new (set the first time this version runs,
    /// so old comments don't all light up at once).
    private var commentsFloor: Date = .distantPast
    var loadError: String?
    private var started = false
    private var loadTask: Task<Void, Never>?   // the refresh that's running, if any
    private var lastLoaded: Date?              // when the last refresh finished

    private(set) var themeID: String
    private(set) var reminderTime: Date?

    let isLive: Bool
    private let account: AccountService
    private let service: PostService
    private let social: SocialService
    private let defaults: UserDefaults
    /// "just me" posts: kept on this phone, never uploaded unless shared later.
    private let journal = LocalJournal()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        me = SampleData.me
        if let client = Backend.client {
            isLive = true
            account = SupabaseAccountService(client: client)
            service = SupabasePostService(client: client)
            social = SupabaseSocialService(client: client)
        } else {
            isLive = false
            account = MockAccountService()
            service = MockPostService(me: SampleData.me)
            social = MockSocialService()
        }
        themeID = defaults.string(forKey: "themeID") ?? ThemePreset.lavender.id
        reminderTime = defaults.object(forKey: "reminderTime") as? Date
        commentsSeen = defaults.dictionary(forKey: "commentsSeen") as? [String: Date] ?? [:]
        if let floor = defaults.object(forKey: "commentsFloor") as? Date {
            commentsFloor = floor
        } else {
            commentsFloor = Date()
            defaults.set(commentsFloor, forKey: "commentsFloor")
        }
    }

    var theme: ThemePreset { ThemePreset.find(themeID) }
    var todaysPosts: [Post] { myPosts.filter { $0.day == .today } }
    var daysPosted: Int { Set(myPosts.map(\.day)).count }
    var friends: [Connection] { connections.filter { $0.status == .friends } }
    var incoming: [Connection] { connections.filter { $0.status == .incoming } }

    /// Exactly 5 suggestions: the tags you used most recently, topped up with
    /// everyday starters. It never grows past 5.
    var recentTags: [String] { Self.suggestedTags(from: myPosts) }

    static func suggestedTags(from posts: [Post], limit: Int = 5) -> [String] {
        let newestFirst = posts.sorted { $0.createdAt > $1.createdAt }
        var seen = Set<String>()
        return (newestFirst.flatMap(\.tags) + SampleData.starterTags)
            .filter { seen.insert($0).inserted }
            .prefix(limit).map { $0 }
    }

    func status(of id: UUID) -> FriendStatus? { connections.first { $0.id == id }?.status }

    // MARK: session

    /// Called once at launch.
    func start() async {
        guard !started else { return }   // SwiftUI can re-run .task; only start once
        started = true
        #if DEBUG
        // simulator testing only: `-demoSignedIn` skips sign-up in the keyless demo copy
        if !isLive && ProcessInfo.processInfo.arguments.contains("-demoSignedIn") {
            me = SampleData.me; phase = .ready; await load()
            // `-demoEmpty`: a quiet day with no scrapbooks, to look at the empty screens
            if ProcessInfo.processInfo.arguments.contains("-demoEmpty") { feed = []; boards = [] }
            // `-shot <screen>`: App Store screenshots (see ShotData)
            if ShotData.screen != nil {
                me = ShotData.me; feed = ShotData.feed(); myPosts = ShotData.mine(me); boards = ShotData.boards(myPosts)
            }
            return
        }
        #endif
        guard let uid = await account.restore() else { phase = .signedOut; return }
        await enter(uid)
    }

    func sendCode(to email: String) async throws {
        try await account.sendCode(to: email.trimmingCharacters(in: .whitespaces).lowercased())
    }

    func verify(email: String, code: String) async throws {
        let uid = try await account.verify(email: email.trimmingCharacters(in: .whitespaces).lowercased(),
                                           code: code.filter(\.isNumber))
        await enter(uid)
    }

    /// Sign in with Apple. New people go on to claim a username, with the name
    /// Apple shared (first time only) already filled in.
    func signInWithApple(_ apple: AppleSignIn.Result) async throws {
        let uid = try await account.signInWithApple(idToken: apple.idToken, nonce: apple.nonce)
        await enter(uid, suggestedName: apple.name)
    }

    /// The one account that signs in with a password: Apple's App Review.
    static let reviewEmail = "review@phodo.app"

    func signInForReview(password: String) async throws {
        await enter(try await account.signIn(email: Self.reviewEmail, password: password))
    }

    /// Called when the email sign-in link opens the app.
    func handleLink(_ url: URL) async {
        guard phase == .signedOut || phase == .loading else { return }
        do {
            await enter(try await account.handle(link: url))
        } catch {
            loadError = "that link didn't work — it may have expired. send a new one"
            phase = .signedOut
        }
    }

    private func enter(_ uid: UUID, suggestedName: String? = nil) async {
        do {
            if let profile = try await account.profile(uid) {
                me = profile
                applyTheme(profile.theme)
                await showSavedPosts()
                phase = .ready
                await load()
            } else {
                me = Person(id: uid, username: "", displayName: suggestedName?.lowercased() ?? "")
                phase = .needsProfile
            }
        } catch {
            loadError = error.localizedDescription
            phase = .signedOut
        }
    }

    /// Your posts from last time, up before the server answers. The pics on the today page
    /// are read in first (a few small files), so they're there on its first frame.
    private func showSavedPosts() async {
        guard isLive, myPosts.isEmpty else { return }
        let saved = SavedPosts.load(for: me)
        guard !saved.isEmpty else { return }
        let weekAgo = LocalDay.today.adding(days: -6)
        await ImageCache.shared.warm(saved.filter { $0.day >= weekAgo }.compactMap(\.thumbURL))
        myPosts = Self.sortedMine(saved + journal.posts(for: me))
    }

    // MARK: profile

    func isAvailable(_ username: String) async -> Bool? {
        try? await account.isAvailable(username: username)
    }

    /// Onboarding step 1: reserve the username. Throws if taken / invalid / under 13.
    func claimProfile(username raw: String, displayName: String, birthday: Date) async throws {
        let username = Username.clean(raw)
        guard Username.isValid(username) else { throw AccountError.badUsername }
        guard Age.isAtLeast13(birthday: birthday) else { throw AccountError.tooYoung }
        var p = me
        p.username = username
        p.displayName = displayName.isEmpty ? username : displayName
        p.theme = themeID
        try await account.createProfile(p)
        me = p
    }

    func finishOnboarding() async {
        await saveProfile()
        // ask right away (not only once you have friends), so even your very
        // first friend request reaches you as a notification
        _ = await PushDelegate.requestAndRegister()
        phase = .ready
        await load()
    }

    func saveProfile() async {
        me.theme = themeID
        do { try await account.updateProfile(me) } catch { report("saving your profile", error) }
    }

    /// `jpeg` should already be square and small (see ProfileView).
    func setAvatar(_ jpeg: Data) async throws {
        me = try await account.setAvatar(jpeg, for: me)
    }

    func signOut() async {
        try? await account.signOut()
        reset()
    }

    /// Did this account sign in with Apple? (Deleting it asks Apple once more.)
    func usesApple() async -> Bool { await account.usesApple() }

    /// Deletes everything. For an Apple account, pass the fresh code from asking Apple
    /// again: the Apple login is cancelled first (an App Store rule), then the account goes.
    func deleteAccount(appleCode: String? = nil) async throws {
        let id = me.id
        if let appleCode {
            // never let this block deleting: the account goes either way
            do { try await account.revokeApple(authorizationCode: appleCode) }
            catch { print("[phodo] cancelling the apple login failed: \(error)") }
        }
        try await account.deleteAccount()
        journal.wipe(id)
        reset()
        loadError = "your account and everything in it is deleted. bye for now ☾"   // shown on the sign-in screen
    }

    private func reset() {
        myPosts = []; feed = []; explore = []; connections = []; boards = []; boardPosts = [:]
        liked = []; likeCounts = [:]; commentCounts = [:]; commentsByPost = [:]; myStats = ProfileStats(); muted = []; newCommentsByPost = [:]; updateAppBadge()
        me = SampleData.me
        phase = .signedOut
        Task { await RecentPhotos.shared.clear() }
        SavedPosts.clear()
    }

    /// The feed tab opens on friends. Only someone we know has no friends yet starts on
    /// everyone (before the first load finishes we don't know, so: friends).
    var feedStart: FeedPage { lastLoaded != nil && friends.isEmpty ? .everyone : .friends }

    // MARK: loading

    /// Coming back to phodo: refresh, unless the last refresh was under a minute ago
    /// (hopping to another app for a few seconds shouldn't reload everything).
    func refreshIfStale(olderThan seconds: TimeInterval = 60) async {
        if let lastLoaded, Date().timeIntervalSince(lastLoaded) < seconds { return }
        await load()
    }

    /// Refreshes everything. If a refresh is already running (say, coming back to the
    /// app while pulling down), this waits for that one instead of starting a second.
    func load() async {
        if let loadTask { return await loadTask.value }
        let task = Task { await loadEverything() }
        loadTask = task
        await task.value
        loadTask = nil
        lastLoaded = Date()
    }

    /// Loads each part separately, so one failure can't blank out the rest.
    /// Parts that don't need each other run at the same time, so a refresh takes about
    /// as long as its three slowest steps instead of all of them added up.
    /// Failures are printed (visible in the Xcode / device console) and shown in the app.
    private func loadEverything() async {
        var problems: [String] = []
        func keep<T>(_ what: String, _ result: Result<T, Error>, _ apply: (T) -> Void) {
            switch result {
            case .success(let value): apply(value)
            case .failure(let error):
                print("[phodo] loading \(what) failed: \(error)")
                if !problems.contains(what) { problems.append(what) }
            }
        }
        let me = me, service = service, social = social

        // 1. everything that needs nothing else, all at once
        async let minePart = Self.result { try await service.myPosts(me) }
        async let friendsPart = Self.result { try await social.connections() }
        async let boardsPart = Self.result { try await social.boards(of: me.id) }
        async let explorePart = Self.result { try await service.explore() }
        async let statsPart = Self.result { try await social.stats(for: me.id) }
        async let mutesPart = Self.result { try await social.mutes() }

        // 2. the friends feed needs the friends list
        keep("friends", await friendsPart) { connections = $0 }
        let authors = friends.map(\.id) + [me.id]
        async let feedPart = Self.result { try await service.feed(from: authors, since: Self.feedWindow) }
        keep("your posts", await minePart) { myPosts = Self.sortedMine($0 + journal.posts(for: me)) }
        if isLive { Task { await moveJustMeToPhone() } }
        keep("boards", await boardsPart) { boards = $0 }
        keep("stats", await statsPart) { myStats = $0 }
        keep("bells", await mutesPart) { muted = $0 }
        keep("feeds", await explorePart) { explore = $0 }
        keep("feeds", await feedPart) { feed = Self.feedPosts($0, me: me) }

        // 3. these need to know which posts are loaded
        async let saved: Void = self.loadBoardPosts()
        async let likesPart = Self.result { try await self.refreshLikes() }
        async let commentsPart = Self.result { try await self.refreshNewComments() }
        await saved
        keep("likes", await likesPart) { _ in }
        keep("comments", await commentsPart) { _ in }

        updateAppBadge()
        loadError = problems.isEmpty ? nil : "couldn't load \(problems.joined(separator: ", ")). pull down to retry"
        prefetchPhotos()
        keepRecentPhotos()
        print("[phodo] loaded: \(myPosts.count) posts, \(connections.count) connections, \(boards.count) boards, feed \(feed.count), explore \(explore.count)")
        // friends' posts ping by default, so ask once you have someone to hear from
        // (the keyless demo copy never asks: nothing to notify, and it'd cover the screen).
        // Not awaited: the "allow notifications?" prompt shouldn't hold up the refresh.
        let askForPushes = !friends.isEmpty && isLive
        Task {
            if askForPushes { _ = await PushDelegate.requestAndRegister() }
            await PushDelegate.registerIfAllowed()
        }
    }

    private nonisolated static func result<T>(_ work: () async throws -> T) async -> Result<T, Error> {
        do { return .success(try await work()) } catch { return .failure(error) }
    }

    /// My own posts show up in the friends feed too, unless they're "just me".
    private static func feedPosts(_ recent: [Post], me: Person) -> [Post] {
        recent.filter { !($0.author.id == me.id && $0.visibility == .justMe) }
    }

    /// Start downloading feed / profile thumbnails and avatars in the background,
    /// so they're already on the phone by the time you scroll to them.
    func prefetchPhotos() {
        let posts = feed + explore + myPosts + Array(boardPosts.values)
        let urls = posts.compactMap(\.thumbURL) + (posts.map(\.author) + connections.map(\.person)).compactMap(\.avatarURL)
        Task { await ImageCache.shared.prefetch(urls) }
    }

    /// Keep my last 7 days of photos on the phone (for the weekly recap).
    private func keepRecentPhotos() {
        let posts = myPosts
        Task { await RecentPhotos.shared.sync(posts) }
    }

    // MARK: weekly recap

    /// Last week's photos, one per day, oldest first (what the recap flips through).
    var lastWeekPosts: [Post] {
        let cal = Calendar.recapWeek
        guard let thisWeek = cal.dateInterval(of: .weekOfYear, for: Date()),
              let lastStart = cal.date(byAdding: .day, value: -7, to: thisWeek.start) else { return [] }
        let from = LocalDay(lastStart), to = LocalDay(thisWeek.start)
        // before your posts have loaded (just opened the app), use the copies saved on the phone
        let mine = myPosts.isEmpty ? RecentPhotos.saved(for: me) : myPosts
        return RecentPhotos.pick(mine.filter { $0.day >= from && $0.day < to }).reversed()
    }

    /// The first day of this week, as stored once the recap has been seen.
    private var thisWeekKey: String {
        LocalDay(Calendar.recapWeek.dateInterval(of: .weekOfYear, for: Date())?.start ?? Date()).key
    }

    /// A new week started and last week had photos that haven't been recapped yet.
    /// Launched with -showRecap: always show it, with stand-in pics if last week had none.
    static var demoRecap: Bool { ProcessInfo.processInfo.arguments.contains("-showRecap") }

    /// What the recap shows: last week's pics, or (demo) your latest ones, or made-up ones.
    var recapPosts: [Post] {
        if ProcessInfo.processInfo.arguments.contains("-recapSample") { return sampleRecap }
        let real = lastWeekPosts
        guard Self.demoRecap, real.isEmpty else { return real }
        let recent = Array(RecentPhotos.pick(myPosts).reversed())
        return recent.isEmpty ? SampleData.recapDemo(me) : recent
    }

    /// -recapSample: always the 7 made-up pics (to see a full week's layout). Made once.
    @ObservationIgnored private lazy var sampleRecap: [Post] = SampleData.recapDemo(me)

    var recapDue: Bool {
        if Self.demoRecap { return true }
        #if DEBUG
        if ShotData.screen != nil { return false }
        #endif
        return defaults.string(forKey: "recapSeenWeek") != thisWeekKey && !lastWeekPosts.isEmpty
    }

    func markRecapSeen() { defaults.set(thisWeekKey, forKey: "recapSeenWeek") }

    /// The friends feed covers the last day.
    private static var feedWindow: Date { Date().addingTimeInterval(-24 * 3600) }

    func refreshFeeds() async throws {
        // my own posts show up too (in the feed unless "just me", in explore when "everyone")
        let me = me, service = service, authors = friends.map(\.id) + [me.id]
        async let recent = service.feed(from: authors, since: Self.feedWindow)
        async let everyone = service.explore()
        let (r, e) = try await (recent, everyone)
        feed = Self.feedPosts(r, me: me)
        explore = e
    }

    /// Put one of my posts where it belongs right away (after posting / changing who sees it),
    /// without waiting for a reload.
    private func placeMine(_ post: Post) {
        feed.removeAll { $0.id == post.id }
        explore.removeAll { $0.id == post.id }
        if post.visibility != .justMe && post.createdAt >= Self.feedWindow { feed.insert(post, at: 0) }
        if post.visibility == .everyone { explore.insert(post, at: 0) }
        feed.sort { $0.createdAt > $1.createdAt }
        explore.sort { $0.createdAt > $1.createdAt }
    }

    private func loadBoardPosts() async {
        let known = Set((myPosts + feed + explore).map(\.id)).union(boardPosts.keys)
        let missing = Array(Set(boards.flatMap(\.postIDs)).subtracting(known))
        guard !missing.isEmpty, let found = try? await service.posts(ids: missing) else { return }
        for p in found { boardPosts[p.id] = p }
    }

    // MARK: posts

    private static func sortedMine(_ posts: [Post]) -> [Post] {
        posts.sorted { ($0.day, $0.createdAt) > ($1.day, $1.createdAt) }
    }

    func publish(_ draft: PostDraft) async throws {
        let post: Post
        if draft.visibility == .justMe {
            post = try journal.save(draft, by: me)            // stays on the phone
        } else {
            post = try await service.createPost(draft, by: me)
            Task { await social.notify("post", id: post.id) }
        }
        myPosts = Self.sortedMine(myPosts + [post])
        placeMine(post)
        keepRecentPhotos()
    }

    func deletePost(_ post: Post) async {
        if post.isLocal { journal.delete(post.id, for: me.id) } else { try? await service.deletePost(post.id) }
        myPosts.removeAll { $0.id == post.id }
        keepRecentPhotos()
        feed.removeAll { $0.id == post.id }
        explore.removeAll { $0.id == post.id }
        for i in boards.indices { boards[i].postIDs.removeAll { $0 == post.id } }
    }

    /// Move one of my posts between friends / everyone / just me.
    func setVisibility(_ post: Post, to visibility: PostVisibility) async {
        let post = self.post(post.id) ?? post      // the sheet may hold an older copy (say, before it was shared)
        guard post.visibility != visibility else { return }
        if post.isLocal { return await share(post, as: visibility) }
        if visibility == .justMe { return await makePrivate(post) }
        func apply(_ v: PostVisibility) {
            if let i = myPosts.firstIndex(where: { $0.id == post.id }) {
                myPosts[i].visibility = v
                placeMine(myPosts[i])
            }
        }
        let before = post.visibility
        apply(visibility)                         // feels instant
        do { try await service.setVisibility(post.id, to: visibility) }
        catch { apply(before); report("changing who sees it", error) }
    }

    /// Turned to "just me": bring it onto the phone and take it off Supabase.
    private func makePrivate(_ post: Post) async {
        do {
            let local = try await moveToPhone(post)
            if let i = myPosts.firstIndex(where: { $0.id == post.id }) { myPosts[i] = local }
            placeMine(local)
            for i in boards.indices { boards[i].postIDs.removeAll { $0 == post.id } }
        } catch {
            report("making it just you", error)
        }
    }

    private var movingHome = false

    /// "just me" posts uploaded before they lived on the phone: move each one over, once.
    private func moveJustMeToPhone() async {
        guard !movingHome else { return }
        movingHome = true
        defer { movingHome = false }
        for post in myPosts where post.visibility == .justMe && !post.isLocal {
            guard let local = try? await moveToPhone(post) else { continue }   // try again next refresh
            if let i = myPosts.firstIndex(where: { $0.id == post.id }) { myPosts[i] = local }
            for i in boards.indices { boards[i].postIDs.removeAll { $0 == post.id } }
        }
    }

    /// Download the photo, save it in the journal (same id and time), and only then
    /// delete it from Supabase. If the delete fails, the phone copy is dropped again,
    /// so a post is never in both places.
    private func moveToPhone(_ post: Post) async throws -> Post {
        var draft = PostDraft(id: post.id, day: post.day, caption: post.caption, tags: post.tags, visibility: .justMe)
        if post.hasPhoto { draft.photo = try await Self.download(post) }
        var local = try journal.save(draft, by: me, createdAt: post.createdAt)
        do {
            try await service.deletePost(post.id)
        } catch {
            journal.delete(post.id, for: me.id)
            throw error
        }
        local.image = nil      // read from the file like the rest of the journal
        return local
    }

    private struct MissingPhoto: LocalizedError { var errorDescription: String? { "couldn't download the photo" } }

    private static func download(_ post: Post) async throws -> ProcessedPhoto {
        func fetch(_ url: URL?) async -> Data? {
            guard let url, let (data, response) = try? await URLSession.shared.data(from: url),
                  (response as? HTTPURLResponse)?.statusCode ?? 200 < 400, UIImage(data: data) != nil else { return nil }
            return data
        }
        let full = await fetch(post.fullURL) ?? post.image?.jpegData(compressionQuality: 0.85)
        guard let full, let preview = UIImage(data: full) else { throw MissingPhoto() }
        let thumb = await fetch(post.thumbURL) ?? full
        return ProcessedPhoto(fullJPEG: full, thumbJPEG: thumb,
                              width: Int(preview.size.width * preview.scale), height: Int(preview.size.height * preview.scale),
                              tint: UIColor(post.tint ?? .gray), preview: preview)
    }

    /// A journal post going to friends / everyone: upload it now (same id), then
    /// drop the phone-only copy.
    private func share(_ post: Post, as visibility: PostVisibility) async {
        guard let draft = journal.draft(for: post, visibility: visibility, me: me) else {
            loadError = "couldn't find that pic on this phone"
            return
        }
        do {
            let uploaded = try await service.createPost(draft, by: me)   // posted now, so friends see it in today's feed
            journal.delete(post.id, for: me.id)
            if let i = myPosts.firstIndex(where: { $0.id == post.id }) { myPosts[i] = uploaded }
            placeMine(uploaded)
            Task { await social.notify("post", id: uploaded.id) }
        } catch {
            report("sharing it", error)
        }
    }

    func post(_ id: UUID) -> Post? {
        myPosts.first { $0.id == id } ?? feed.first { $0.id == id }
            ?? explore.first { $0.id == id } ?? boardPosts[id]
    }

    // MARK: likes

    func refreshLikes() async throws {
        // saved posts by ID from the scrapbooks, so this doesn't have to wait for them to load
        let ids = Array(Set((myPosts + feed + explore).map(\.id) + boards.flatMap(\.postIDs)))
        async let counts = social.commentCounts(on: ids)
        let info = try await social.likes(on: ids)
        liked = info.mine
        likeCounts = info.counts
        if let fresh = try? await counts { commentCounts = fresh }
    }

    func isLiked(_ id: UUID) -> Bool { liked.contains(id) }

    func toggleLike(_ post: Post) async {
        if liked.contains(post.id) {
            liked.remove(post.id)
            try? await social.unlike(post.id)
        } else {
            liked.insert(post.id)
            try? await social.like(post.id)
        }
    }

    // MARK: announcements (owner only)

    /// @camicat. The server checks this too, so changing it in the app does nothing.
    static let ownerID = UUID(uuidString: "7f3b6736-5d7e-4b33-9fe5-54baa121223c")!
    var isOwner: Bool { me.id == Self.ownerID || (!isLive && ProcessInfo.processInfo.arguments.contains("-demoOwner")) }

    /// How many people a ping-everyone would reach (sends nothing).
    func broadcastReach(title: String, body: String) async throws -> Int {
        try await social.broadcast(title: title, body: body, dry: true)
    }

    func broadcast(title: String, body: String) async throws -> Int {
        try await social.broadcast(title: title, body: body, dry: false)
    }

    // MARK: comments

    /// Comments already loaded for this post (empty until the first load).
    func cachedComments(on post: Post) -> [Comment] { commentsByPost[post.id] ?? [] }
    func hasLoadedComments(on post: Post) -> Bool { commentsByPost[post.id] != nil }

    /// Fetch the thread; keeps the cache and the count in step.
    @discardableResult
    func loadComments(on post: Post) async -> [Comment] {
        guard let fresh = try? await social.comments(on: post.id) else { return cachedComments(on: post) }
        commentsByPost[post.id] = fresh
        commentCounts[post.id] = fresh.count
        if post.author.id == me.id { markCommentsSeen(post.id) }
        return fresh
    }

    /// Finds comments other people left on my posts since I last opened each thread.
    func refreshNewComments() async throws {
        let rows = try await social.newComments(on: myPosts.map(\.id), since: commentsFloor)
        var counts: [UUID: Int] = [:]
        for row in rows where row.at > (commentsSeen[row.postID.uuidString] ?? .distantPast) {
            counts[row.postID, default: 0] += 1
        }
        newCommentsByPost = counts
    }

    /// Opened the comments on one of my posts: they stop counting on the app icon.
    func markCommentsSeen(_ postID: UUID) {
        commentsSeen[postID.uuidString] = Date()
        // only keep posts I still have, so this never grows forever
        let mine = Set(myPosts.map(\.id.uuidString))
        commentsSeen = commentsSeen.filter { mine.contains($0.key) || $0.key == postID.uuidString }
        defaults.set(commentsSeen, forKey: "commentsSeen")
        if newCommentsByPost.removeValue(forKey: postID) != nil { updateAppBadge() }
    }

    /// The red number on the app icon: new friend posts + new comments + friend requests.
    func updateAppBadge() {
        let total = newFeedCount + newCommentCount + incoming.count
        Task { try? await UNUserNotificationCenter.current().setBadgeCount(total) }
    }

    func commentCount(_ id: UUID) -> Int { commentCounts[id] ?? 0 }

    /// Checks the text, posts it, and pings the post's owner (and, for a reply, whoever
    /// wrote the comment it answers). Pass `replyingTo` to answer a comment; a reply to a
    /// reply joins the same thread.
    /// Throws `CommentRules.Problem` when it's empty, too long, or not kind.
    func addComment(_ text: String, on post: Post, replyingTo parent: Comment? = nil) async throws -> Comment {
        if let problem = CommentRules.problem(with: text) { throw problem }
        let comment = Comment(id: UUID(), postID: post.id, author: me,
                              text: text.trimmingCharacters(in: .whitespacesAndNewlines),
                              replyTo: parent.map { $0.replyTo ?? $0.id })
        try await social.addComment(comment)
        commentsByPost[post.id, default: []].append(comment)
        commentCounts[post.id, default: 0] += 1
        let answersSomeoneElse = parent.map { $0.author.id != me.id } ?? false
        if post.author.id != me.id || answersSomeoneElse { Task { await social.notify("comment", id: comment.id) } }
        return comment
    }

    /// A post's comments as threads: each top-level comment with its replies under it, oldest first.
    /// (A reply whose comment is gone shows on its own.)
    func commentThreads(on post: Post) -> [(comment: Comment, replies: [Comment])] {
        Self.threads(cachedComments(on: post))
    }

    nonisolated static func threads(_ all: [Comment]) -> [(comment: Comment, replies: [Comment])] {
        let tops = Set(all.filter { $0.replyTo == nil }.map(\.id))
        let replies = Dictionary(grouping: all.filter { $0.replyTo.map(tops.contains) ?? false }, by: { $0.replyTo! })
        return all.filter { $0.replyTo == nil || !tops.contains($0.replyTo!) }
            .map { ($0, replies[$0.id] ?? []) }
    }

    /// You can delete your own comments, and any comment on your own post.
    func canDelete(_ comment: Comment, on post: Post) -> Bool {
        comment.author.id == me.id || post.author.id == me.id
    }

    func deleteComment(_ comment: Comment) async {
        if commentsByPost[comment.postID]?.contains(where: { $0.id == comment.id }) == true {
            // its replies go with it (the database does the same)
            let gone = commentsByPost[comment.postID]?.filter { $0.id == comment.id || $0.replyTo == comment.id }.count ?? 1
            commentsByPost[comment.postID]?.removeAll { $0.id == comment.id || $0.replyTo == comment.id }
            commentCounts[comment.postID] = max(0, commentCount(comment.postID) - gone)
        }
        do { try await social.deleteComment(comment.id) } catch { report("deleting the comment", error) }
    }

    func reportComment(_ comment: Comment) async {
        try? await social.report(post: comment.postID, user: comment.author.id,
                                 reason: "comment: \(comment.text)")
    }

    // MARK: other people

    func profile(of id: UUID) async -> Person? { try? await account.profile(id) }
    func posts(by id: UUID) async -> [Post] { (try? await service.posts(by: id)) ?? [] }
    func publicBoards(of id: UUID) async -> [Board] { (try? await social.boards(of: id))?.filter(\.isPublic) ?? [] }
    func posts(ids: [UUID]) async -> [Post] { (try? await service.posts(ids: ids)) ?? [] }
    func stats(for id: UUID) async -> ProfileStats { (try? await social.stats(for: id)) ?? ProfileStats() }

    /// Likes on posts loaded outside the main lists (someone's profile, a public board).
    func noteLikes(for posts: [Post]) async {
        let ids = posts.map(\.id)
        if let counts = try? await social.commentCounts(on: ids) { commentCounts.merge(counts) { _, new in new } }
        guard let info = try? await social.likes(on: ids) else { return }
        liked.formUnion(info.mine)
    }

    // MARK: friends

    /// Re-fetch friends + requests (they change on other people's phones).
    func refreshConnections() async {
        guard phase == .ready, let fresh = try? await social.connections() else { return }
        let hadFriends = Set(friends.map(\.id))
        connections = fresh
        if Set(friends.map(\.id)) != hadFriends { try? await refreshFeeds() }
    }

    /// "people you may know" (friends of friends).
    func suggestions() async -> [Suggestion] {
        (try? await social.suggestions())?.filter { status(of: $0.id) == nil } ?? []
    }

    /// Posts with this #tag I can see.
    func posts(tagged tag: String) async -> [Post] {
        let clean = Self.cleanTag(tag)
        guard !clean.isEmpty else { return [] }
        let found = (try? await service.posts(tagged: clean)) ?? []
        await noteLikes(for: found)
        return found
    }

    /// Same rules as adding a tag on the today screen: lowercase letters, numbers, _.
    static func cleanTag(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "_" }
    }

    /// Tags people around you use most (feed, explore, yours), topped up with starters.
    var popularTags: [String] {
        let counts = Dictionary((feed + explore + myPosts).flatMap(\.tags).map { ($0, 1) }, uniquingKeysWith: +)
        let top = counts.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map(\.key)
        var seen = Set<String>()
        return (top + SampleData.starterTags).filter { seen.insert($0).inserted }.prefix(10).map { $0 }
    }

    func search(_ query: String) async -> [Person] {
        (try? await social.search(query)) ?? []
    }

    /// "add": accepts instead if they already asked you.
    func addFriend(_ person: Person) async {
        if status(of: person.id) == .incoming {
            await accept(person.id)
            return
        }
        try? await social.request(person.id)
        Task { await social.notify("request", id: person.id) }
        // the server may have turned this into "friends" (they'd already asked me), so re-check
        await refreshConnections()
        if status(of: person.id) == nil { connections.append(Connection(person: person, status: .outgoing)) }
    }

    func accept(_ id: UUID) async {
        try? await social.accept(id)
        Task { await social.notify("accept", id: id) }
        if let i = connections.firstIndex(where: { $0.id == id }) { connections[i].status = .friends }
        try? await refreshFeeds()
    }

    func removeConnection(_ id: UUID) async {
        try? await social.remove(id)
        connections.removeAll { $0.id == id }
        feed.removeAll { $0.author.id == id }
    }

    // MARK: safety

    func report(_ post: Post, reason: String) async {
        try? await social.report(post: post.id, user: post.author.id, reason: reason)
    }

    func block(_ person: Person) async {
        try? await social.block(person.id)
        connections.removeAll { $0.id == person.id }
        feed.removeAll { $0.author.id == person.id }
        explore.removeAll { $0.author.id == person.id }
    }

    // MARK: boards

    func isSaved(_ postID: UUID) -> Bool { boards.contains { $0.postIDs.contains(postID) } }

    /// Where hold-to-save puts things: the board you saved to last, else your first board.
    var quickSaveBoard: Board? {
        if let id = defaults.string(forKey: "lastBoardID").flatMap(UUID.init(uuidString:)),
           let board = boards.first(where: { $0.id == id }) { return board }
        return boards.first
    }

    func toggle(_ postID: UUID, in boardID: UUID) async {
        guard let i = boards.firstIndex(where: { $0.id == boardID }) else { return }
        if let j = boards[i].postIDs.firstIndex(of: postID) {
            boards[i].postIDs.remove(at: j)
            do { try await social.unsave(postID, from: boardID) } catch { report("removing from the scrapbook", error) }
        } else {
            if post(postID)?.isLocal == true {
                loadError = "just-me pics stay on your phone, so they can't go in a scrapbook. share it first"
                return
            }
            boards[i].postIDs.insert(postID, at: 0)
            defaults.set(boardID.uuidString, forKey: "lastBoardID")   // hold-to-save goes here next time
            do { try await social.save(postID, to: boardID) } catch { report("saving to the scrapbook", error) }
        }
    }

    @discardableResult
    func createBoard(named name: String) async -> Board? {
        let clean = name.lowercased().trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "#", with: "")
        guard !clean.isEmpty else { return nil }
        do {
            let board = try await social.createBoard(named: clean)
            boards.append(board)
            return board
        } catch {
            report("making a scrapbook", error)
            return nil
        }
    }

    func renameBoard(_ id: UUID, to name: String) async {
        let clean = name.lowercased().trimmingCharacters(in: .whitespaces)
        guard !clean.isEmpty, let i = boards.firstIndex(where: { $0.id == id }) else { return }
        boards[i].name = clean
        try? await social.renameBoard(id, to: clean)
    }

    func setBoardPublic(_ id: UUID, _ isPublic: Bool) async {
        guard let i = boards.firstIndex(where: { $0.id == id }) else { return }
        boards[i].isPublic = isPublic
        try? await social.setBoardPublic(id, isPublic)
    }

    func deleteBoard(_ id: UUID) async {
        boards.removeAll { $0.id == id }
        try? await social.deleteBoard(id)
    }

    /// Print the full error (device console) and show a short version in the app banner.
    private func report(_ what: String, _ error: Error) {
        print("[phodo] \(what) failed: \(error)")
        loadError = "\(what) didn't work: \(error.localizedDescription.lowercased())"
    }

    // MARK: notifications

    /// Called with the phone's push address from Apple.
    func savePushToken(_ token: String) async {
        guard phase == .ready else { return }
        #if DEBUG
        let sandbox = true      // Xcode installs talk to Apple's sandbox push servers
        #else
        let sandbox = false     // TestFlight / App Store
        #endif
        do { try await social.savePushToken(token, sandbox: sandbox) } catch { report("turning on notifications", error) }
    }

    /// On for every friend unless I muted them from their profile.
    func hasBell(_ id: UUID) -> Bool { status(of: id) == .friends && !muted.contains(id) }

    /// 🔔 on/off for one friend (lives on their profile).
    func toggleBell(_ id: UUID) async {
        let on = muted.contains(id)          // currently muted → turning back on
        if on {
            guard await PushDelegate.requestAndRegister() else {
                loadError = "notifications are off for phodo. turn them on in settings → phodo → notifications"
                return
            }
            muted.remove(id)
        } else {
            muted.insert(id)
        }
        do { try await social.setMuted(id, muted: !on) } catch { report("changing the bell", error) }
    }

    /// Friend posts I haven't seen yet (counted on the app icon only).
    var newFeedCount: Int {
        feed.filter { $0.createdAt > feedSeenAt && $0.author.id != me.id }.count
    }

    /// Called when you leave the friends feed: everything there counts as seen.
    func markFeedSeen() {
        guard let newest = feed.map(\.createdAt).max(), newest > feedSeenAt else { return }
        feedSeenAt = newest
        UserDefaults.standard.set(newest, forKey: "feedSeenAt")
        updateAppBadge()
    }

    func setNotifyRequests(_ on: Bool) async {
        me.notifyRequests = on
        if on { _ = await PushDelegate.requestAndRegister() }
        do { try await social.setNotifyRequests(on) } catch { report("changing notifications", error) }
    }

    // MARK: preferences

    func setTheme(_ preset: ThemePreset) {
        applyTheme(preset.id)
        if phase == .ready { Task { await saveProfile() } }
    }

    private func applyTheme(_ id: String) {
        themeID = ThemePreset.find(id).id
        defaults.set(themeID, forKey: "themeID")
    }

    /// Daily reminder = a local notification. No server needed.
    func setReminder(_ time: Date?) async {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ["daily"])
        reminderTime = time
        defaults.set(time, forKey: "reminderTime")
        guard let time else { return }
        guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
        await PushDelegate.registerIfAllowed()   // same permission covers friend pushes

        let content = UNMutableNotificationContent()
        content.title = "phodo"
        content.body = "what's today's pic? (words are fine too)"
        let parts = Calendar.current.dateComponents([.hour, .minute], from: time)
        let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: true)
        try? await center.add(UNNotificationRequest(identifier: "daily", content: content, trigger: trigger))
    }
}
