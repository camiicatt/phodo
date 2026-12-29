import SwiftUI

/// Under the photo in the viewer: the latest couple of comments as little
/// bubbles, and a "say something nice" pill. Tap anywhere to open the sheet.
struct CommentsPreview: View {
    @Environment(\.theme) private var theme
    let comments: [Comment]
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(comments.suffix(2)) { c in
                    HStack(spacing: 6) {
                        Text("@\(c.author.username)").font(PhFont.bold(14))
                        Text(c.text).font(PhFont.body(16))
                    }
                    .lineLimit(1)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Pill().fill(theme.card))
                    .overlay(Pill().strokeBorder(theme.ink, lineWidth: Metrics.line))
                }
                HStack(spacing: 8) {
                    Image(systemName: "bubble.left").font(.system(size: 14, weight: .light))
                    Text("say something nice").font(PhFont.mono(14))
                    Spacer(minLength: 0)
                    if comments.count > 2 {
                        Text("all \(comments.count)").font(PhFont.mono(13))
                    }
                }
                .foregroundStyle(theme.softInk)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(Pill().fill(theme.card.opacity(0.6)))
                .overlay(Pill().strokeBorder(theme.ink.opacity(0.5),
                                          style: StrokeStyle(lineWidth: Metrics.line, dash: [4, 3])))
            }
            .foregroundStyle(theme.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(SquishStyle())
        .accessibilityLabel(comments.isEmpty ? "add a comment" : "\(comments.count) comments")
    }
}

/// Every comment on a post, plus the little composer (30 characters max).
struct CommentsSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.theme) private var theme
    let post: Post

    private var comments: [Comment] { store.cachedComments(on: post) }
    private var loading: Bool { !store.hasLoadedComments(on: post) }

    @State private var text = ""
    @State private var problem: CommentRules.Problem?
    @State private var sending = false
    @State private var failed = false
    @State private var sent = 0
    @State private var replyTaps = 0
    @State private var reported: Comment?
    /// Answering this comment (the composer says so); nil = commenting on the post.
    @State private var replyingTo: Comment?
    /// The one you just sent, so the list scrolls to it (a reply lands mid-list, not at the end).
    @State private var justSent: UUID?
    /// Threads showing their replies. Replies start tucked away ("view 2 replies").
    @State private var opened: Set<UUID> = []
    /// Whose profile is open (tapped their pic or @name).
    @State private var viewing: Person?
    @FocusState private var typing: Bool

    private var left: Int { CommentRules.maxLength - text.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("comments").font(PhFont.bold(22))
                if !comments.isEmpty {
                    Text("\(comments.count)").font(PhFont.mono(14)).foregroundStyle(theme.softInk)
                }
                Spacer()
            }
            .padding(.top, 22)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        if loading {
                            ProgressView().frame(maxWidth: .infinity).padding(.top, 16)
                        } else if comments.isEmpty {
                            Text("no comments yet. be the first ☾")
                                .font(PhFont.mono(14)).foregroundStyle(theme.softInk)
                                .padding(.top, 8)
                        }
                        ForEach(store.commentThreads(on: post), id: \.comment.id) { thread in
                            row(thread.comment).id(thread.comment.id)
                            if !thread.replies.isEmpty {
                                let open = opened.contains(thread.comment.id)
                                if open {
                                    ForEach(thread.replies) { r in
                                        row(r, isReply: true).id(r.id)
                                            .transition(.opacity.combined(with: .move(edge: .top)))
                                    }
                                }
                                repliesToggle(thread.comment.id, count: thread.replies.count, open: open)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
                .scrollDismissesKeyboard(.interactively)
                .inkScrollBar()
                .onChange(of: comments.count) {
                    if let id = justSent ?? comments.last?.id { withAnimation { proxy.scrollTo(id, anchor: .bottom) } }
                }
                .onChange(of: replyingTo) { _, parent in
                    // keep the comment you're answering in view above the keyboard
                    guard let parent else { return }
                    Task {
                        try? await Task.sleep(for: .milliseconds(350))
                        withAnimation { proxy.scrollTo(parent.id, anchor: .bottom) }
                    }
                }
                .onChange(of: typing) { _, now in
                    guard now, replyingTo == nil, let last = comments.last else { return }
                    Task {
                        try? await Task.sleep(for: .milliseconds(350))
                        withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
                    }
                }
            }

            composer
        }
        .foregroundStyle(theme.ink)
        .padding(.horizontal, Metrics.margin)
        .padding(.bottom, 10)
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: comments.map(\.id))
        .task { await store.loadComments(on: post) }   // shows what's cached right away, then freshens
        .background(theme.bg.ignoresSafeArea())
        .sensoryFeedback(.success, trigger: sent)
        .sensoryFeedback(.selection, trigger: replyTaps)
        .sheet(item: $viewing) { person in
            PersonProfileView(person: person).environment(\.theme, theme)
        }
        .animation(.easeOut(duration: 0.15), value: replyingTo?.id)
        .sensoryFeedback(.error, trigger: problem) { _, new in new != nil }
        .confirmationDialog("report this comment?", isPresented: Binding(
            get: { reported != nil }, set: { if !$0 { reported = nil } }),
            titleVisibility: .visible, presenting: reported) { c in
            Button("report", role: .destructive) { Task { await store.reportComment(c) } }
        } message: { c in
            Text("\"\(c.text)\" from @\(c.author.username)")
        }
    }

    /// "—— view 3 replies" under a comment, or "—— hide replies" once they're showing.
    private func repliesToggle(_ id: UUID, count: Int, open: Bool) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.2)) {
                if open { opened.remove(id) } else { opened.insert(id) }
            }
            replyTaps += 1
        } label: {
            HStack(spacing: 8) {
                Rectangle().fill(theme.softInk).frame(width: 22, height: Metrics.line)
                Text(open ? "hide replies" : "view \(count) \(count == 1 ? "reply" : "replies")")
                    .font(PhFont.mono(12)).foregroundStyle(theme.softInk)
            }
            .padding(.vertical, 4).padding(.trailing, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(SquishStyle())
        .padding(.leading, 40)
        .accessibilityLabel(open ? "hide replies" : "show \(count) \(count == 1 ? "reply" : "replies")")
    }

    /// Your own name does nothing here: your profile is its own tab.
    private func open(_ person: Person) {
        guard person.id != store.me.id else { return }
        typing = false
        viewing = person
    }

    private func row(_ c: Comment, isReply: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Button { open(c.author) } label: {
                Avatar(person: c.author, size: isReply ? 24 : 30)
            }
            .buttonStyle(SquishStyle())
            .accessibilityLabel("@\(c.author.username)'s profile")
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Button { open(c.author) } label: {
                        Text("@\(c.author.username)").font(PhFont.bold(isReply ? 14 : 15))
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("opens their profile")
                    Text(Date().timeIntervalSince(c.createdAt) < 60 ? "now"
                         : c.createdAt.formatted(.relative(presentation: .numeric, unitsStyle: .narrow)))
                        .font(PhFont.mono(11)).foregroundStyle(theme.softInk)
                }
                Text(c.text).font(PhFont.body(isReply ? 16 : 18))
                Button { startReply(to: c) } label: {
                    Text(replyingTo?.id == c.id ? "replying…" : "reply")
                        .font(PhFont.mono(12)).foregroundStyle(theme.softInk)
                        .padding(.vertical, 4).padding(.trailing, 12)
                        .contentShape(Rectangle())
                }
                .buttonStyle(SquishStyle())
                .accessibilityLabel("reply to @\(c.author.username)")
            }
            Spacer(minLength: 0)
        }
        // replies sit under their comment, tucked in behind a thin line
        .padding(.leading, isReply ? 40 : 0)
        .overlay(alignment: .leading) {
            if isReply {
                Rectangle().fill(theme.ink.opacity(0.25)).frame(width: Metrics.line)
                    .padding(.leading, 14).padding(.vertical, -6)
            }
        }
        .contentShape(Rectangle())
        .contextMenu {
            Button("reply", systemImage: "arrowshape.turn.up.left") { startReply(to: c) }
            if store.canDelete(c, on: post) {
                Button("delete", systemImage: "trash", role: .destructive) {
                    Task { await store.deleteComment(c) }
                }
            }
            if c.author.id != store.me.id {
                Button("report", systemImage: "flag") { reported = c }
            }
        }
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func startReply(to c: Comment) {
        withAnimation(.easeOut(duration: 0.15)) { replyingTo = c }
        replyTaps += 1
        typing = true
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let parent = replyingTo {
                HStack(spacing: 8) {
                    Image(systemName: "arrowshape.turn.up.left").font(.system(size: 12, weight: .light))
                    Text("replying to @\(parent.author.username)").font(PhFont.mono(13)).lineLimit(1)
                    Spacer(minLength: 0)
                    Button {
                        withAnimation(.easeOut(duration: 0.15)) { replyingTo = nil }
                    } label: {
                        Image(systemName: "xmark").font(.system(size: 12, weight: .medium))
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(SquishStyle())
                    .accessibilityLabel("cancel reply")
                }
                .foregroundStyle(theme.softInk)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(CommentRules.quickPicks, id: \.self) { pick in
                        Button { text = pick; problem = nil; typing = true } label: {
                            Text(pick).font(PhFont.mono(13))
                                .padding(.horizontal, 12).padding(.vertical, 7)
                                .background(Pill().fill(theme.chip))
                                .overlay(Pill().strokeBorder(theme.ink, lineWidth: Metrics.line))
                        }
                        .buttonStyle(SquishStyle())
                    }
                }
                .padding(1)
            }

            HStack(spacing: 10) {
                TextField("", text: $text,
                          prompt: Text(replyingTo.map { "reply to @\($0.author.username)" } ?? "say something nice")
                            .foregroundStyle(theme.softInk.opacity(0.7)))
                    .font(PhFont.body(18))
                    .textInputAutocapitalization(.never)
                    .focused($typing)
                    .submitLabel(.send)
                    .onSubmit(send)
                    .onChange(of: text) {
                        if text.count > CommentRules.maxLength { text = String(text.prefix(CommentRules.maxLength)) }
                        if problem != nil { problem = nil }
                        failed = false
                    }
                Text("\(left)")
                    .font(PhFont.mono(12))
                    .foregroundStyle(left <= 5 ? theme.ink : theme.softInk)
                    .monospacedDigit()
                Button(action: send) {
                    Image(systemName: "arrow.up").font(.system(size: 15, weight: .medium))
                        .foregroundStyle(theme.bg)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(theme.ink))
                }
                .buttonStyle(SquishStyle())
                .disabled(sending || text.trimmingCharacters(in: .whitespaces).isEmpty)
                .opacity(text.trimmingCharacters(in: .whitespaces).isEmpty ? 0.4 : 1)
                .accessibilityLabel("send")
            }
            .padding(.leading, 16).padding(.trailing, 6).padding(.vertical, 6)
            .background(Pill().fill(theme.card))
            .overlay(Pill().strokeBorder(theme.ink, lineWidth: Metrics.line))

            if let message = problem?.message ?? (failed ? "couldn't post that. try again?" : nil) {
                Text(message).font(PhFont.mono(12)).foregroundStyle(theme.ink)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(.easeOut(duration: 0.15), value: problem)
    }

    private func send() {
        guard !sending else { return }
        sending = true
        let draft = text, parent = replyingTo
        if let parent { opened.insert(parent.replyTo ?? parent.id) }
        Task {
            defer { sending = false }
            do {
                let new = try await store.addComment(draft, on: post, replyingTo: parent)
                justSent = new.id
                text = ""
                replyingTo = nil
                sent += 1
            } catch let p as CommentRules.Problem {
                problem = p
            } catch {
                failed = true
            }
        }
    }
}

/// The comments sheet opened straight from a post in a grid (the speech-bubble button).
typealias PostComments = CommentsSheet
