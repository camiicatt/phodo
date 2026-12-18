import SwiftUI

/// What ⋯ on a post opens: a small sheet in phodo's own style (instead of the
/// system menu). Delete, block and report ask "sure?" right here, no system dialog.
struct PostOptionsSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    let post: Post
    @Binding var height: CGFloat
    /// Runs after the sheet closes, for things that open another sheet.
    let then: (PostOptionsSheet.After) -> Void

    enum After { case save, profile }
    private enum Step { case main, report, delete, block }
    @State private var step: Step = .main

    private var isMine: Bool { post.author.id == store.me.id }
    private var liked: Bool { store.isLiked(post.id) }
    private var current: PostVisibility { store.post(post.id)?.visibility ?? post.visibility }
    private let reasons = ["spam", "mean or bullying", "nudity or sexual", "violence or danger", "something else"]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch step {
            case .main: main
            case .report:
                header("report this post?", "we'll review it. they won't know who reported.")
                ForEach(reasons, id: \.self) { reason in
                    row(nil, reason, last: reason == reasons.last) {
                        Task { await store.report(post, reason: reason) }
                        dismiss()
                    }
                }
                neverMind
            case .delete:
                header("delete this post?", "the photo is deleted for good.")
                Button("yes, delete it") { Task { await store.deletePost(post) }; dismiss() }
                    .buttonStyle(PrimaryButtonStyle())
                neverMind
            case .block:
                header("block @\(post.author.username)?", "you won't see each other's posts, and you'll stop being friends.")
                Button("yes, block") { Task { await store.block(post.author) }; dismiss() }
                    .buttonStyle(PrimaryButtonStyle())
                neverMind
            }
        }
        .foregroundStyle(theme.ink)
        .padding(.horizontal, Metrics.margin)
        .padding(.top, 24).padding(.bottom, 12)
        // the sheet is exactly as tall as what's in it
        .background(GeometryReader { geo in
            Color.clear
                .onAppear { height = geo.size.height }
                .onChange(of: geo.size.height) { _, h in height = h }
        })
        .frame(maxHeight: .infinity, alignment: .top)
        .animation(.snappy, value: step)
        .sensoryFeedback(.warning, trigger: step) { _, now in now == .delete || now == .block }
    }

    @ViewBuilder
    private var main: some View {
        row(store.isSaved(post.id) ? "bookmark.fill" : "bookmark", "save to a scrapbook") { dismiss(); then(.save) }
        row(liked ? "heart.slash" : "heart", liked ? "unlove" : "love") {
            Task { await store.toggleLike(post) }
            dismiss()
        }
        if isMine {
            VStack(alignment: .leading, spacing: 10) {
                Text("who sees it").font(PhFont.mono(13)).foregroundStyle(theme.softInk)
                PillToggle(options: PostVisibility.allCases.map(\.label), selection: Binding(
                    get: { PostVisibility.allCases.firstIndex(of: current) ?? 0 },
                    set: { i in Task { await store.setVisibility(post, to: PostVisibility.allCases[i]) } }
                ), fill: true)
            }
            .padding(.vertical, 14)
            divider
            row("trash", "delete post", last: true) { step = .delete }
        } else {
            row("person", "see @\(post.author.username)") { dismiss(); then(.profile) }
            if store.status(of: post.author.id) == nil {
                row("person.badge.plus", "add @\(post.author.username)") {
                    Task { await store.addFriend(post.author) }
                    dismiss()
                }
            }
            row("flag", "report", chevron: true) { step = .report }
            row("hand.raised", "block @\(post.author.username)", last: true) { step = .block }
        }
    }

    private func row(_ icon: String?, _ label: String, chevron: Bool = false, last: Bool = false,
                     action: @escaping () -> Void) -> some View {
        VStack(spacing: 0) {
            Button(action: action) {
                HStack(spacing: 14) {
                    if let icon {
                        Image(systemName: icon).font(.system(size: 17, weight: .light)).frame(width: 24)
                    }
                    Text(label).font(PhFont.body(17)).lineLimit(1)
                    Spacer(minLength: 0)
                    if chevron { Image(systemName: "chevron.right").font(.system(size: 13, weight: .light)) }
                }
                .padding(.vertical, 14)
                .contentShape(Rectangle())
            }
            .buttonStyle(SquishStyle())
            if !last { divider }
        }
    }

    private var divider: some View {
        Rectangle().fill(theme.ink.opacity(0.18)).frame(height: Metrics.line)
    }

    private func header(_ title: String, _ note: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(PhFont.bold(20))
            Text(note).font(PhFont.mono(12)).foregroundStyle(theme.softInk)
        }
        .padding(.bottom, 16)
    }

    private var neverMind: some View {
        Button("never mind") { step = .main }
            .font(PhFont.mono(14)).foregroundStyle(theme.softInk)
            .frame(maxWidth: .infinity)
            .padding(.top, 14)
    }
}
