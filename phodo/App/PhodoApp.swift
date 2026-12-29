import SwiftUI

@main
struct PhodoApp: App {
    @UIApplicationDelegateAdaptor(PushDelegate.self) private var pushDelegate
    @State private var store = AppStore()
    @State private var purchases = Purchases()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // pull-to-refresh shows the cat circle (CatRefresh.swift), so hide the grey spinner
        UIRefreshControl.appearance().tintColor = .clear
    }

    var body: some Scene {
        WindowGroup {
            ThemedRoot()
                .environment(store)
                .environment(purchases)
                .task { await purchases.start() }
                .task {
                    PushDelegate.onToken = { token in Task { await store.savePushToken(token) } }
                    await store.start()
                }
                .onOpenURL { url in Task { await store.handleLink(url) } }
                .onChange(of: scenePhase) { _, phase in
                    // coming back to phodo: pick up new requests, friends' posts, likes
                    // (skipped if the last refresh was under a minute ago)
                    if phase == .active && store.phase == .ready { Task { await store.refreshIfStale() } }
                }
        }
    }
}

/// Builds the `Theme` from the user's color + light/dark mode and hands it to
/// every screen through the environment.
struct ThemedRoot: View {
    @Environment(AppStore.self) private var store
    @State private var intro = true      // the cat stretch plays once per launch

    var body: some View {
        let theme = Theme(preset: store.theme)
        Group {
            switch store.phase {
            case .loading:
                theme.bg.ignoresSafeArea()   // the cat intro covers this; no grey spinner
            case .signedOut: SignedOutView()
            case .needsProfile: OnboardingView()
            case .ready: RootTabView()
            }
        }
        .overlay {
            if intro {
                StretchIntro(ready: store.phase != .loading) {
                    withAnimation(.easeOut(duration: 0.15)) { intro = false }
                }
                    .transition(.opacity)
            }
        }
        .environment(\.theme, theme)
        .environment(\.introPlaying, intro)
        // The user's theme decides light/dark, so the keyboard, pickers and status bar match it.
        .preferredColorScheme(theme.isDark ? .dark : .light)
        .animation(.easeInOut, value: store.themeID)
        .animation(.easeInOut, value: store.phase)
    }
}

enum Tab: String, CaseIterable {
    case feed, today, profile   // feed = friends, swipe for everyone; scrapbooks live on profile

    var label: String { rawValue }
}

struct RootTabView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.theme) private var theme
    @State private var tab: Tab = .today
    /// +1 when moving right in the bar, -1 when moving left, so pages slide the matching way.
    @State private var direction: CGFloat = 1
    @State private var keyboardUp = false
    @State private var finishingProfile = false
    /// Closed the weekly recap (so it stops showing until next week).
    @State private var recapClosed = false
    private var showRecap: Bool { !recapClosed && store.recapDue }
    #if DEBUG
    init() {   // App Store screenshots open straight on one tab
        switch ShotData.screen {
        case "feed": _tab = State(initialValue: .feed)
        case "profile", "scrapbooks": _tab = State(initialValue: .profile)
        default: break
        }
    }
    #endif
    /// "later" on the finish-your-profile prompt hides it until this time.
    @AppStorage("finishProfileSnooze") private var finishSnooze: Double = 0

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Group {
                    switch tab {
                    case .feed: FriendsFeedView(start: store.feedStart)
                    case .today: TodayView()
                    case .profile: ProfileView()
                    }
                }
                .id(tab)
                .transition(.pageSlide(direction))
            }
            .frame(maxHeight: .infinity)
            // clip the page slide at the sides and bottom, but let header bands reach up under the status bar
            .mask(Rectangle().padding(.top, -200))
            if let problem = store.loadError {
                Text(problem).font(PhFont.mono(12)).foregroundStyle(theme.bg)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(theme.ink)
            }
            // tucked away while typing, so the page (and whatever you're typing in) sits right above the keyboard
            if !keyboardUp {
                TextTabBar(selection: Binding(get: { tab }, set: select))
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            keyboardUp = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardUp = false
        }
        .background(theme.bg.ignoresSafeArea())
        .holdMenuHost()                               // hold a post → save / love / see bubbles
        // people missing a photo / trim / face get asked to finish their profile
        .task(id: store.me.id) {
            try? await Task.sleep(for: .seconds(1.2))
            if store.isLive && store.me.profileIncomplete && !showRecap && Date().timeIntervalSince1970 > finishSnooze {
                finishingProfile = true
            }
        }
        // a new week: open straight into last week's pics, drawn right over the tabs
        // from the first frame, so the today screen never shows first
        .overlay {
            if showRecap {
                WeekRecap(posts: store.recapPosts) {
                    store.markRecapSeen()
                    withAnimation(.easeOut(duration: 0.3)) { recapClosed = true }
                }
                .transition(.opacity)
            }
        }
        .sheet(isPresented: $finishingProfile) {
            FinishProfileSheet { finishSnooze = Date().addingTimeInterval(24 * 3600).timeIntervalSince1970 }
                .environment(\.theme, theme)
                .interactiveDismissDisabled()
        }
    }

    private func select(_ new: Tab) {
        guard new != tab else { return }
        let all = Tab.allCases
        direction = (all.firstIndex(of: new) ?? 0) > (all.firstIndex(of: tab) ?? 0) ? 1 : -1
        withAnimation(Motion.page) { tab = new }
    }
}

/// Shared motion so everything in phodo moves with the same soft bounce.
enum Motion {
    static let page = Animation.spring(response: 0.42, dampingFraction: 0.86)
    static let slide = Animation.spring(response: 0.38, dampingFraction: 0.72)   // pills: a little wobble
    static let press = Animation.spring(response: 0.25, dampingFraction: 0.6)
}

/// New page drifts in from the side it was tapped on; the old one drifts out the other way.
private struct PageSlide: ViewModifier {
    let offset: CGFloat
    let opacity: Double
    let scale: CGFloat
    func body(content: Content) -> some View {
        content.offset(x: offset).opacity(opacity).scaleEffect(scale, anchor: .bottom)
    }
}

extension AnyTransition {
    static func pageSlide(_ direction: CGFloat) -> AnyTransition {
        .asymmetric(
            insertion: .modifier(active: PageSlide(offset: 40 * direction, opacity: 0, scale: 0.98),
                                 identity: PageSlide(offset: 0, opacity: 1, scale: 1)),
            removal: .modifier(active: PageSlide(offset: -40 * direction, opacity: 0, scale: 0.98),
                               identity: PageSlide(offset: 0, opacity: 1, scale: 1)))
    }
}

/// The text-only bottom nav from the mockups. The selected tab sits in a soft
/// outlined pill that slides (with a little wobble) to whatever you tap.
struct TextTabBar: View {
    @Environment(\.theme) private var theme
    @Binding var selection: Tab
    @Namespace private var pill
    @State private var taps = 0

    var body: some View {
        VStack(spacing: 10) {
            InkLine()
            HStack(spacing: 0) {
                ForEach(Tab.allCases, id: \.self) { tab in
                    let on = selection == tab
                    Button { taps += 1; selection = tab } label: {
                        Text(tab.label)
                            .font(on ? PhFont.bold(19) : PhFont.body(19))
                            .foregroundStyle(on ? theme.ink : theme.softInk)
                            .lineLimit(1).fixedSize()
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .background {
                                if on {
                                    Pill().fill(theme.card)   // lighter than the bar, so the picked tab pops
                                        .overlay(Pill().strokeBorder(theme.ink, lineWidth: Metrics.line))
                                        .matchedGeometryEffect(id: "pill", in: pill)
                                }
                            }
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(SquishStyle())
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .animation(Motion.slide, value: selection)
        }
        .padding(.horizontal, Metrics.margin - 8)
        .padding(.bottom, 4)
        // a shade darker than the page, all the way down past the home bar
        .background(theme.sunken.ignoresSafeArea(edges: .bottom))
        .sensoryFeedback(.selection, trigger: taps)
    }
}
