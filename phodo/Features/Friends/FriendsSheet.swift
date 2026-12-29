import SwiftUI

/// Your friends as a wall of faces. Opens from "N friends" on your profile.
/// Tap someone for their profile (that's also where you mute or remove them).
/// Finding new people is its own screen: `FriendFinder`, behind the + here.
struct FriendsSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var filter = ""
    @State private var viewing: Person?
    @State private var adding = false

    /// Typing to find someone only helps once there's more than a screenful.
    private var showsFilter: Bool { store.friends.count > 12 }

    private var people: [Person] {
        Self.matching(filter, in: store.friends.map(\.person))
    }

    /// A to Z by the name shown, narrowed to names or usernames containing what you typed.
    nonisolated static func matching(_ text: String, in people: [Person]) -> [Person] {
        let q = text.trimmingCharacters(in: CharacterSet(charactersIn: " @"))
        return people
            .filter { q.isEmpty || $0.username.localizedCaseInsensitiveContains(q) || $0.displayName.localizedCaseInsensitiveContains(q) }
            .sorted { name($0).localizedCaseInsensitiveCompare(name($1)) == .orderedAscending }
    }

    nonisolated private static func name(_ p: Person) -> String { p.displayName.isEmpty ? p.username : p.displayName }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(spacing: 14) {
                    Text("friends").font(PhFont.title(34))
                    Text("\(store.friends.count)").font(PhFont.mono(15)).foregroundStyle(theme.softInk)
                    Spacer()
                    IconButton(symbol: "person.badge.plus", badge: store.incoming.count) { adding = true }
                        .accessibilityLabel(store.incoming.isEmpty ? "add friends" : "add friends, \(store.incoming.count) requests")
                    Button("done") { dismiss() }.font(PhFont.bold(17))
                }

                if store.friends.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("no friends yet").font(PhFont.bold(22))
                        Button("add friends") { adding = true }.buttonStyle(PrimaryButtonStyle()).padding(.top, 10)
                    }
                } else {
                    if showsFilter {
                        VStack(spacing: 8) {
                            TextField("", text: $filter, prompt: Text("find a friend").foregroundStyle(theme.softInk.opacity(0.7)))
                                .font(PhFont.body(18)).textInputAutocapitalization(.never).autocorrectionDisabled()
                            InkLine()
                        }
                    }
                    if people.isEmpty {
                        Text("none of your friends match that").font(PhFont.mono(13)).foregroundStyle(theme.softInk)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 12, alignment: .top)], spacing: 22) {
                        ForEach(people) { face($0) }
                    }
                }
            }
            .foregroundStyle(theme.ink)
            .padding(.top, 24).padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .inkScrollBar()
        .phodoPage()
        .task { await store.refreshConnections() }
        .sheet(item: $viewing) { PersonProfileView(person: $0).environment(\.theme, theme) }
        .sheet(isPresented: $adding) { FriendFinder().environment(\.theme, theme) }
    }

    private func face(_ p: Person) -> some View {
        Button { viewing = p } label: {
            VStack(spacing: 7) {
                ProfileSquare(person: p, kaomoji: p.face, size: 80)
                Text(Self.name(p)).font(PhFont.bold(14)).lineLimit(1)
                Text("@\(p.username)").font(PhFont.mono(11)).foregroundStyle(theme.softInk).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(SquishStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("\(Self.name(p)), @\(p.username)")
        .accessibilityHint("opens their profile")
    }
}
