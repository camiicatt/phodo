import SwiftUI

/// A calendar day in the poster's own time zone. "One post per day" is keyed on
/// this, never on a UTC timestamp, so 11pm in Texas is still today.
struct LocalDay: Hashable, Comparable, Codable {
    let year: Int, month: Int, day: Int

    init(year: Int, month: Int, day: Int) {
        self.year = year; self.month = month; self.day = day
    }

    init(_ date: Date, calendar: Calendar = .current) {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        self.init(year: c.year!, month: c.month!, day: c.day!)
    }

    /// From a stored "2026-11-16".
    init?(key: String) {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        self.init(year: parts[0], month: parts[1], day: parts[2])
    }

    static var today: LocalDay { LocalDay(Date()) }

    var date: Date {
        Calendar.current.date(from: DateComponents(year: year, month: month, day: day))!
    }

    func adding(days: Int) -> LocalDay {
        LocalDay(Calendar.current.date(byAdding: .day, value: days, to: date)!)
    }

    /// "2026-11-16" — the value stored in posts.local_date.
    var key: String { String(format: "%04d-%02d-%02d", year, month, day) }

    /// "nov 16"
    var short: String { date.formatted(.dateTime.month(.abbreviated).day()).lowercased() }

    /// "mon · 11.16"
    var header: String {
        let weekday = date.formatted(.dateTime.weekday(.abbreviated)).lowercased()
        return "\(weekday) · \(String(format: "%02d.%02d", month, day))"
    }

    static func < (a: LocalDay, b: LocalDay) -> Bool {
        (a.year, a.month, a.day) < (b.year, b.month, b.day)
    }
}

struct Person: Identifiable, Hashable {
    let id: UUID
    var username: String
    var displayName: String
    var bio: String = ""
    var location: String = ""
    var theme: String = ThemePreset.lavender.id
    /// Storage path in the "avatars" bucket, and a temporary link to it.
    var avatarPath: String? = nil
    var avatarURL: URL? = nil
    /// push when someone adds me / accepts (my own profile only)
    var notifyRequests: Bool = true
    /// Pixel trim under their name (also frames their pics); "" = none. See `PixelTrim`.
    var nameTrim: String = ""
    /// Kaomoji next to their name; "" = none.
    var face: String = ""
}

enum PostVisibility: String, CaseIterable {
    case friends
    case everyone = "public"
    case justMe = "private"

    var label: String {
        switch self {
        case .friends: "friends"
        case .everyone: "everyone"
        case .justMe: "just me"
        }
    }
}

/// How I'm connected to someone.
enum FriendStatus: Equatable {
    case friends
    case incoming   // they asked me
    case outgoing   // I asked them
}

struct Connection: Identifiable {
    var person: Person
    var status: FriendStatus
    var id: UUID { person.id }

    /// One entry per person. If two requests exist between the same people
    /// (both tapped "add" at once), the strongest wins: friends > they asked > I asked.
    static func merged(_ list: [Connection]) -> [Connection] {
        func rank(_ s: FriendStatus) -> Int { s == .friends ? 2 : (s == .incoming ? 1 : 0) }
        var best: [UUID: Connection] = [:]
        var order: [UUID] = []
        for c in list {
            if let current = best[c.id] {
                if rank(c.status) > rank(current.status) { best[c.id] = c }
            } else {
                best[c.id] = c; order.append(c.id)
            }
        }
        return order.compactMap { best[$0] }
    }
}

struct Post: Identifiable {
    let id: UUID
    let author: Person
    let day: LocalDay
    var caption: String
    var tags: [String]
    var visibility: PostVisibility
    /// Local preview of the photo (real app: loaded from a signed URL).
    var image: UIImage?
    /// height / width, saved at upload so masonry can lay out before images load.
    var aspect: CGFloat
    /// Average color of the photo — used as the placeholder while it loads.
    var tint: Color?
    /// Temporary signed links (real backend only).
    var thumbURL: URL? = nil
    var fullURL: URL? = nil
    /// When it was posted (a missed day can be posted later).
    var createdAt: Date = Date()
    /// Storage paths, so deleting the post can delete the files.
    var paths: [String] = []
    /// false for words-only posts.
    var hasPhoto: Bool = true
    /// A "just me" post that lives only on this phone (see `LocalJournal`).
    var isLocal: Bool = false
}

struct Board: Identifiable {
    let id: UUID
    var name: String
    var postIDs: [UUID]
    /// Public boards show on your profile for anyone to see.
    var isPublic: Bool = false
}

/// Totals shown on a profile. Counts only, never who.
struct ProfileStats: Equatable {
    var likes = 0     // ♥ on your posts from other people
    var saves = 0     // times other people saved your posts to their boards
    var friends = 0
}

/// What the "today" screen hands to the backend.
struct PostDraft {
    /// Set when uploading a journal post, so it keeps the id it had on the phone.
    var id: UUID? = nil
    /// Which day it's for: today, or a day you missed.
    var day: LocalDay = .today
    var caption: String
    var tags: [String]
    var visibility: PostVisibility
    var photo: ProcessedPhoto?

    var isEmpty: Bool { photo == nil && caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

/// A tiny comment ("so cute"). 30 characters max — see `CommentRules`.
struct Comment: Identifiable, Hashable {
    let id: UUID
    let postID: UUID
    let author: Person
    var text: String
    var createdAt: Date = Date()
    /// The comment this answers (always a top-level one), or nil for a comment on the post.
    var replyTo: UUID? = nil
}

/// Someone you might know: a friend of your friends.
struct Suggestion: Identifiable {
    var person: Person
    var mutual: Int
    var id: UUID { person.id }
}
