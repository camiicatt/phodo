import SwiftUI

/// Keeps your own last 7 days of photos on the phone for good (one per day), so the
/// weekly recap opens instantly and works offline.
///
/// Unlike `ImageCache` (in Caches, which iOS may clear), these live in
/// Application Support. Only 7 files, roughly 2–4 MB in all. Older ones are deleted
/// every time it syncs.
actor RecentPhotos {
    static let shared = RecentPhotos()
    static let keep = 7

    private let folder: URL

    nonisolated private static var home: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("phodo-recent", isDirectory: true)
    }

    init() {
        folder = Self.home
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    /// What's needed to show a saved photo as a post before anything has loaded.
    private struct Entry: Codable {
        let id: UUID
        let author: UUID
        let day: String
        let caption: String
        let aspect: Double
        let tint: String?
        let createdAt: Date
    }

    /// The saved posts, read straight from the phone (no network), so the app can open
    /// right into the weekly recap. Only ones whose photo file is actually there.
    nonisolated static func saved(for me: Person) -> [Post] {
        guard let data = try? Data(contentsOf: home.appendingPathComponent("index.json")),
              let entries = try? JSONDecoder().decode([Entry].self, from: data) else { return [] }
        return entries.compactMap { e in
            let file = home.appendingPathComponent(e.id.uuidString + ".jpg")
            guard e.author == me.id, let day = LocalDay(key: e.day),
                  FileManager.default.fileExists(atPath: file.path) else { return nil }
            var p = Post(id: e.id, author: me, day: day, caption: e.caption, tags: [], visibility: .justMe,
                         image: nil, aspect: e.aspect, tint: Color(hex: e.tint))
            p.fullURL = file
            p.thumbURL = file
            p.createdAt = e.createdAt
            return p
        }
    }

    /// The posts worth keeping: the first photo of each of your 7 most recent posting days.
    nonisolated static func pick(_ posts: [Post]) -> [Post] {
        var seen = Set<LocalDay>()
        return posts.filter(\.hasPhoto)
            .sorted { ($0.day, $0.createdAt) > ($1.day, $1.createdAt) }
            .filter { seen.insert($0.day).inserted }
            .prefix(keep)
            .map { $0 }
    }

    /// Save any of the picked photos that aren't here yet, and delete the rest.
    func sync(_ posts: [Post]) async {
        let wanted = Self.pick(posts)
        let names = Set(wanted.map { file($0.id).lastPathComponent } + ["index.json"])
        let fm = FileManager.default
        for f in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        where !names.contains(f.lastPathComponent) {
            try? fm.removeItem(at: f)
        }
        for post in wanted where !fm.fileExists(atPath: file(post.id).path) {
            guard let data = await Self.jpeg(for: post) else { continue }
            try? data.write(to: file(post.id), options: .atomic)
        }
        let entries = wanted.map { p in
            Entry(id: p.id, author: p.author.id, day: p.day.key, caption: p.caption, aspect: Double(p.aspect),
                  tint: p.tint.map { UIColor($0).hex }, createdAt: p.createdAt)
        }
        if let data = try? JSONEncoder().encode(entries) {
            try? data.write(to: folder.appendingPathComponent("index.json"), options: .atomic)
        }
    }

    /// The saved photo for a post, if it's one of the 7.
    func image(for id: UUID) -> UIImage? {
        guard let data = try? Data(contentsOf: file(id)) else { return nil }
        return UIImage(data: data)?.preparingForDisplay()
    }

    func clear() {
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func file(_ id: UUID) -> URL { folder.appendingPathComponent(id.uuidString + ".jpg") }

    /// Local photo (demo mode / just posted) or the full size from storage, thumb as a fallback.
    private static func jpeg(for post: Post) async -> Data? {
        if let image = post.image { return image.jpegData(compressionQuality: 0.85) }
        for url in [post.fullURL, post.thumbURL].compactMap({ $0 }) {
            if let (data, response) = try? await URLSession.shared.data(from: url),
               (response as? HTTPURLResponse)?.statusCode ?? 200 < 400,
               UIImage(data: data) != nil {
                return data
            }
        }
        return nil
    }
}
