import PhotosUI
import SwiftUI

/// Tab 2: post a moment. At least one a day is the goal; more is fine,
/// and you can fill in days you missed.
struct TodayView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.theme) private var theme

    // which day this post is for
    @State private var forDate = Date()
    @State private var pickingDay = false
    private var day: LocalDay { LocalDay(forDate) }

    // photo
    @State private var showLibrary = false
    @State private var baseImage: CGImage?          // downsampled original (≤2048px)
    @State private var edits = EditSettings()
    @State private var edited: UIImage?             // what the drop zone shows
    @State private var showCamera = false
    /// Which editor to show. Carries "is this a fresh pic?" with it, so the screen
    /// never opens with a stale value ("look good? / toss it" vs "edit / cancel").
    struct EditorRequest: Identifiable { let id = UUID(); let isNew: Bool }
    @State private var editor: EditorRequest?

    // text
    @State private var caption = ""
    @State private var selectedTags: [String] = []
    @State private var addingTag = false
    @State private var newTag = ""
    @State private var visibility = 0               // 0 friends, 1 everyone, 2 just me
    @FocusState private var captionFocused: Bool

    @State private var isPosting = false
    @State private var errorText: String?
    @State private var justPosted = false
    @State private var postedCount = 0      // vibration on each successful post
    @State private var writingWords = false  // "just write" without a pic
    @State private var promptPick = Int.random(in: 0..<100)   // which caption prompt to show

    /// Little nudges for the caption box; a different one each post.
    private static let photoPrompts = [
        "caption this masterpiece…", "what's the lore behind this?", "tell us everything…",
        "describe the vibe…", "so the story goes…",
    ]
    private static let wordPrompts = [
        "today in one sentence…", "what's living in your head today?", "dear diary…", "spill it ✎",
    ]
    private var captionPrompt: String {
        let list = edited == nil ? Self.wordPrompts : Self.photoPrompts
        return list[promptPick % list.count]
    }

    /// The details (caption, tags, who sees it, post) only show once there's something to post.
    private var hasDraft: Bool { edited != nil || writingWords }

    private let visibilities: [PostVisibility] = [.friends, .everyone, .justMe]

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 22) {
                    ScreenHeader(title: day == .today ? "today" : day.short, trailing: day.header)
                        .tintedBand()
                    status
                    composer
                    WeekStrip(selected: day) { picked in
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { forDate = picked.date }
                    }
                    dayPosts
                }
                .readableWidth()
                .padding(.top, 12).padding(.bottom, 24)
            }
            // typing a caption: bring the box up above the keyboard
            .onChange(of: captionFocused) { _, typing in
                guard typing else { return }
                Task {
                    try? await Task.sleep(for: .milliseconds(350))   // after the keyboard slides up
                    withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo("caption", anchor: .center) }
                }
            }
        }
        .scrollClipDisabled()   // lets the header band reach the screen edges
        .scrollDismissesKeyboard(.interactively)
        .phodoPage()
        // a firm thunk, then the "done" buzz
        .sensoryFeedback(.impact(weight: .heavy, intensity: 1), trigger: postedCount)
        .sensoryFeedback(.success, trigger: postedCount)
        .fullScreenCover(isPresented: $showLibrary) {
            LibraryPicker { image, settings in
                setBase(image)
                edits = settings
                renderEdits()
            }
            .environment(\.theme, theme)
        }
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker { image in
                PhotoSaver.save(image)       // keep a copy in their Photos, full quality
                if let data = image.jpegData(compressionQuality: 0.95) {
                    setBase(PhotoProcessor.downsample(data))
                    if baseImage != nil { openFreshEditor(after: .milliseconds(300)) }   // after the camera slides away
                }
            }
            .ignoresSafeArea()
        }
        .fullScreenCover(item: $editor) { request in
            if let baseImage {
                PhotoEditView(base: baseImage, settings: $edits, isNew: request.isNew,
                              onDone: { renderEdits() },
                              onToss: { withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { clearPhoto() } })
                    .environment(\.theme, theme)
            }
        }
        .sheet(isPresented: $pickingDay) {
            DayPickerSheet(date: $forDate)
                .environment(\.theme, theme)
                .presentationDetents([.height(500)])
                .presentationBackground(theme.bg)
        }
        .textPrompt("new tag", isPresented: $addingTag, text: $newTag,
                    placeholder: "#tag", confirm: "add") { addTag() }
    }

    // MARK: status + day picker

    private var status: some View {
        let count = store.myPosts.filter { $0.day == day }.count
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                if count == 0 {
                    if day != .today { Text("you missed this one. fill it in?") }
                } else {
                    Text("\(day == .today ? "today's" : "this day's") done ✓ · add more anytime")
                }
            }
            .font(PhFont.mono(13)).foregroundStyle(theme.softInk)

            HStack(spacing: 10) {
                Text("for").font(PhFont.mono(14)).foregroundStyle(theme.softInk)
                Button { pickingDay = true } label: {
                    HStack(spacing: 6) {
                        Text(day == .today ? "today · \(day.short)" : day.short)
                        Image(systemName: "chevron.down").font(.system(size: 11, weight: .medium))
                    }
                    .font(PhFont.mono(15))
                    .padding(.horizontal, 16).padding(.vertical, 9)
                    .background(Pill().fill(theme.chip))
                    .overlay(Pill().strokeBorder(theme.ink, lineWidth: Metrics.line))
                    .contentShape(Pill())
                }
                .buttonStyle(SquishStyle())
                .accessibilityLabel("posting for \(day.short). change the day")
                if day != .today {
                    Button { forDate = Date() } label: { TagChip(text: "back to today", dashed: true) }
                        .buttonStyle(SquishStyle())
                }
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: composer

    private var composer: some View {
        VStack(spacing: 22) {
            dropZone

            if hasDraft {
                Group {
                    VStack(spacing: 10) {
                        FieldLabel("caption")
                        TextField("", text: $caption, prompt: Text(captionPrompt).foregroundStyle(theme.softInk.opacity(0.7)),
                                  axis: .vertical)
                            .font(PhFont.body(22)).foregroundStyle(theme.ink)
                            .lineLimit(1...4)
                            .focused($captionFocused)
                            .toolbar {
                                ToolbarItemGroup(placement: .keyboard) {
                                    Spacer()
                                    Button("done") { captionFocused = false }.font(PhFont.bold(17))
                                }
                            }
                        InkLine()
                    }
                    .id("caption")
                    .riseIn(0)
                    VStack(spacing: 12) {
                        FieldLabel("tags")
                        FlowLayout(spacing: 10) {
                            ForEach(tagOptions, id: \.self) { tag in
                                Button { toggleTag(tag) } label: {
                                    TagChip(text: "#\(tag)", selected: selectedTags.contains(tag))
                                }
                                .buttonStyle(.plain)
                            }
                            Button { addingTag = true } label: { TagChip(text: "+ add", dashed: true) }
                                .buttonStyle(SquishStyle())
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .riseIn(1)
                    VStack(spacing: 10) {
                        FieldLabel("who sees it", alignment: .center)
                        PillToggle(options: visibilities.map(\.label), selection: $visibility)
                            .frame(maxWidth: .infinity)
                        if visibilities[visibility] == .everyone {
                            Text("anyone on phodo can see this in explore")
                                .font(PhFont.mono(12)).foregroundStyle(theme.softInk)
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .riseIn(2)
                    if let errorText {
                        Text(errorText).font(PhFont.mono(13)).foregroundStyle(theme.ink)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Button { Task { await post() } } label: {
                        if isPosting { ProgressView().tint(theme.bg) }
                        else { Text(justPosted ? "posted ✓" : (day == .today ? "post it" : "post for \(day.short)")) }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(isPosting || (edited == nil && caption.trimmingCharacters(in: .whitespaces).isEmpty))
                    .riseIn(3)
                    if writingWords && edited == nil {
                        Button("start over") {
                            captionFocused = false
                            withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { resetComposer() }
                        }
                        .font(PhFont.mono(13)).foregroundStyle(theme.softInk)
                        .riseIn(4)
                    }
                }
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: hasDraft)
    }

    @ViewBuilder
    private var dropZone: some View {
        if let edited {
            VStack(spacing: 14) {
                TrimFrame(trim: PixelTrim(rawValue: store.me.nameTrim)) {
                    Image(uiImage: edited).resizable().scaledToFit()
                }
                HStack(spacing: 10) {
                    Button { editor = EditorRequest(isNew: false) } label: { TagChip(text: "edit") }.buttonStyle(SquishStyle())
                    Button { showLibrary = true } label: { TagChip(text: "swap") }.buttonStyle(SquishStyle())
                    Spacer()
                    Button { clearPhoto() } label: { TagChip(text: "remove", dashed: true) }.buttonStyle(SquishStyle())
                }
            }
        } else {
            TrimFrame(trim: PixelTrim(rawValue: store.me.nameTrim)) {
            VStack(spacing: 18) {
                Image(systemName: "plus.circle").font(.system(size: 56, weight: .thin))
                Text(day == .today ? "drop today's pic" : "drop a pic from \(day.short)").font(PhFont.bold(28))
                    .multilineTextAlignment(.center)
                HStack(spacing: 10) {
                    if CameraPicker.isAvailable && day == .today {
                        Button { showCamera = true } label: { TagChip(text: "take one", selected: true) }
                            .buttonStyle(SquishStyle())
                    }
                    Button { showLibrary = true } label: {
                        TagChip(text: "pick one", selected: !(CameraPicker.isAvailable && day == .today))
                    }
                    .buttonStyle(SquishStyle())
                }
                if !writingWords {
                    Button {
                        writingWords = true
                        Task { try? await Task.sleep(for: .milliseconds(350)); captionFocused = true }
                    } label: {
                        Text("or just write ✎").font(PhFont.mono(14)).foregroundStyle(theme.softInk)
                    }
                    .buttonStyle(SquishStyle())
                    .padding(.top, 4)
                    .transition(.opacity)
                }
            }
            .padding(20)
            .foregroundStyle(theme.ink)
            // a big square: the landing is mostly this
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .aspectRatio(1, contentMode: .fit)
            .background(Rectangle().fill(theme.sunken).overlay(Rectangle().fill(theme.ink.opacity(0.08))))
            // no extra line when the trim is the border
            .overlay(Rectangle().stroke(theme.ink.opacity(store.me.nameTrim.isEmpty ? 0.5 : 0), lineWidth: Metrics.line))
            }
        }
    }

    /// Everything you've posted for the selected day, with real photos.
    @ViewBuilder
    private var dayPosts: some View {
        let posts = store.myPosts.filter { $0.day == day }
        if !posts.isEmpty {
            VStack(spacing: 14) {
                HStack {
                    Text(day == .today ? "today so far" : "\(day.short) so far").font(PhFont.bold(22))
                    Spacer()
                    Text("\(posts.count)").font(PhFont.mono(14)).foregroundStyle(theme.softInk)
                }
                InkLine()
                Masonry(items: posts, weight: { ($0.hasPhoto ? $0.aspect : 0.2) + 0.3 }) { post in
                    PostCard(post: post)
                }
            }
            .padding(.top, 8)
        }
    }

    /// The 5 suggestions, plus any tag you've picked or typed for THIS post
    /// (so you can see and un-pick it). Nothing extra sticks around afterwards.
    private var tagOptions: [String] {
        let suggested = store.recentTags
        return suggested + selectedTags.filter { !suggested.contains($0) }
    }

    // MARK: actions

    /// Straight to "look good?" after taking / picking a pic.
    /// Waits until the camera / photo picker has fully slid away (iOS ignores a
    /// new full-screen view while another is still closing), then opens it.
    private func openFreshEditor(after delay: Duration) {
        Task { @MainActor in
            try? await Task.sleep(for: delay)
            for _ in 0..<40 where Self.somethingIsPresented() {
                try? await Task.sleep(for: .milliseconds(50))
            }
            editor = EditorRequest(isNew: true)
        }
    }

    @MainActor
    private static func somethingIsPresented() -> Bool {
        let root = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }.first
        return root?.presentedViewController != nil
    }

    private func setBase(_ image: CGImage?) {
        guard let image else { errorText = "couldn't open that pic"; return }
        baseImage = image
        edits = EditSettings()
        edited = UIImage(cgImage: image)
        errorText = nil
    }

    private func renderEdits() {
        guard let baseImage else { return }
        edited = UIImage(cgImage: PhotoEditor.render(baseImage, edits))
    }

    private func clearPhoto() {
        baseImage = nil; edited = nil; edits = EditSettings()
    }

    /// After posting: back to the clean landing look.
    private func resetComposer() {
        clearPhoto(); caption = ""; selectedTags = []; errorText = nil; writingWords = false
        promptPick += 1
    }

    private func toggleTag(_ tag: String) {
        if let i = selectedTags.firstIndex(of: tag) { selectedTags.remove(at: i) } else { selectedTags.append(tag) }
    }

    private func addTag() {
        let tag = newTag.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "_" }
        newTag = ""
        guard !tag.isEmpty else { return }
        if !selectedTags.contains(tag) { selectedTags.append(tag) }
    }

    private func post() async {
        isPosting = true
        defer { isPosting = false }
        captionFocused = false
        let photo = baseImage.flatMap { PhotoProcessor.process(PhotoEditor.render($0, edits)) }
        let draft = PostDraft(day: day, caption: caption.trimmingCharacters(in: .whitespacesAndNewlines),
                              tags: selectedTags, visibility: visibilities[visibility], photo: photo)
        do {
            try await store.publish(draft)
            postedCount += 1
            withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { resetComposer() }
            justPosted = true
            try? await Task.sleep(for: .seconds(2))
            justPosted = false
        } catch {
            errorText = error.localizedDescription.lowercased()
        }
    }
}

/// Slides up a little and fades in; each `index` waits a beat longer, so the
/// sections arrive one after another from the bottom.
private struct Rise: ViewModifier {
    let shown: Bool
    func body(content: Content) -> some View {
        content.opacity(shown ? 1 : 0).offset(y: shown ? 0 : 36)
    }
}

private extension View {
    func riseIn(_ index: Int) -> some View {
        transition(.asymmetric(
            insertion: .modifier(active: Rise(shown: false), identity: Rise(shown: true))
                .animation(.spring(response: 0.5, dampingFraction: 0.82).delay(0.06 * Double(index))),
            removal: .opacity.animation(.easeOut(duration: 0.15))))
    }
}

/// Which day you're posting for: quick picks for the last few days, plus a calendar,
/// all in the app's colors (the system picker was grey).
private struct DayPickerSheet: View {
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Binding var date: Date

    private var recent: [Date] {
        (0..<5).compactMap { Calendar.current.date(byAdding: .day, value: -$0, to: Date()) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Text("posting for").font(PhFont.bold(22))
                Spacer()
                Button("done") { dismiss() }.font(PhFont.bold(17))
            }
            .padding(.top, 22)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(recent, id: \.self) { d in
                        Button {
                            date = d
                            dismiss()
                        } label: {
                            TagChip(text: label(d), selected: LocalDay(d) == LocalDay(date))
                        }
                        .buttonStyle(SquishStyle())
                    }
                }
                .padding(1)
            }

            DatePicker("", selection: $date, in: ...Date(), displayedComponents: .date)
                .datePickerStyle(.graphical)
                .labelsHidden()
                .tint(theme.ink)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous).fill(theme.card))
                .overlay(RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous).strokeBorder(theme.ink, lineWidth: Metrics.line))
            Spacer(minLength: 0)
        }
        .foregroundStyle(theme.ink)
        .padding(.horizontal, Metrics.margin)
        .preferredColorScheme(theme.isDark ? .dark : .light)
        .sensoryFeedback(.selection, trigger: LocalDay(date))
    }

    private func label(_ d: Date) -> String {
        let day = LocalDay(d)
        if day == .today { return "today" }
        if day == LocalDay(Calendar.current.date(byAdding: .day, value: -1, to: Date())!) { return "yesterday" }
        return d.formatted(.dateTime.weekday(.abbreviated)).lowercased()
    }
}

/// The drop box as a little instant photo: a paper frame, a strip of tape on top,
/// and the date written along the thick bottom edge.
/// A strip of see-through tape with little pinked ends.
struct WashiTape: View {
    @Environment(\.theme) private var theme
    /// Tape color; defaults to the theme's accent. Use a light one on darker paper.
    var tint: Color? = nil
    var body: some View {
        Rectangle()
            .fill(tint ?? theme.accent.opacity(0.55))
            .overlay {
                // faint stripes, like printed tape
                HStack(spacing: 7) {
                    ForEach(0..<9, id: \.self) { _ in Rectangle().fill(theme.card.opacity(0.35)).frame(width: 3) }
                }
            }
            .frame(width: 96, height: 26)
            .mask(ZigzagEnds())
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

struct ZigzagEnds: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        let teeth = 5, depth: CGFloat = 4, step = r.height / CGFloat(teeth)
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        for i in 0..<teeth {
            p.addLine(to: CGPoint(x: r.maxX - depth, y: r.minY + step * (CGFloat(i) + 0.5)))
            p.addLine(to: CGPoint(x: r.maxX, y: r.minY + step * CGFloat(i + 1)))
        }
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        for i in (0..<teeth).reversed() {
            p.addLine(to: CGPoint(x: r.minX + depth, y: r.minY + step * (CGFloat(i) + 0.5)))
            p.addLine(to: CGPoint(x: r.minX, y: r.minY + step * CGFloat(i)))
        }
        p.closeSubpath()
        return p
    }
}

/// The last 7 days: your pic for each day you posted, a dotted circle for the ones you didn't.
/// Tap a day to post for (or look at) it.
private struct WeekStrip: View {
    @Environment(AppStore.self) private var store
    @Environment(\.theme) private var theme
    let selected: LocalDay
    let pick: (LocalDay) -> Void

    private var days: [LocalDay] {
        (0..<7).reversed().compactMap { Calendar.current.date(byAdding: .day, value: -$0, to: Date()) }.map { LocalDay($0) }
    }

    var body: some View {
        let posted = days.filter { d in store.myPosts.contains { $0.day == d } }.count
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("this week").font(PhFont.bold(20))
                Spacer()
                Text("\(posted)/7").font(PhFont.mono(14)).foregroundStyle(theme.softInk)
            }
            HStack(spacing: 0) {
                ForEach(days, id: \.self) { d in
                    Button { pick(d) } label: { dot(d) }
                        .buttonStyle(SquishStyle())
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(.top, 6)
    }

    private func dot(_ d: LocalDay) -> some View {
        let post = store.myPosts.first { $0.day == d && $0.hasPhoto } ?? store.myPosts.first { $0.day == d }
        let isSelected = d == selected
        return VStack(spacing: 6) {
            ZStack {
                if let post, post.hasPhoto {
                    PhotoTile(image: post.image, url: post.thumbURL, tint: post.tint, aspect: 1, seed: post.id.hashValue)
                        .clipShape(Circle())
                } else if post != nil {
                    Circle().fill(theme.chip)
                    Image(systemName: "text.alignleft").font(.system(size: 13, weight: .light))
                } else {
                    Circle().strokeBorder(theme.ink.opacity(0.45), style: StrokeStyle(lineWidth: Metrics.line, dash: [3, 3]))
                }
            }
            .frame(width: 38, height: 38)
            .overlay(Circle().strokeBorder(theme.ink, lineWidth: post != nil ? Metrics.line : 0))
            .padding(3)
            .overlay(Circle().strokeBorder(theme.ink, lineWidth: isSelected ? 1.5 : 0))
            Text(d == .today ? "today" : d.date.formatted(.dateTime.weekday(.narrow)).lowercased())
                .font(PhFont.mono(11))
                .foregroundStyle(isSelected ? theme.ink : theme.softInk)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(d.short)\(post == nil ? ", nothing posted" : ", posted")")
    }
}
