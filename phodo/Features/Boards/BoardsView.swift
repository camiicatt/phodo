import SwiftUI

/// Your scrapbooks: saved collections, shown as the third option on your profile
/// (pics · journal · scrapbooks). Save anything by holding a post or tapping its bookmark.
struct ScrapbooksSection: View {
    @Environment(AppStore.self) private var store
    @Environment(\.theme) private var theme
    @State private var selectedID: UUID?
    @State private var creating = false
    @State private var renaming: Board?
    @State private var editing: Board?
    @State private var renameNext: Board?
    @State private var optionsHeight: CGFloat = 230
    @State private var nameField = ""

    var body: some View {
        let board = store.boards.first { $0.id == selectedID } ?? store.boards.first
        let posts = board?.postIDs.compactMap { store.post($0) } ?? []

            VStack(spacing: 18) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(store.boards) { b in
                            Button { selectedID = b.id } label: {
                                TagChip(text: "#\(b.name)\(b.isPublic ? " ◎" : "")", selected: b.id == board?.id)
                            }
                                .buttonStyle(.plain)
                        }
                        Button { nameField = ""; creating = true } label: { TagChip(text: "+ new", dashed: true) }
                            .buttonStyle(SquishStyle())
                    }
                    .padding(1)
                }

                // who can see it, and everything you can change about it, in one small line
                if let board {
                    HStack {
                        Text("\(posts.count) saved · \(board.isPublic ? "public" : "only you")")
                            .font(PhFont.mono(13)).foregroundStyle(theme.softInk)
                        Spacer()
                        Button { editing = board } label: {
                            Image(systemName: "ellipsis").font(.system(size: 17, weight: .medium))
                                .frame(width: 44, height: 32, alignment: .trailing)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(SquishStyle())
                        .accessibilityLabel("scrapbook options")
                    }
                }

                if store.boards.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("no scrapbooks yet").font(PhFont.bold(24))
                        Text("hold any post to save it")
                            .font(PhFont.mono(14)).foregroundStyle(theme.softInk)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else if posts.isEmpty {
                    Text("nothing saved here yet. hold any post to save it")
                        .font(PhFont.mono(14)).foregroundStyle(theme.softInk)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Masonry(items: posts, weight: { ($0.hasPhoto ? $0.aspect : 0.2) + 0.35 }) { post in
                        PostCard(post: post, showAuthor: true)
                    }
                }
            }
            .foregroundStyle(theme.ink)
        .textPrompt("new scrapbook", isPresented: $creating, text: $nameField,
                    placeholder: "name it", confirm: "make it") {
            Task { selectedID = await store.createBoard(named: nameField)?.id }
        }
        .textPrompt("rename scrapbook",
                    isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }),
                    text: $nameField, placeholder: "new name", confirm: "save") {
            if let b = renaming { Task { await store.renameBoard(b.id, to: nameField) } }
        }
        .sheet(item: $editing, onDismiss: {
            if let b = renameNext { nameField = b.name; renaming = b }
            renameNext = nil
        }) { b in
            BoardOptionsSheet(board: b, height: $optionsHeight) { renameNext = b }
                .environment(\.theme, theme)
                .presentationDetents([.height(optionsHeight)])
                .presentationBackground(theme.bg)
        }
    }
}
