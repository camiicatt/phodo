import PhotosUI
import SwiftUI

/// A day you can open from the journal or the pics grid.
struct OpenDay: Identifiable, Hashable {
    let day: LocalDay
    var id: String { day.key }
}

/// Your profile, with a pics / journal / scrapbooks toggle.
struct ProfileView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.theme) private var theme
    @State private var mode = 0              // 0 pics, 1 journal, 2 scrapbooks
    @State private var showSettings = false
    @State private var showFriends = false
    @State private var openDay: OpenDay?

    #if DEBUG
    init() { _mode = State(initialValue: ShotData.screen == "scrapbooks" ? 2 : 0) }
    #endif

    /// The friends number comes from the list it opens, so the two always agree.
    private var stats: ProfileStats {
        var s = store.myStats
        s.friends = store.friends.count
        return s
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ProfileCover(person: store.me, stats: stats, kaomoji: store.me.face,
                             trim: PixelTrim(rawValue: store.me.nameTrim),
                             note: store.me.location, bio: store.me.bio,
                             onFriends: { showFriends = true }) {
                    Button { showSettings = true } label: {
                        Image(systemName: "line.3.horizontal").font(.system(size: 16, weight: .light))
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(theme.card))
                            .overlay(Circle().strokeBorder(theme.ink, lineWidth: Metrics.line))
                    }
                    .buttonStyle(SquishStyle())
                    .accessibilityLabel("settings")
                }
                NotebookTabs(tabs: [("photo.on.rectangle", "pics"), ("calendar", "journal"), ("book.closed", "scrapbooks")],
                             selection: $mode)

                if mode == 2 {
                    ScrapbooksSection()
                } else if store.myPosts.isEmpty {
                    Text("your posts will live here. go make today's ☾")
                        .font(PhFont.mono(14)).foregroundStyle(theme.softInk)
                } else if mode == 0 {
                    Masonry(items: store.myPosts, weight: { ($0.hasPhoto ? $0.aspect : 0.2) + 0.3 }) { post in
                        PostCard(post: post, showDate: true)
                            .onTapGesture { openDay = OpenDay(day: post.day) }
                    }
                } else {
                    JournalCalendar(posts: store.myPosts) { openDay = OpenDay(day: $0) }
                }
            }
            .foregroundStyle(theme.ink)
            .padding(.top, 12).padding(.bottom, 24)
        }
        .catRefreshable { await store.load() }   // the cat circle instead of the grey spinner
        .inkScrollBar()
        .nappingCat("CatLines", width: 130, when: mode == 2 && store.boards.isEmpty)
        .phodoPage()
        .sheet(isPresented: $showSettings) { SettingsSheet().environment(\.theme, theme) }
        .sheet(isPresented: $showFriends) {
            FriendsSheet().environment(\.theme, theme.shaded).presentationDetents([.large])
                .presentationBackground(theme.shade)
        }
        .sheet(item: $openDay) { open in
            DaySheet(day: open.day).environment(\.theme, theme).presentationDetents([.large])
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 16) {
            Avatar(person: store.me, size: 76)

            VStack(alignment: .leading, spacing: 2) {
                // the name you chose is the big one; your @ sits under it
                Text(store.me.displayName.isEmpty ? store.me.username : store.me.displayName)
                    .font(PhFont.title(30)).lineLimit(1).minimumScaleFactor(0.6)
                Text("@\(store.me.username)").font(PhFont.body(18))
                Text("\(store.daysPosted) days posted" + (store.me.location.isEmpty ? "" : " · \(store.me.location)"))
                    .font(PhFont.mono(13)).foregroundStyle(theme.softInk)
            }
            Spacer(minLength: 0)
            Button { showSettings = true } label: {
                Image(systemName: "line.3.horizontal").font(.system(size: 18, weight: .light))
                    .frame(width: 44, height: 44)
                    .overlay(Circle().strokeBorder(theme.ink, lineWidth: Metrics.line))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("settings")
        }
    }
}

/// Everything you posted for one day.
struct DaySheet: View {
    @Environment(AppStore.self) private var store
    let day: LocalDay
    /// Someone else's posts (their journal). nil = mine.
    var posts: [Post]? = nil

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ScreenHeader(title: day.short, trailing: day.header)
                ForEach((posts ?? store.myPosts).filter { $0.day == day }) { post in
                    PostCard(post: post, showAuthor: posts != nil, large: true)
                }
            }
            .padding(.top, 24).padding(.bottom, 24)
        }
        .inkScrollBar()
        .phodoPage()
        .holdMenuHost()
    }
}

/// Month grid: posted days are filled, today has an accent ring.
struct JournalCalendar: View {
    @Environment(\.theme) private var theme
    let posts: [Post]
    let onOpen: (LocalDay) -> Void
    @State private var monthOffset = 0

    var body: some View {
        let cal = Calendar.current
        let month = cal.date(byAdding: .month, value: monthOffset, to: LocalDay.today.date)!
        let first = cal.date(from: cal.dateComponents([.year, .month], from: month))!
        let days = cal.range(of: .day, in: .month, for: first)!.count
        let lead = (cal.component(.weekday, from: first) - cal.firstWeekday + 7) % 7
        let byDay = Dictionary(posts.map { ($0.day, $0) }, uniquingKeysWith: { a, _ in a })

        VStack(spacing: 14) {
            HStack {
                Button { monthOffset -= 1 } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }
                Spacer()
                Text(first.formatted(.dateTime.month(.wide).year()).lowercased()).font(PhFont.bold(20))
                Spacer()
                Button { monthOffset += 1 } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }
                    .disabled(monthOffset >= 0)
            }
            .buttonStyle(.plain)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7), spacing: 6) {
                // ids must be unique across the whole grid: weekdays −1…−7, blanks −101…, days 1…31
                let symbols = cal.veryShortWeekdaySymbols
                ForEach((0..<7).map { -1 - $0 }, id: \.self) { key in
                    Text(symbols[(-1 - key + cal.firstWeekday - 1) % 7].lowercased())
                        .font(PhFont.mono(12)).foregroundStyle(theme.softInk)
                }
                ForEach((0..<lead).map { -101 - $0 }, id: \.self) { _ in Color.clear.frame(height: 44) }
                ForEach(1...days, id: \.self) { d in
                    let day = LocalDay(cal.date(byAdding: .day, value: d - 1, to: first)!)
                    let post = byDay[day]
                    Button { if post != nil { onOpen(day) } } label: {
                        Text("\(d)").font(PhFont.mono(14))
                            .foregroundStyle(post != nil ? theme.bg : theme.ink)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(RoundedRectangle(cornerRadius: 4).fill(post != nil ? theme.ink : theme.sunken))
                            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(day == .today ? theme.accent : .clear, lineWidth: 2))
                    }
                    .buttonStyle(.plain)
                    .disabled(post == nil)
                }
            }
        }
    }
}

struct EditProfileSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var kaomoji = ""
    @State private var pixelTrim = ""
    @State private var name = ""
    @State private var bio = ""
    @State private var location = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("edit profile").font(PhFont.title(34))
                Spacer()
                Button("cancel") { dismiss() }.font(PhFont.mono(15))
            }

            AvatarPickerRow()

            field("name", $name)
            field("bio", $bio)
            field("where", $location)

            VStack(alignment: .leading, spacing: 8) {
                FieldLabel("trim under your name")
                TrimPicker(selection: $pixelTrim)
            }
            VStack(alignment: .leading, spacing: 8) {
                FieldLabel("your face")
                FacePicker(selection: $kaomoji)
            }
            Spacer()
            Button("save") {
                store.me.displayName = name; store.me.bio = bio; store.me.location = location
                store.me.nameTrim = pixelTrim; store.me.face = kaomoji
                Task { await store.saveProfile() }
                dismiss()
            }
            .buttonStyle(PrimaryButtonStyle())
        }
        .foregroundStyle(theme.ink)
        .padding(.top, 28)
        .phodoPage()
        .onAppear {
            name = store.me.displayName; bio = store.me.bio; location = store.me.location
            pixelTrim = store.me.nameTrim; kaomoji = store.me.face
        }
    }

    private func field(_ label: String, _ text: Binding<String>) -> some View {
        VStack(spacing: 8) {
            FieldLabel(label)
            TextField("", text: text).font(PhFont.body(20))
            InkLine()
        }
    }
}

struct SettingsSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var editing = false

    @AppStorage(PhotoSaver.settingKey) private var saveShots = true
    @AppStorage("feedStyle") private var feedStyle = "grid"   // explore + friends: grid or one at a time

    var body: some View {
        ScrollView {
        VStack(alignment: .leading, spacing: 22) {
            HStack {
                Text("settings").font(PhFont.title(34))
                Spacer()
                Button("done") { dismiss() }.font(PhFont.bold(17))
            }

            FieldLabel("profile")
            Button { editing = true } label: {
                HStack(spacing: 14) {
                    Avatar(person: store.me, size: 52)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("edit profile").font(PhFont.bold(18))
                        Text("pic, name, bio, where").font(PhFont.mono(12)).foregroundStyle(theme.softInk)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.system(size: 14, weight: .light))
                        .foregroundStyle(theme.softInk)
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous).fill(theme.card))
                .overlay(RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous).strokeBorder(theme.ink, lineWidth: Metrics.line))
                .contentShape(Rectangle())
            }
            .buttonStyle(SquishStyle())

            FieldLabel("your color")
            ColorPresetPicker()
            FieldLabel("daily nudge")
            ReminderPicker()
            FieldLabel("notifications")
            Toggle(isOn: Binding(get: { store.me.notifyRequests },
                                 set: { on in Task { await store.setNotifyRequests(on) } })) {
                Text("when someone adds me").font(PhFont.body(18))
            }
            FieldLabel("feed")
            Toggle(isOn: Binding(get: { feedStyle == "list" }, set: { feedStyle = $0 ? "list" : "grid" })) {
                Text("one big pic at a time").font(PhFont.body(18))
            }
            FieldLabel("camera")
            Toggle(isOn: $saveShots) {
                Text("save pics I take to my phone").font(PhFont.body(18))
            }
            if store.isOwner { PingEveryone() }
            FieldLabel("support phodo")
            TipJar()
            InkLine()
            Button("sign out") { dismiss(); Task { await store.signOut() } }
                .font(PhFont.mono(15))
            Button("delete my account") { confirmDelete = true }
                .font(PhFont.mono(15)).foregroundStyle(theme.softInk)
            if let deleteError { Text(deleteError).font(PhFont.mono(13)) }
            HStack(spacing: 16) {
                Link("privacy", destination: URL(string: "https://phodo.app/privacy")!)
                Link("terms", destination: URL(string: "https://phodo.app/terms")!)
                Link("help: hi@phodo.app", destination: URL(string: "mailto:hi@phodo.app")!)
            }
            .font(PhFont.mono(13)).foregroundStyle(theme.softInk)
        }
        .foregroundStyle(theme.ink)
        .padding(.top, 28).padding(.bottom, 24)
        }
        .inkScrollBar()
        .phodoPage()
        .sheet(isPresented: $editing) { EditProfileSheet().environment(\.theme, theme) }
        .confirmationDialog("delete your account?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("delete everything", role: .destructive) {
                Task {
                    do {
                        // signed in with Apple: Apple asks you once more, so phodo can cancel that login too
                        var appleCode: String?
                        if await store.usesApple() {
                            appleCode = try await askAppleAgain()
                        }
                        try await store.deleteAccount(appleCode: appleCode)
                        dismiss()
                    } catch where error.isAppleCancel {
                        // closed Apple's sheet: nothing deleted, nothing to say
                    } catch {
                        deleteError = error.localizedDescription.lowercased()
                    }
                }
            }
        } message: {
            Text("all your posts, photos, friends and scrapbooks are deleted for good. this can't be undone.")
        }
    }

    @State private var confirmDelete = false
    @State private var deleteError: String?

    /// Apple's "confirm it's you" sheet, for the code that cancels the Apple login.
    /// It can't open while the "delete your account?" menu is still closing (that's why
    /// it never showed), so wait for that first, and try once more if it still fails.
    /// Closing it yourself stops the delete; if Apple can't show it at all, the account
    /// is deleted anyway, just without cancelling the Apple login.
    private func askAppleAgain() async throws -> String? {
        for attempt in 0..<2 {
            try? await Task.sleep(for: .milliseconds(attempt == 0 ? 600 : 900))
            do {
                return try await AppleSignIn.authorize().authorizationCode
            } catch where !error.isAppleCancel {
                print("[phodo] asking apple again failed (try \(attempt + 1)): \(error)")
            }
        }
        return nil
    }
}

/// Only @camicat sees this: send one notification to everyone with notifications on.
private struct PingEveryone: View {
    @Environment(AppStore.self) private var store
    @Environment(\.theme) private var theme
    @State private var title = "phodo ☾"
    @State private var message = "see what your friends are up to"
    @State private var reach: Int?
    @State private var working = false
    @State private var result: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            FieldLabel("ping everyone · only you see this")
            VStack(spacing: 8) {
                TextField("", text: $title, prompt: Text("title").foregroundStyle(theme.softInk.opacity(0.7)))
                    .font(PhFont.bold(18))
                InkLine()
                TextField("", text: $message, prompt: Text("message").foregroundStyle(theme.softInk.opacity(0.7)), axis: .vertical)
                    .font(PhFont.body(18)).lineLimit(1...3)
                InkLine()
            }
            .textInputAutocapitalization(.never)
            .onChange(of: title) { if title.count > 40 { title = String(title.prefix(40)) } }
            .onChange(of: message) { if message.count > 140 { message = String(message.prefix(140)) } }

            Button {
                Task { await check() }
            } label: {
                Text(working ? "checking…" : "send to everyone…").frame(maxWidth: .infinity)
            }
            .buttonStyle(OutlineButtonStyle())
            .disabled(working || clean(title).isEmpty || clean(message).isEmpty)

            if let result { Text(result).font(PhFont.mono(13)).foregroundStyle(theme.softInk) }
        }
        .alert("send to \(reach ?? 0) \(reach == 1 ? "person" : "people")?",
               isPresented: Binding(get: { reach != nil }, set: { if !$0 { reach = nil } })) {
            Button("cancel", role: .cancel) {}
            Button("send it") { Task { await send() } }
        } message: {
            Text("\(clean(title)): \(clean(message))\n\neveryone with notifications on gets this. it can't be unsent.")
        }
    }

    private func clean(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func check() async {
        working = true; result = nil
        defer { working = false }
        do {
            let n = try await store.broadcastReach(title: clean(title), body: clean(message))
            if n == 0 { result = "no one has notifications on yet" } else { reach = n }
        } catch {
            result = "couldn't check: \(error.localizedDescription.lowercased())"
        }
    }

    private func send() async {
        working = true
        defer { working = false }
        do {
            let n = try await store.broadcast(title: clean(title), body: clean(message))
            result = "sent to \(n) \(n == 1 ? "person" : "people") ✓"
        } catch {
            result = "didn't send: \(error.localizedDescription.lowercased())"
        }
    }
}
