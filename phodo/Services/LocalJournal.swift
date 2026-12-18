import SwiftUI

/// "Just me" posts never leave the phone. They're saved here (Application Support,
/// one folder per account) instead of Supabase, and only uploaded if you later
/// share them with friends or everyone.
///
/// Application Support is included in the phone's iCloud / computer backups, but
/// deleting the app deletes these.
@MainActor
final class LocalJournal {
    private struct Entry: Codable {
        let id: UUID
        let day: String
        var caption: String
        var tags: [String]
        let width: Int?
        let height: Int?
        let tint: String?
        let createdAt: Date
        let hasPhoto: Bool
    }

    private let root: URL

    init(root: URL? = nil) {
        self.root = root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("phodo-journal", isDirectory: true)
    }

    // MARK: reads

    func posts(for me: Person) -> [Post] {
        entries(me.id).compactMap { post(from: $0, me: me) }
    }

    /// The draft to upload a journal post as it was saved (same id, so links to it stay right).
    func draft(for post: Post, visibility: PostVisibility, me: Person) -> PostDraft? {
        guard let e = entries(me.id).first(where: { $0.id == post.id }), let day = LocalDay(key: e.day) else { return nil }
        var draft = PostDraft(day: day, caption: e.caption, tags: e.tags, visibility: visibility)
        draft.id = e.id
        if e.hasPhoto {
            let folder = self.folder(me.id)
            guard let full = try? Data(contentsOf: folder.appendingPathComponent("\(e.id.uuidString)-full.jpg")),
                  let thumb = try? Data(contentsOf: folder.appendingPathComponent("\(e.id.uuidString)-thumb.jpg")),
                  let preview = UIImage(data: full) else { return nil }
            draft.photo = ProcessedPhoto(fullJPEG: full, thumbJPEG: thumb,
                                         width: e.width ?? Int(preview.size.width), height: e.height ?? Int(preview.size.height),
                                         tint: UIColor(Color(hex: e.tint) ?? .gray), preview: preview)
        }
        return draft
    }

    // MARK: writes

    func save(_ draft: PostDraft, by me: Person, createdAt: Date = Date()) throws -> Post {
        try draft.validate()
        let id = draft.id ?? UUID()
        let folder = self.folder(me.id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let photo = draft.photo {
            try photo.fullJPEG.write(to: folder.appendingPathComponent("\(id.uuidString)-full.jpg"), options: .atomic)
            try photo.thumbJPEG.write(to: folder.appendingPathComponent("\(id.uuidString)-thumb.jpg"), options: .atomic)
        }
        let entry = Entry(id: id, day: draft.day.key, caption: draft.caption, tags: draft.tags,
                          width: draft.photo?.width, height: draft.photo?.height, tint: draft.photo?.tint.hex,
                          createdAt: createdAt, hasPhoto: draft.photo != nil)
        try write(entries(me.id) + [entry], for: me.id)
        var post = post(from: entry, me: me)!
        post.image = draft.photo?.preview      // shows right away without reading the file back
        return post
    }

    func delete(_ id: UUID, for userID: UUID) {
        let folder = self.folder(userID)
        try? write(entries(userID).filter { $0.id != id }, for: userID)
        for kind in ["full", "thumb"] {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent("\(id.uuidString)-\(kind).jpg"))
        }
    }

    /// Deleting the account deletes the journal too.
    func wipe(_ userID: UUID) {
        try? FileManager.default.removeItem(at: folder(userID))
    }

    // MARK: files

    private func folder(_ userID: UUID) -> URL { root.appendingPathComponent(userID.lower, isDirectory: true) }
    private func index(_ userID: UUID) -> URL { folder(userID).appendingPathComponent("journal.json") }

    private func entries(_ userID: UUID) -> [Entry] {
        guard let data = try? Data(contentsOf: index(userID)) else { return [] }
        return (try? JSONDecoder().decode([Entry].self, from: data)) ?? []
    }

    private func write(_ entries: [Entry], for userID: UUID) throws {
        try FileManager.default.createDirectory(at: folder(userID), withIntermediateDirectories: true)
        try JSONEncoder().encode(entries).write(to: index(userID), options: .atomic)
    }

    private func post(from e: Entry, me: Person) -> Post? {
        guard let day = LocalDay(key: e.day) else { return nil }
        let folder = self.folder(me.id)
        var post = Post(id: e.id, author: me, day: day, caption: e.caption, tags: e.tags,
                        visibility: .justMe, image: nil,
                        aspect: CGFloat(e.height ?? 3) / CGFloat(max(e.width ?? 5, 1)),
                        tint: Color(hex: e.tint))
        if e.hasPhoto {
            // file links: the image cache and the recap read these like any other photo
            post.thumbURL = folder.appendingPathComponent("\(e.id.uuidString)-thumb.jpg")
            post.fullURL = folder.appendingPathComponent("\(e.id.uuidString)-full.jpg")
        }
        post.createdAt = e.createdAt
        post.hasPhoto = e.hasPhoto
        post.isLocal = true
        return post
    }
}
