import CoreLocation
import ImageIO
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import phodo

final class PhotoProcessorTests: XCTestCase {
    /// A 4000x3000 JPEG with GPS metadata baked in — like a real iPhone photo.
    private func photoWithGPS() -> Data {
        let size = CGSize(width: 4000, height: 3000)
        let image = UIGraphicsImageRenderer(size: size, format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }())
            .image { ctx in UIColor.systemPurple.setFill(); ctx.fill(CGRect(origin: .zero, size: size)) }
        let out = NSMutableData()
        let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil)!
        let gps: [CFString: Any] = [kCGImagePropertyGPSLatitude: 29.42, kCGImagePropertyGPSLatitudeRef: "N",
                                    kCGImagePropertyGPSLongitude: 98.49, kCGImagePropertyGPSLongitudeRef: "W"]
        CGImageDestinationAddImage(dest, image.cgImage!, [kCGImagePropertyGPSDictionary: gps] as CFDictionary)
        CGImageDestinationFinalize(dest)
        return out as Data
    }

    private func properties(_ data: Data) -> [CFString: Any] {
        let src = CGImageSourceCreateWithData(data as CFData, nil)!
        return CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] ?? [:]
    }

    func testFixtureReallyHasGPS() {
        XCTAssertNotNil(properties(photoWithGPS())[kCGImagePropertyGPSDictionary])
    }

    func testProcessShrinksAndStripsGPS() throws {
        let base = try XCTUnwrap(PhotoProcessor.downsample(photoWithGPS()))
        let photo = try XCTUnwrap(PhotoProcessor.process(base))

        XCTAssertEqual(max(photo.width, photo.height), 2048)
        XCTAssertEqual(photo.aspect, 0.75, accuracy: 0.01)
        XCTAssertNil(properties(photo.fullJPEG)[kCGImagePropertyGPSDictionary])
        XCTAssertNil(properties(photo.thumbJPEG)[kCGImagePropertyGPSDictionary])

        let thumb = try XCTUnwrap(UIImage(data: photo.thumbJPEG))
        XCTAssertLessThanOrEqual(max(thumb.size.width, thumb.size.height), 600)
        XCTAssertLessThan(photo.fullJPEG.count, 1_500_000)
    }

    func testEditorCropsAndRotates() throws {
        let base = try XCTUnwrap(PhotoProcessor.downsample(photoWithGPS()))   // 2048 x 1536
        var s = EditSettings()
        s.aspect = .square
        let square = PhotoEditor.render(base, s)
        XCTAssertEqual(square.width, square.height)

        s = EditSettings(); s.quarterTurns = 1
        let turned = PhotoEditor.render(base, s)
        XCTAssertEqual(turned.width, base.height)
        XCTAssertEqual(turned.height, base.width)
    }

    /// Left half black, right half white, 400 x 200.
    private func halves() -> CGImage {
        let img = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 200), format: {
            let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }()).image { ctx in
            UIColor.black.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 200, height: 200))
            UIColor.white.setFill(); ctx.fill(CGRect(x: 200, y: 0, width: 200, height: 200))
        }
        return img.cgImage!
    }

    /// Average brightness (0 black … 1 white), measured by drawing into a small known RGBA bitmap.
    private func brightness(_ image: CGImage) -> Double {
        let n = 8
        var px = [UInt8](repeating: 0, count: n * n * 4)
        let ctx = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
        var sum = 0
        for i in 0..<(n * n) { sum += Int(px[i * 4]) + Int(px[i * 4 + 1]) + Int(px[i * 4 + 2]) }
        return Double(sum) / Double(n * n * 3 * 255)
    }

    func testZoomCropsSmallerAndPanPicksTheSide() {
        let base = halves()
        var s = EditSettings()
        s.aspect = .square
        XCTAssertEqual(PhotoEditor.render(base, s).width, 200, "square fits the 200px height")
        s.zoom = 2
        let zoomed = PhotoEditor.render(base, s)
        XCTAssertEqual(zoomed.width, 100, "2x zoom → half the crop")
        s.pan = CGPoint(x: 1, y: 0)                  // look all the way right
        XCTAssertGreaterThan(brightness(PhotoEditor.render(base, s)), 0.9, "right side is white")
        s.pan = CGPoint(x: -1, y: 0)                 // all the way left
        XCTAssertLessThan(brightness(PhotoEditor.render(base, s)), 0.2, "left side is black")
    }

    func testEveryFilterKeepsTheSize() throws {
        let base = try XCTUnwrap(PhotoProcessor.downsample(photoWithGPS()))
        for mood in EditSettings.Mood.allCases {
            var s = EditSettings(); s.mood = mood
            let out = PhotoEditor.render(base, s)
            XCTAssertEqual(out.width, base.width, "\(mood)")
            XCTAssertEqual(out.height, base.height, "\(mood)")
        }
    }
}

final class ThemeTests: XCTestCase {
    func testLavenderMatchesMockup() {
        let bg = UIColor(Theme(preset: .lavender).bg)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        bg.getRed(&r, green: &g, blue: &b, alpha: &a)
        // #DCD5F5 = 220, 213, 245
        XCTAssertEqual(r * 255, 220, accuracy: 3)
        XCTAssertEqual(g * 255, 213, accuracy: 3)
        XCTAssertEqual(b * 255, 245, accuracy: 3)
    }

    private func luminance(_ color: Color) -> Double {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        func lin(_ c: CGFloat) -> Double { let c = Double(c); return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
    }

    private func contrast(_ a: Color, _ b: Color) -> Double {
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    /// WCAG: body text needs 4.5:1. Every preset, light and dark, must pass.
    func testEveryThemeIsReadable() {
        for preset in ThemePreset.all {
            let t = Theme(preset: preset)
            XCTAssertGreaterThanOrEqual(contrast(t.ink, t.bg), 7, "\(preset.id): ink on bg")
            XCTAssertGreaterThanOrEqual(contrast(t.softInk, t.bg), 4.5, "\(preset.id): softInk on bg")
            XCTAssertGreaterThanOrEqual(contrast(t.softInk, t.card), 4.5, "\(preset.id): softInk on card")
            XCTAssertGreaterThanOrEqual(contrast(t.bg, t.ink), 7, "\(preset.id): button text")
            XCTAssertGreaterThanOrEqual(contrast(t.frame, t.bg), 1.4, "\(preset.id): photo frame stands out from the page")
            // the shaded sheets (your people, search)
            XCTAssertGreaterThanOrEqual(contrast(t.ink, t.shade), 7, "\(preset.id): ink on shade")
            XCTAssertGreaterThanOrEqual(contrast(t.softInk, t.shade), 4.5, "\(preset.id): softInk on shade")
            XCTAssertGreaterThanOrEqual(contrast(t.card, t.shade), 1.1, "\(preset.id): cards show on shade")
        }
    }

    func testDarkThemesAreSoftNotBlack() {
        for preset in ThemePreset.darks {
            let bg = luminance(Theme(preset: preset).bg)
            XCTAssertGreaterThan(bg, 0.02, "\(preset.id) background is too close to black")
        }
    }

    /// Renders the full-screen photo viewer in a light and a dark theme (tmp/phodo-viewer.png).
    @MainActor
    func testRenderPhotoViewer() throws {
        // a stand-in "photo": warm sunset gradient
        let size = CGSize(width: 900, height: 1200)
        let photo = UIGraphicsImageRenderer(size: size).image { ctx in
            let colors = [UIColor(red: 0.98, green: 0.72, blue: 0.45, alpha: 1).cgColor,
                          UIColor(red: 0.55, green: 0.35, blue: 0.62, alpha: 1).cgColor]
            let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: [0, 1])!
            ctx.cgContext.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
        }
        let author = Person(id: UUID(), username: "brucious", displayName: "bruce")
        let post = Post(id: UUID(), author: author, day: .today, caption: "golden hour on the walk home",
                        tags: ["sunset"], visibility: .friends, image: photo, aspect: 4.0 / 3.0, tint: nil)
        let store = AppStore(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        let pair = HStack(spacing: 0) {
            ForEach([ThemePreset.lavender, ThemePreset.darks[0]]) { preset in
                PhotoViewer(post: post).environment(\.theme, Theme(preset: preset)).environment(store)
                    .frame(width: 393, height: 852)
            }
        }
        let renderer = ImageRenderer(content: pair)
        renderer.scale = 1
        let rendered = renderer.uiImage
        let data = try XCTUnwrap(rendered?.pngData())
        try data.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("phodo-viewer.png"))
    }

    /// Renders real components in every theme into one image (for eyeballing).
    /// Path is printed in the test log: "theme gallery: …".
    @MainActor
    func testRenderThemeGallery() throws {
        struct Swatch: View {
            let preset: ThemePreset
            var body: some View {
                let t = Theme(preset: preset)
                VStack(alignment: .leading, spacing: 10) {
                    ScreenHeader(title: "today", trailing: preset.id)
                    PhotoTile(image: nil, aspect: 0.7)
                    Text("iced latte walk").font(PhFont.body(15)).foregroundStyle(t.ink)
                    Text("nov 16 · #coffee").font(PhFont.mono(11)).foregroundStyle(t.softInk)
                    HStack { TagChip(text: "#coffee", selected: true); TagChip(text: "#nap") }
                    Button("post it") {}.buttonStyle(PrimaryButtonStyle())
                }
                .padding(14).frame(width: 230)
                .background(t.bg)
                .environment(\.theme, t)
            }
        }
        let gallery = VStack(spacing: 0) {
            HStack(spacing: 0) { ForEach(ThemePreset.light) { Swatch(preset: $0) } }
            HStack(spacing: 0) { ForEach(ThemePreset.darks) { Swatch(preset: $0) } }
        }
        let renderer = ImageRenderer(content: gallery)
        renderer.scale = 2
        let rendered = renderer.uiImage
        let data = try XCTUnwrap(rendered?.pngData())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("phodo-theme-gallery.png")
        try data.write(to: url)
        print("theme gallery: \(url.path)")
    }

    func testPresetIDsAreUnique() {
        XCTAssertEqual(Set(ThemePreset.all.map(\.id)).count, ThemePreset.all.count)
    }
}

final class AccountRulesTests: XCTestCase {
    func testUsernameCleaning() {
        XCTAssertEqual(Username.clean("Cami Hart!"), "camihart")
        XCTAssertEqual(Username.clean("café_2.0"), "caf_2.0")      // non-ASCII dropped
        XCTAssertTrue(Username.isValid("cami_h"))
        XCTAssertFalse(Username.isValid("c"))                       // too short
        XCTAssertFalse(Username.isValid(String(repeating: "a", count: 25)))
        XCTAssertFalse(Username.isValid("Cami"))                     // must already be clean
    }

    func testAgeGate() {
        let now = Date()
        let cal = Calendar.current
        XCTAssertTrue(Age.isAtLeast13(birthday: cal.date(byAdding: .year, value: -13, to: now)!, now: now))
        XCTAssertFalse(Age.isAtLeast13(birthday: cal.date(byAdding: .day, value: 1,
                                                       to: cal.date(byAdding: .year, value: -13, to: now)!)!, now: now))
        XCTAssertFalse(Age.isAtLeast13(birthday: now, now: now))
    }

    func testLocalDayKeyRoundTrip() {
        let day = LocalDay(year: 2026, month: 3, day: 7)
        XCTAssertEqual(day.key, "2026-03-07")
        XCTAssertEqual(LocalDay(key: day.key), day)
        XCTAssertNil(LocalDay(key: "nope"))
    }

    func testStoragePathsAreLowercase() {
        let id = UUID()
        XCTAssertEqual(id.lower, id.lower.lowercased())
        XCTAssertNotEqual(id.lower, id.uuidString)    // uuidString is uppercase
    }
}

@MainActor
final class PostingTests: XCTestCase {
    private let me = SampleData.me

    private func draft(_ caption: String = "hi", day: LocalDay = .today, _ vis: PostVisibility = .friends) -> PostDraft {
        PostDraft(day: day, caption: caption, tags: [], visibility: vis, photo: nil)
    }

    func testSeveralPostsPerDayAllowed() async throws {
        let service = MockPostService(me: me, seed: false)
        _ = try await service.createPost(draft("one"), by: me)
        _ = try await service.createPost(draft("two"), by: me)
        let mine = try await service.myPosts(me)
        XCTAssertEqual(mine.filter { $0.day == .today }.count, 2)
    }

    func testCanChangeWhoSeesAPostAfterPosting() async throws {
        let service = MockPostService(me: me, seed: false)
        let post = try await service.createPost(draft("hi", .friends), by: me)
        try await service.setVisibility(post.id, to: .everyone)
        var explore = try await service.explore()
        XCTAssertTrue(explore.contains { $0.id == post.id }, "switched to everyone → shows in explore")
        try await service.setVisibility(post.id, to: .justMe)
        explore = try await service.explore()
        XCTAssertFalse(explore.contains { $0.id == post.id })
        let mine = try await service.myPosts(me)
        XCTAssertEqual(mine.first { $0.id == post.id }?.visibility, .justMe)
    }

    func testCanFillInAMissedDay() async throws {
        let service = MockPostService(me: me, seed: false)
        let lastWeek = LocalDay.today.adding(days: -7)
        let post = try await service.createPost(draft(day: lastWeek), by: me)
        XCTAssertEqual(post.day, lastWeek)
    }

    func testCannotPostForTheFuture() async {
        let service = MockPostService(me: me, seed: false)
        do {
            _ = try await service.createPost(draft(day: LocalDay.today.adding(days: 1)), by: me)
            XCTFail("future post should fail")
        } catch {
            XCTAssertEqual(error as? PostError, .futureDay)
        }
    }

    func testEmptyPostRejected() async {
        let service = MockPostService(me: me, seed: false)
        do {
            _ = try await service.createPost(draft("  "), by: me)
            XCTFail("empty post should fail")
        } catch {
            XCTAssertEqual(error as? PostError, .empty)
        }
    }

    func testFeedOnlyShowsChosenPeopleAndHidesPrivate() async throws {
        let service = MockPostService(me: me, seed: false)
        let friend = SampleData.friends[0], stranger = SampleData.strangers[0]
        _ = try await service.createPost(draft("for friends"), by: friend)
        _ = try await service.createPost(draft("secret", .justMe), by: friend)
        _ = try await service.createPost(draft("hi world", .everyone), by: stranger)

        let feed = try await service.feed(from: [friend.id], since: Date().addingTimeInterval(-3600))
        XCTAssertEqual(feed.map(\.caption), ["for friends"])

        let explore = try await service.explore()
        XCTAssertEqual(explore.map(\.caption), ["hi world"])
    }
}

@MainActor
final class TagTests: XCTestCase {
    private func post(_ tags: [String], minutesAgo: Double) -> Post {
        var p = Post(id: UUID(), author: SampleData.me, day: .today, caption: "x", tags: tags,
                     visibility: .friends, image: nil, aspect: 1, tint: nil)
        p.createdAt = Date().addingTimeInterval(-minutesAgo * 60)
        return p
    }

    func testNewUserGetsFiveStarters() {
        XCTAssertEqual(AppStore.suggestedTags(from: []), Array(SampleData.starterTags.prefix(5)))
    }

    func testMostRecentFirstAndNeverMoreThanFive() {
        let posts = [post(["old1", "old2"], minutesAgo: 300),
                     post(["beach", "tacos", "beach"], minutesAgo: 5),
                     post(["gym", "rain", "late", "ramen"], minutesAgo: 60)]
        let tags = AppStore.suggestedTags(from: posts)
        XCTAssertEqual(tags, ["beach", "tacos", "gym", "rain", "late"])   // newest post first, no dupes
        XCTAssertEqual(tags.count, 5)
    }

    func testFewTagsTopUpWithStarters() {
        let tags = AppStore.suggestedTags(from: [post(["beach"], minutesAgo: 1)])
        XCTAssertEqual(tags.first, "beach")
        XCTAssertEqual(tags.count, 5)
    }
}

@MainActor
final class FriendTests: XCTestCase {
    func testRequestAcceptRemove() async throws {
        let social = MockSocialService(seed: false)
        let june = SampleData.strangers[0]
        try await social.request(june.id)
        var conns = try await social.connections()
        XCTAssertEqual(conns.first?.status, .outgoing)
        try await social.accept(june.id)
        conns = try await social.connections()
        XCTAssertEqual(conns.first?.status, .friends)
        try await social.remove(june.id)
        conns = try await social.connections()
        XCTAssertTrue(conns.isEmpty)
    }

    func testDuplicateRequestsMergeIntoOneFriend() {
        let p = SampleData.friends[0]
        let merged = Connection.merged([
            Connection(person: p, status: .outgoing),     // I asked them
            Connection(person: p, status: .friends),      // and they asked me, which I accepted
        ])
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged.first?.status, .friends)

        let pending = Connection.merged([Connection(person: p, status: .outgoing), Connection(person: p, status: .incoming)])
        XCTAssertEqual(pending.first?.status, .incoming)  // show "accept", not "requested"
    }

    func testSearchByUsernamePrefix() async throws {
        let social = MockSocialService(seed: false)
        let found = try await social.search("Ju")
        XCTAssertEqual(found.map(\.username), ["june"])
        let none = try await social.search("")
        XCTAssertTrue(none.isEmpty)
    }

    func testLikeAndUnlike() async throws {
        let social = MockSocialService(seed: false)
        let post = UUID(), other = UUID()
        try await social.like(post)
        try await social.like(post)                          // liking twice is fine
        var info = try await social.likes(on: [post, other])
        XCTAssertEqual(info.mine, [post])
        try await social.unlike(post)
        info = try await social.likes(on: [post])
        XCTAssertTrue(info.mine.isEmpty)
    }

    func testBoardCanBeMadePublic() async throws {
        let social = MockSocialService(seed: false)
        let board = try await social.createBoard(named: "fits")
        XCTAssertFalse(board.isPublic)                       // private by default
        try await social.setBoardPublic(board.id, true)
        let boards = try await social.boards(of: UUID())
        XCTAssertEqual(boards.first?.isPublic, true)
    }

    func testBoardsSaveAndUnsave() async throws {
        let social = MockSocialService(seed: false)
        let board = try await social.createBoard(named: "cozy")
        let post = UUID()
        try await social.save(post, to: board.id)
        try await social.save(post, to: board.id)           // saving twice doesn't duplicate
        var boards = try await social.boards(of: UUID())
        XCTAssertEqual(boards.first?.postIDs, [post])
        try await social.unsave(post, from: board.id)
        boards = try await social.boards(of: UUID())
        XCTAssertEqual(boards.first?.postIDs, [])
    }

    func testPostPingsAreOnUntilMuted() async throws {
        let social = MockSocialService(seed: false)
        let friend = UUID()
        var muted = try await social.mutes()
        XCTAssertTrue(muted.isEmpty, "nobody is muted to start, so every friend pings")
        try await social.setMuted(friend, muted: true)
        muted = try await social.mutes()
        XCTAssertEqual(muted, [friend])
        try await social.setMuted(friend, muted: false)
        muted = try await social.mutes()
        XCTAssertTrue(muted.isEmpty)
    }

    @MainActor
    func testNewCountOnlyCountsUnseenPosts() throws {
        let defaults = UserDefaults(suiteName: "phodo.tests.\(UUID())")!
        let store = AppStore(defaults: defaults)
        store.feedSeenAt = .distantPast
        store.feed = SampleData.friendPosts()
        let total = store.newFeedCount
        XCTAssertGreaterThan(total, 0)
        store.markFeedSeen()
        XCTAssertEqual(store.newFeedCount, 0, "after looking at the feed nothing is new")
        UserDefaults.standard.removeObject(forKey: "feedSeenAt")
    }
}

final class ImageCacheTests: XCTestCase {
    func testSamePhotoWithNewLinkSharesTheCacheKey() {
        let a = URL(string: "https://x.supabase.co/storage/v1/object/sign/posts/u/p-thumb.jpg?token=AAA")!
        let b = URL(string: "https://x.supabase.co/storage/v1/object/sign/posts/u/p-thumb.jpg?token=BBB")!
        let other = URL(string: "https://x.supabase.co/storage/v1/object/sign/posts/u/q-thumb.jpg?token=AAA")!
        XCTAssertEqual(ImageCache.key(for: a), ImageCache.key(for: b), "expiring token doesn't matter")
        XCTAssertNotEqual(ImageCache.key(for: a), ImageCache.key(for: other))
    }

    func testLoadedPhotoIsCachedAfterwards() async throws {
        let png = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).pngData { ctx in
            UIColor.purple.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("phodo-cache-\(UUID()).png")
        try png.write(to: file)
        XCTAssertNil(ImageCache.cached(file))
        let loaded = await ImageCache.shared.image(for: file)
        XCTAssertNotNil(loaded)
        XCTAssertNotNil(ImageCache.cached(file), "second time is instant, from memory")
    }
}


final class CommentRulesTests: XCTestCase {
    func testNiceCommentsGoThrough() {
        for ok in ["so cute", "awww", "love this", "OBSESSED!!", "the vibes 🥹", "core memory",
                   "pass the class", "assessment day", "raccoon!!", "scrumptious", "cocktail hour",
                   "push it real good", "spicy ramen", "pussycat", "hell yeah", "mini giraffe"] {
            XCTAssertNil(CommentRules.problem(with: ok), ok)
        }
    }

    func testCussingAndHateAreStopped() {
        for bad in ["fuck", "so fucking cute", "sh1t", "what the fck", "@ss", "a$$hole", "b1tch",
                    "wtf", "kys", "k y s", "kill yourself", "k1ll urself", "f a g g o t", "retarded",
                    "FUUUCK", "shiiit", "n1gga", "dumbass"] {
            XCTAssertEqual(CommentRules.problem(with: bad), .notNice, bad)
        }
    }

    func testLengthRules() {
        XCTAssertEqual(CommentRules.problem(with: "   "), .empty)
        XCTAssertEqual(CommentRules.problem(with: String(repeating: "a", count: 31)), .tooLong)
        XCTAssertNil(CommentRules.problem(with: String(repeating: "a", count: 30)))
    }

    @MainActor
    func testCommentingInDemoMode() async throws {
        let store = AppStore(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        let post = SampleData.friendPosts()[0]
        let before = await store.loadComments(on: post)
        XCTAssertEqual(store.commentCount(post.id), before.count)
        let c = try await store.addComment("  so cute  ", on: post)
        XCTAssertEqual(c.text, "so cute")
        // the cache and the count update right away, no reload needed
        XCTAssertEqual(store.cachedComments(on: post).count, before.count + 1)
        XCTAssertEqual(store.commentCount(post.id), before.count + 1)
        let after = await store.loadComments(on: post)
        XCTAssertEqual(after.count, before.count + 1)
        do { _ = try await store.addComment("wtf", on: post); XCTFail("should be stopped") }
        catch { XCTAssertEqual(error as? CommentRules.Problem, .notNice) }
        XCTAssertTrue(store.canDelete(c, on: post))
        XCTAssertFalse(store.canDelete(before[0], on: post))
        await store.deleteComment(c)
        XCTAssertEqual(store.commentCount(post.id), before.count)
    }
}

final class SearchAndSuggestionTests: XCTestCase {
    @MainActor
    func testTagSearchFindsOnlyThatTag() async {
        let store = AppStore(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        await store.load()
        let food = await store.posts(tagged: "#Food")      // cleaned like the today screen
        XCTAssertFalse(food.isEmpty)
        XCTAssertTrue(food.allSatisfy { $0.tags.contains("food") })
        XCTAssertTrue(store.popularTags.contains("food"))
        XCTAssertLessThanOrEqual(store.popularTags.count, 10)
    }

    @MainActor
    func testSuggestionsSkipPeopleYouAlreadyKnow() async {
        let store = AppStore(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        await store.load()
        let first = await store.suggestions()
        XCTAssertFalse(first.isEmpty)
        XCTAssertTrue(first.allSatisfy { store.status(of: $0.id) == nil })
        await store.addFriend(first[0].person)
        let after = await store.suggestions()
        XCTAssertFalse(after.contains { $0.id == first[0].id })
    }
}

final class OwnPostsInFeedsTests: XCTestCase {
    @MainActor
    func testMyPostsShowInFriendsFeedAndExplore() async throws {
        let store = AppStore(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        try await store.publish(PostDraft(caption: "hi it's me", tags: [], visibility: .everyone, photo: nil))
        let mine = try XCTUnwrap(store.myPosts.first { $0.caption == "hi it's me" })
        XCTAssertTrue(store.feed.contains { $0.id == mine.id }, "friends feed")
        XCTAssertTrue(store.explore.contains { $0.id == mine.id }, "explore")
        XCTAssertEqual(store.newFeedCount, store.feed.filter { $0.author.id != store.me.id && $0.createdAt > store.feedSeenAt }.count,
                       "my own post never counts as new")

        await store.setVisibility(mine, to: .friends)
        XCTAssertTrue(store.feed.contains { $0.id == mine.id })
        XCTAssertFalse(store.explore.contains { $0.id == mine.id })

        await store.setVisibility(store.myPosts.first { $0.id == mine.id }!, to: .justMe)
        XCTAssertFalse(store.feed.contains { $0.id == mine.id })

        // still there after a full reload
        await store.setVisibility(store.myPosts.first { $0.id == mine.id }!, to: .everyone)
        try await store.refreshFeeds()
        XCTAssertTrue(store.feed.contains { $0.id == mine.id })
        XCTAssertTrue(store.explore.contains { $0.id == mine.id })
    }
}

/// "Real pics only": AIImageCheck reads the labels AI tools leave in their files.
final class AIImageCheckTests: XCTestCase {
    private let iptcNS = "http://iptc.org/std/Iptc4xmpExt/2008-02-29/" as CFString

    private func pixels() -> CGImage {
        let size = CGSize(width: 64, height: 48)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format)
            .image { ctx in UIColor.systemTeal.setFill(); ctx.fill(CGRect(origin: .zero, size: size)) }.cgImage!
    }

    /// An image file with these properties (EXIF/TIFF/PNG) and, optionally, an IPTC digital source type in XMP.
    private func file(_ type: UTType = .jpeg, properties: [String: Any] = [:], sourceType: String? = nil) -> Data {
        let out = NSMutableData()
        let dest = CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil)!
        if let sourceType {
            let meta = CGImageMetadataCreateMutable()
            XCTAssertTrue(CGImageMetadataRegisterNamespaceForPrefix(meta, iptcNS, "Iptc4xmpExt" as CFString, nil))
            let uri = "http://cv.iptc.org/newscodes/digitalsourcetype/\(sourceType)" as CFString
            XCTAssertTrue(CGImageMetadataSetValueWithPath(meta, nil, "Iptc4xmpExt:DigitalSourceType" as CFString, uri))
            CGImageDestinationAddImageAndMetadata(dest, pixels(), meta, properties as CFDictionary)
        } else {
            CGImageDestinationAddImage(dest, pixels(), properties as CFDictionary)
        }
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return out as Data
    }

    private func camera(software: String = "18.2") -> [String: Any] {
        [kCGImagePropertyTIFFDictionary as String: [
            kCGImagePropertyTIFFMake as String: "Apple",
            kCGImagePropertyTIFFModel as String: "iPhone 18 Pro",
            kCGImagePropertyTIFFSoftware as String: software,
        ]]
    }

    func testRealCameraPhotoPasses() {
        XCTAssertEqual(AIImageCheck.check(file(properties: camera())), .clean)
    }

    func testScreenshotWithNoMetadataPasses() {
        // no label proves nothing: left for the detector later, not blocked
        XCTAssertEqual(AIImageCheck.check(file(.png)), .clean)
    }

    func testIPTCGeneratedLabelIsBlocked() {
        let verdict = AIImageCheck.check(file(sourceType: "trainedAlgorithmicMedia"))
        XCTAssertTrue(verdict.isAIMade, "XMP DigitalSourceType = trainedAlgorithmicMedia")
    }

    func testAITouchUpOnRealPhotoPasses() {
        // Clean Up / generative fill on a real photo: still your pic
        let data = file(properties: camera(), sourceType: "compositeWithTrainedAlgorithmicMedia")
        XCTAssertFalse(AIImageCheck.check(data).isAIMade)
    }

    func testContentCredentialsLabelIsBlocked() {
        // a C2PA manifest carries the same IPTC code as text inside its JUMBF box
        var data = file(properties: camera())
        data.append(Data("jumbc2pa...c2pa.actions...\"digitalSourceType\":\"http://cv.iptc.org/newscodes/digitalsourcetype/trainedAlgorithmicMedia\"".utf8))
        XCTAssertTrue(AIImageCheck.check(data).isAIMade)
    }

    func testAIToolInSoftwareFieldIsBlocked() {
        let verdict = AIImageCheck.check(file(properties: camera(software: "Image Playground 1.0")))
        XCTAssertEqual(verdict.reason, "made with image playground")
    }

    func testAIToolInPNGSoftwareIsBlocked() {
        let props = [kCGImagePropertyPNGDictionary as String: [kCGImagePropertyPNGSoftware as String: "Midjourney"]]
        XCTAssertTrue(AIImageCheck.check(file(.png, properties: props)).isAIMade)
    }

    func testToolNameInCaptionIsNotBlocked() {
        // someone writing about an AI tool in the description isn't the same as the file being made by one
        let props = [kCGImagePropertyTIFFDictionary as String: [
            kCGImagePropertyTIFFMake as String: "Apple",
            kCGImagePropertyTIFFImageDescription as String: "outfit inspired by a midjourney pic",
        ]]
        XCTAssertEqual(AIImageCheck.check(file(properties: props)), .clean)
    }

    func testStableDiffusionPromptChunkIsBlocked() {
        var data = file(.png)
        data.append(Data("\u{0}\u{0}\u{0}\u{20}tEXtparameters\u{0}a cat in a hat, steps: 20".utf8))
        XCTAssertEqual(AIImageCheck.check(data).reason, "Stable Diffusion prompt")
    }

    func testPromptChunkTextInAJPEGIsIgnored() {
        // only PNGs carry those chunks; in other files it's just bytes
        var data = file(properties: camera())
        data.append(Data("tEXtparameters".utf8))
        XCTAssertEqual(AIImageCheck.check(data), .clean)
    }
}

/// "just me" posts stay on the phone; sharing one uploads it with the same id.
@MainActor
final class LocalJournalTests: XCTestCase {
    private func photo() throws -> ProcessedPhoto {
        let size = CGSize(width: 800, height: 600)
        let image = UIGraphicsImageRenderer(size: size, format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }())
            .image { ctx in UIColor.systemTeal.setFill(); ctx.fill(CGRect(origin: .zero, size: size)) }
        return try XCTUnwrap(PhotoProcessor.process(image.cgImage!))
    }

    func testSaveReadShareDelete() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let journal = LocalJournal(root: root)
        let me = SampleData.me

        var draft = PostDraft(caption: "quiet day", tags: ["home"], visibility: .justMe)
        draft.photo = try photo()
        let saved = try journal.save(draft, by: me)
        XCTAssertTrue(saved.isLocal)

        // comes back after a relaunch, with its photo on disk
        let loaded = try XCTUnwrap(LocalJournal(root: root).posts(for: me).first)
        XCTAssertEqual(loaded.id, saved.id)
        XCTAssertEqual(loaded.caption, "quiet day")
        XCTAssertEqual(loaded.visibility, .justMe)
        XCTAssertTrue(loaded.isLocal)
        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(loaded.fullURL).path))

        // sharing makes an upload draft with the same id and photo
        let up = try XCTUnwrap(journal.draft(for: loaded, visibility: .friends, me: me))
        XCTAssertEqual(up.id, saved.id)
        XCTAssertEqual(up.visibility, .friends)
        XCTAssertNotNil(up.photo)
        let uploaded = try await MockPostService(me: me, seed: false).createPost(up, by: me)
        XCTAssertEqual(uploaded.id, saved.id)

        journal.delete(saved.id, for: me.id)
        XCTAssertTrue(journal.posts(for: me).isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: try XCTUnwrap(loaded.fullURL).path))
    }

    func testJournalIsPerAccount() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let journal = LocalJournal(root: root)
        _ = try journal.save(PostDraft(caption: "mine", tags: [], visibility: .justMe), by: SampleData.me)
        let someoneElse = Person(id: UUID(), username: "other", displayName: "")
        XCTAssertTrue(journal.posts(for: someoneElse).isEmpty)
    }
}

final class ScrollBarTests: XCTestCase {
    func testBarStaysInsideAndHidesWhenEverythingFits() {
        XCTAssertFalse(ScrollBarSpot(offset: 0, visible: 700, content: 700).needed)
        let top = ScrollBarSpot(offset: 0, visible: 700, content: 1400)
        XCTAssertEqual(top.y, 0); XCTAssertEqual(top.length, 350)
        let end = ScrollBarSpot(offset: 700, visible: 700, content: 1400)
        XCTAssertEqual(end.y + end.length, 700)
        XCTAssertEqual(ScrollBarSpot(offset: 900, visible: 700, content: 1400).y, end.y)     // bouncing
        XCTAssertEqual(ScrollBarSpot(offset: 0, visible: 700, content: 100_000).length, 36)  // never a speck
    }
}

final class FeedStartTests: XCTestCase {
    @MainActor func testOpensOnFriendsUnlessYouHaveNone() async {
        let store = AppStore()
        XCTAssertEqual(store.feedStart, .friends)       // not loaded yet: don't guess
        await store.load()
        XCTAssertFalse(store.friends.isEmpty)
        XCTAssertEqual(store.feedStart, .friends)
        store.connections = []
        XCTAssertEqual(store.feedStart, .everyone)
    }
}

final class FriendsSheetTests: XCTestCase {
    func testFriendsAreSortedAndFiltered() {
        func person(_ username: String, _ name: String) -> Person {
            var p = SampleData.me
            p.username = username; p.displayName = name
            return p
        }
        let all = [person("zed", "ana"), person("leo", ""), person("bea", "Zoe")]
        XCTAssertEqual(FriendsSheet.matching("", in: all).map(\.username), ["zed", "leo", "bea"])
        XCTAssertEqual(FriendsSheet.matching("@LE", in: all).map(\.username), ["leo"])
        XCTAssertEqual(FriendsSheet.matching("zo", in: all).map(\.username), ["bea"])
        XCTAssertTrue(FriendsSheet.matching("nobody", in: all).isEmpty)
    }
}

final class DrawnTrimTests: XCTestCase {
    func testPresetsStillReadByName() {
        XCTAssertEqual(PixelTrim(rawValue: "hearts")?.tile, PixelTrim.hearts.tile)
        XCTAssertEqual(PixelTrim(rawValue: "diamonds")?.label, "flowers")
        XCTAssertNil(PixelTrim(rawValue: ""))
        XCTAssertNil(PixelTrim(rawValue: "nope"))
        XCTAssertEqual(PixelTrim.allCases.count, 6)
        XCTAssertFalse(PixelTrim.hearts.isCustom)
    }

    func testDrawnTrimRoundTrips() {
        let grid: [[Character]] = [
            Array("......"),          // empty rows at the top and bottom are dropped
            Array(".o..o."),
            Array("oxxxxo"),
            Array("......"),
        ]
        let trim = PixelTrim(drawing: grid)
        XCTAssertEqual(trim?.rawValue, "custom:.o..o./oxxxxo")
        XCTAssertTrue(trim?.isCustom ?? false)
        XCTAssertEqual(PixelTrim(rawValue: trim!.rawValue)?.tile, [".o..o.", "oxxxxo"])
    }

    func testRejectsBadPatterns() {
        XCTAssertNil(PixelTrim(drawing: [Array("....")]))                       // nothing drawn
        XCTAssertNil(PixelTrim(rawValue: "custom:"))
        XCTAssertNil(PixelTrim(rawValue: "custom:ab/xo"))                       // only . x o
        XCTAssertNil(PixelTrim(rawValue: "custom:" + String(repeating: "x", count: 13)))   // too wide
        XCTAssertNil(PixelTrim(rawValue: "custom:" + Array(repeating: "x", count: 7).joined(separator: "/")))   // too tall
    }

    func testUnevenRowsArePadded() {
        XCTAssertEqual(PixelTrim(rawValue: "custom:x/xxo")?.tile, ["x..", "xxo"])
    }
}

final class RecapWeekTests: XCTestCase {
    func testWeeksRunMondayToSunday() {
        let cal = Calendar.recapWeek
        // a Sunday and the Monday after it are in different recap weeks
        let sunday = DateComponents(calendar: .current, year: 2026, month: 12, day: 13, hour: 21).date!
        let monday = DateComponents(calendar: .current, year: 2026, month: 12, day: 14, hour: 9).date!
        let sundayWeek = cal.dateInterval(of: .weekOfYear, for: sunday)!
        XCTAssertEqual(cal.component(.weekday, from: sundayWeek.start), 2)          // starts on a Monday
        XCTAssertEqual(LocalDay(sundayWeek.start).key, LocalDay(DateComponents(calendar: .current, year: 2026, month: 12, day: 7).date!).key)
        XCTAssertEqual(LocalDay(cal.dateInterval(of: .weekOfYear, for: monday)!.start).key, LocalDay(monday).key)
    }
}

final class CollageLayoutTests: XCTestCase {
    func testEveryPhotoGetsASpotInsideTheBox() {
        let size = CGSize(width: 380, height: 640)
        for n in 1...7 {
            let layout = CollageLayout(size: size, cardWidth: 280, heights: (0..<n).map { 300 + CGFloat($0 % 3) * 60 })
            XCTAssertEqual(layout.places.count, n, "\(n) photos")
            XCTAssertGreaterThan(layout.scale, 0.2)
            for p in layout.places.values {
                XCTAssertLessThanOrEqual(abs(p.x), size.width / 2)
                XCTAssertLessThanOrEqual(abs(p.y), size.height / 2)
            }
        }
    }

    func testTallPhotosShareARow() {
        // tall, short, tall, short → the two tall ones end up side by side
        let layout = CollageLayout(size: CGSize(width: 380, height: 640), cardWidth: 280, heights: [460, 260, 460, 260])
        XCTAssertEqual(layout.places[0]?.row, layout.places[2]?.row)
        XCTAssertEqual(layout.places[1]?.row, layout.places[3]?.row)
    }
}

final class CommentReplyTests: XCTestCase {
    func testRepliesSitUnderTheirComment() {
        let post = UUID(), a = SampleData.friends[0], b = SampleData.friends[1]
        let first = Comment(id: UUID(), postID: post, author: a, text: "so cute")
        let second = Comment(id: UUID(), postID: post, author: b, text: "the vibes")
        let reply = Comment(id: UUID(), postID: post, author: b, text: "right??", replyTo: first.id)
        let orphan = Comment(id: UUID(), postID: post, author: a, text: "lol", replyTo: UUID())   // its comment is gone

        let threads = AppStore.threads([first, second, reply, orphan])
        XCTAssertEqual(threads.map(\.comment.id), [first.id, second.id, orphan.id])
        XCTAssertEqual(threads[0].replies.map(\.id), [reply.id])
        XCTAssertTrue(threads[1].replies.isEmpty)
    }
}

final class AppleSignInTests: XCTestCase {
    func testNonceIsHashedTheWayAppleChecksIt() {
        // the well-known SHA-256 of "abc"
        XCTAssertEqual(AppleSignIn.sha256("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        let a = AppleSignIn.makeNonce(), b = AppleSignIn.makeNonce()
        XCTAssertEqual(a.count, 32)
        XCTAssertNotEqual(a, b)
    }
}

final class SavedPostsTests: XCTestCase {
    private let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
    override func tearDown() { try? FileManager.default.removeItem(at: file) }

    private func post(_ me: Person, _ name: String) -> Post {
        var p = Post(id: UUID(), author: me, day: .today, caption: name, tags: ["coffee"], visibility: .friends,
                     image: nil, aspect: 1.25, tint: nil)
        p.thumbURL = URL(string: "https://example.com/\(name)-thumb.jpg?token=old")
        p.paths = ["\(name)/full.jpg"]
        return p
    }

    func testPostsComeBackAfterRelaunch() throws {
        let me = Person(id: UUID(), username: "me", displayName: "me")
        let here = post(me, "here"), notHere = post(me, "nothere")
        SavedPosts.save([here, notHere], for: me.id, to: file)
        let back = SavedPosts.load(for: me, from: file) { $0.path.contains("/here") }
        XCTAssertEqual(back.map(\.id), [here.id, notHere.id])
        XCTAssertEqual(back[0].caption, "here")
        XCTAssertEqual(back[0].tags, ["coffee"])
        XCTAssertEqual(back[0].visibility, .friends)
        XCTAssertEqual(back[0].aspect, 1.25)
        XCTAssertEqual(back[0].paths, here.paths)
        XCTAssertEqual(back[0].thumbURL, here.thumbURL)
        XCTAssertNil(back[1].thumbURL, "an old link is no use unless the photo is already on the phone")
    }

    func testOnlyForTheSameAccountAndNeverJustMe() {
        let me = Person(id: UUID(), username: "me", displayName: "me")
        var secret = post(me, "secret"); secret.isLocal = true
        SavedPosts.save([secret, post(me, "shared")], for: me.id, to: file)
        XCTAssertEqual(SavedPosts.load(for: me, from: file) { _ in true }.map(\.caption), ["shared"])
        let other = Person(id: UUID(), username: "other", displayName: "other")
        XCTAssertTrue(SavedPosts.load(for: other, from: file) { _ in true }.isEmpty)
    }
}

final class PhotoZoomTests: XCTestCase {
    private let screen = CGSize(width: 400, height: 800)
    private let photo = CGRect(x: 40, y: 200, width: 320, height: 320)
    private var center: CGPoint { CGPoint(x: photo.midX, y: photo.midY) }

    /// Which bit of the unzoomed photo is showing at `p`.
    private func under(_ p: CGPoint, _ z: PhotoZoom) -> CGPoint {
        CGPoint(x: center.x + (p.x - center.x - z.offset.width) / z.scale,
                y: center.y + (p.y - center.y - z.offset.height) / z.scale)
    }

    func testPhotoStaysUnderTheFingers() {
        var z = PhotoZoom()
        var from = CGPoint(x: 100, y: 260)
        let start = under(from, z)
        for step in 1...20 {
            let to = CGPoint(x: 100 + CGFloat(step) * 4, y: 260 - CGFloat(step) * 2)
            z.pinch(by: 1.05, from: from, to: to, center: center)
            from = to
        }
        XCTAssertEqual(z.scale, pow(1.05, 20), accuracy: 0.001)
        XCTAssertEqual(under(from, z).x, start.x, accuracy: 0.01)
        XCTAssertEqual(under(from, z).y, start.y, accuracy: 0.01)
    }

    func testNeverRestsOffScreenOrPastTheLimit() {
        for scale in [1.2, 2.5, 6.0] {
            for far in [-5000.0, 0, 5000] {
                let z = PhotoZoom(scale: scale, offset: CGSize(width: far, height: far)).settled(photo: photo, screen: screen)
                XCTAssertLessThanOrEqual(z.scale, PhotoZoom.most + 0.001)
                for (mid, length, room) in [(photo.midX + z.offset.width, photo.width * z.scale, screen.width),
                                            (photo.midY + z.offset.height, photo.height * z.scale, screen.height)] {
                    let low = mid - length / 2, high = mid + length / 2
                    if length >= room {   // fills the screen: no gap on either side
                        XCTAssertLessThanOrEqual(low, 0.01); XCTAssertGreaterThanOrEqual(high, room - 0.01)
                    } else {              // smaller: centered, the same gap on both sides
                        XCTAssertEqual(low, room - high, accuracy: 0.01)
                    }
                }
            }
        }
    }

    func testRestingSpotDoesNotMove() {
        let z = PhotoZoom(scale: 3, offset: CGSize(width: 50, height: -20))
        XCTAssertEqual(z.settled(photo: photo, screen: screen), z)
        XCTAssertEqual(z.stretched(photo: photo, screen: screen), z)
    }
}
