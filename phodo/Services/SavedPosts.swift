import SwiftUI

/// Remembers your own list of posts between launches, so today and your profile show your
/// pics the moment phodo opens instead of waiting to hear from the server. The photos
/// themselves are already on the phone (`ImageCache`); this is just which ones, and when.
/// Every refresh replaces it. "Just me" posts aren't in here, they have `LocalJournal`.
enum SavedPosts {
    private struct Entry: Codable {
        let id: UUID
        let day: String, caption: String, tags: [String], visibility: String
        let aspect: Double, tint: String?, thumb: URL?
        let createdAt: Date, paths: [String], hasPhoto: Bool
    }
    private struct File: Codable { let owner: UUID; let posts: [Entry] }

    static let file = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("phodo-my-posts.json")
    /// One at a time and in order, so an older list can never land on top of a newer one.
    private static let queue = DispatchQueue(label: "app.phodo.saved-posts", qos: .utility)

    static func save(_ posts: [Post], for owner: UUID, to file: URL = file) {
        let entries = posts.filter { !$0.isLocal }.map { p in
            Entry(id: p.id, day: p.day.key, caption: p.caption, tags: p.tags, visibility: p.visibility.rawValue,
                  aspect: Double(p.aspect), tint: p.tint.map { UIColor($0).hex }, thumb: p.thumbURL,
                  createdAt: p.createdAt, paths: p.paths, hasPhoto: p.hasPhoto)
        }
        queue.async {
            guard let data = try? JSONEncoder().encode(File(owner: owner, posts: entries)) else { return }
            try? data.write(to: file, options: .atomic)
        }
    }

    /// `me`'s posts from last time. Photo links have likely expired by now, so a link is only
    /// kept when that photo is already on the phone; the refresh brings links for the rest.
    static func load(for me: Person, from file: URL = file,
                     onPhone: (URL) -> Bool = ImageCache.isOnPhone) -> [Post] {
        queue.sync {
            guard let data = try? Data(contentsOf: file),
                  let saved = try? JSONDecoder().decode(File.self, from: data), saved.owner == me.id else { return [] }
            return saved.posts.compactMap { e in
                guard let day = LocalDay(key: e.day), let visibility = PostVisibility(rawValue: e.visibility) else { return nil }
                var p = Post(id: e.id, author: me, day: day, caption: e.caption, tags: e.tags, visibility: visibility,
                             image: nil, aspect: e.aspect, tint: Color(hex: e.tint))
                p.thumbURL = e.thumb.flatMap { onPhone($0) ? $0 : nil }
                p.createdAt = e.createdAt
                p.paths = e.paths
                p.hasPhoto = e.hasPhoto
                return p
            }
        }
    }

    static func clear() { queue.async { try? FileManager.default.removeItem(at: file) } }
}
