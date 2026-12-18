import SwiftUI

/// Your scrapbooks: saved collections, shown as the third option on your profile
/// (pics · journal · scrapbooks). Save anything by holding a post or tapping its bookmark.
struct ScrapbooksSection: View {
    @Environment(AppStore.self) private var store
    @Environment(\.theme) private var theme
    @State private var selectedID: UUID?
    @State private var creating = false
    @State private var renaming: Board?
    @State private var deleting: Board?
    @State private var nameField = ""

    var body: some View {
        let board = store.boards.first { $0.id == selectedID } ?? store.boards.first
        let posts = board?.postIDs.compactMap { store.post($0) } ?? []

            VStack(spacing: 18) {
                if let board {
                    HStack {
                        Toggle(isOn: Binding(get: { board.isPublic },
                                             set: { on in Task { await store.setBoardPublic(board.id, on) } })) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("public scrapbook").font(PhFont.body(17))
                                Text(board.isPublic ? "shows on your profile for anyone" : "only you can see it")
                                    .font(PhFont.mono(12)).foregroundStyle(theme.softInk)
                            }
                        }
                    }
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(store.boards) { b in
                            Button { selectedID = b.id } label: {
                                TagChip(text: "#\(b.name)\(b.isPublic ? " ◎" : "")", selected: b.id == board?.id)
                            }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button { nameField = b.name; renaming = b } label: { Label("rename", systemImage: "pencil") }
                                    Button { Task { await store.setBoardPublic(b.id, !b.isPublic) } } label: {
                                        Label(b.isPublic ? "make private" : "make public",
                                              systemImage: b.isPublic ? "lock" : "globe")
                                    }
                                    Button(role: .destructive) { deleting = b } label: { Label("delete scrapbook", systemImage: "trash") }
                                }
                        }
                        Button { nameField = ""; creating = true } label: { TagChip(text: "+ new", dashed: true) }
                            .buttonStyle(SquishStyle())
                    }
                    .padding(1)
                }

                if store.boards.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("no scrapbooks yet").font(PhFont.bold(24))
                        Text("hold any post to save it, or start a scrapbook with + new")
                            .font(PhFont.mono(14)).foregroundStyle(theme.softInk)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else if posts.isEmpty {
                    Text("nothing saved here yet. hold any post to save it")
                        .font(PhFont.mono(14)).foregroundStyle(theme.softInk)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Text(posts.count == 1 ? "1 saved" : "\(posts.count) saved")
                        .font(PhFont.mono(13)).foregroundStyle(theme.softInk)
                        .frame(maxWidth: .infinity, alignment: .leading)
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
        .confirmationDialog("delete #\(deleting?.name ?? "")?",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("delete scrapbook", role: .destructive) {
                if let b = deleting { Task { await store.deleteBoard(b.id) } }
            }
        } message: { Text("the posts stay. only the scrapbook goes.") }
    }
}
