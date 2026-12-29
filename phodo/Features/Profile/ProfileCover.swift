import SwiftUI

/// Little text faces people can put next to their name (and in their profile square
/// when they don't have a photo). Mockup: yours is saved on this phone for now.
enum Kaomoji {
    static let all = [
        "(•ω•)", "(=•ω•=)", "(˘ω˘)", "(◕‿◕)", "(ᵔᴥᵔ)", "ʕ•ᴥ•ʔ",
        "(≧▽≦)", "(¬‿¬)", "(•̀ᴗ•́)و", "(✿◠‿◠)", "(；ω；)", "(⌐■_■)",
        "(=^･ω･^=)", "(っ˘ω˘ς)", "(°ロ°)", "(´-ω-`)",
    ]
}

/// The profile header, kept simple: square photo, name (+ their face), @username,
/// the numbers as plain text, bio, and an action on the right.
struct ProfileCover<Action: View>: View {
    @Environment(\.theme) private var theme
    let person: Person
    let stats: ProfileStats
    var kaomoji: String = ""
    /// Optional pixel trim under the name.
    var trim: PixelTrim? = nil
    var note: String = ""
    var bio: String = ""
    /// Tapping "N friends" (your own profile). nil = just a number.
    var onFriends: (() -> Void)? = nil
    @ViewBuilder var action: Action

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 14) {
                ProfileSquare(person: person, kaomoji: kaomoji, size: 76)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(person.displayName.isEmpty ? person.username : person.displayName)
                            .font(PhFont.title(20)).lineLimit(1).minimumScaleFactor(0.6)
                        if !kaomoji.isEmpty {
                            Text(kaomoji).font(PhFont.mono(13)).foregroundStyle(theme.softInk)
                                .lineLimit(1).fixedSize()
                        }
                    }
                    Text("@\(person.username)" + (note.isEmpty ? "" : " · \(note)"))
                        .font(PhFont.mono(12)).foregroundStyle(theme.softInk).lineLimit(1)
                    if let trim {
                        PixelTrimView(trim: trim, pixel: 2).padding(.vertical, 3)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        stat(stats.likes, "♥")
                        stat(stats.saves, "saved")
                        if let onFriends {
                            Button(action: onFriends) {
                                HStack(alignment: .firstTextBaseline, spacing: 4) {
                                    friendsStat
                                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .medium))
                                        .foregroundStyle(theme.softInk)
                                }
                                // small text, comfortable tap: the extra room doesn't move the layout
                                .padding(12).contentShape(Rectangle()).padding(-12)
                            }
                            .buttonStyle(SquishStyle())
                            .accessibilityHint("shows your friends")
                        } else {
                            friendsStat
                        }
                    }
                    .padding(.top, 4)
                    .accessibilityElement(children: onFriends == nil ? .combine : .contain)
                }
                .layoutPriority(1)
                Spacer(minLength: 0)
                action
            }
            if !bio.isEmpty {
                Text(bio).font(PhFont.body(15)).fixedSize(horizontal: false, vertical: true)
            }
        }
        .foregroundStyle(theme.ink)
    }

    private var friendsStat: some View { stat(stats.friends, stats.friends == 1 ? "friend" : "friends") }

    private func stat(_ n: Int, _ label: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text("\(n)").font(PhFont.bold(14))
            Text(label).font(PhFont.mono(11)).foregroundStyle(theme.softInk)
        }
        .lineLimit(1).fixedSize()   // never wrap mid-word ("frien / ds")
    }
}

/// The round profile picture. No photo → their kaomoji, or their first letter.
struct ProfileSquare: View {
    @Environment(\.theme) private var theme
    let person: Person
    var kaomoji: String = ""
    var size: CGFloat = 72

    var body: some View {
        ZStack {
            theme.photoTint
            if let url = person.avatarURL {
                CachedImage(url: url) { fallback }
            } else {
                fallback
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(theme.ink, lineWidth: Metrics.line))
        .accessibilityHidden(true)
    }

    @ViewBuilder private var fallback: some View {
        if kaomoji.isEmpty {
            Text(String(person.username.prefix(1))).font(PhFont.title(size * 0.45)).foregroundStyle(theme.ink)
        } else {
            Text(kaomoji).font(PhFont.mono(size * 0.2)).foregroundStyle(theme.ink)
                .lineLimit(1).minimumScaleFactor(0.5).padding(4)
        }
    }
}

/// Small icon tabs that stick up like notebook dividers. The picked one sits forward
/// and joins the line underneath.
struct NotebookTabs: View {
    @Environment(\.theme) private var theme
    let tabs: [(icon: String, label: String)]
    @Binding var selection: Int
    @State private var taps = 0

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(tabs.indices, id: \.self) { i in
                    let on = selection == i
                    Button {
                        taps += 1
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) { selection = i }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: tabs[i].icon).font(.system(size: 16, weight: on ? .medium : .light))
                            if on { Text(tabs[i].label).font(PhFont.mono(13)).fixedSize() }
                        }
                        .foregroundStyle(theme.ink)
                        .padding(.horizontal, 16).frame(height: on ? 42 : 36)
                        .background(UnevenRoundedRectangle(topLeadingRadius: 5, topTrailingRadius: 5)
                            .fill(on ? theme.card : theme.chip))
                        .overlay(UnevenRoundedRectangle(topLeadingRadius: 5, topTrailingRadius: 5).strokeBorder(theme.ink, lineWidth: Metrics.line)
                            .padding(.bottom, -Metrics.line))   // its bottom edge is the line underneath, not a second one
                        // the picked tab covers the line under it, so it looks attached
                        .overlay(alignment: .bottom) {
                            if on { Rectangle().fill(theme.card).frame(height: 3).padding(.horizontal, Metrics.line).offset(y: 2) }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tabs[i].label)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, 10)
            Rectangle().fill(theme.ink).frame(height: Metrics.line)
        }
        .sensoryFeedback(.selection, trigger: taps)
    }
}
