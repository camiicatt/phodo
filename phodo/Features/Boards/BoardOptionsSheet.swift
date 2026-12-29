import SwiftUI

/// What ⋯ on a scrapbook opens: the same small sheet as ⋯ on a post
/// (see `PostOptionsSheet`), never the system menu. Delete asks "sure?" right here.
struct BoardOptionsSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    let board: Board
    @Binding var height: CGFloat
    /// Renaming opens its own sheet, so it waits for this one to close.
    let rename: () -> Void
    @State private var deleting = false

    private var isPublic: Bool { store.boards.first { $0.id == board.id }?.isPublic ?? board.isPublic }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if deleting {
                VStack(alignment: .leading, spacing: 4) {
                    Text("delete #\(board.name)?").font(PhFont.bold(20))
                    Text("the posts stay. only the scrapbook goes.").font(PhFont.mono(12)).foregroundStyle(theme.softInk)
                }
                .padding(.bottom, 16)
                Button("yes, delete it") { Task { await store.deleteBoard(board.id) }; dismiss() }
                    .buttonStyle(PrimaryButtonStyle())
                Button("never mind") { deleting = false }
                    .font(PhFont.mono(14)).foregroundStyle(theme.softInk)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 14)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Text("who sees it").font(PhFont.mono(13)).foregroundStyle(theme.softInk)
                    PillToggle(options: ["only you", "public"], selection: Binding(
                        get: { isPublic ? 1 : 0 },
                        set: { i in Task { await store.setBoardPublic(board.id, i == 1) } }
                    ), fill: true)
                }
                .padding(.bottom, 14)
                divider
                row("pencil", "rename") { rename(); dismiss() }
                divider
                row("trash", "delete scrapbook") { deleting = true }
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
        .animation(.snappy, value: deleting)
        .sensoryFeedback(.warning, trigger: deleting) { _, now in now }
    }

    private var divider: some View {
        Rectangle().fill(theme.ink.opacity(0.18)).frame(height: Metrics.line)
    }

    private func row(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.system(size: 17, weight: .light)).frame(width: 24)
                Text(label).font(PhFont.body(17))
                Spacer(minLength: 0)
            }
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(SquishStyle())
    }
}
