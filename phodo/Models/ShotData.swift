#if DEBUG
import SwiftUI

/// App Store screenshots only (tools/screenshots). Launched with
/// `-demo -demoSignedIn -shot feed|today|profile|scrapbooks|recap`, the demo opens
/// on that screen with real pics in it. Not compiled into the released app.
enum ShotData {
    static let screen = Backend.isDemo ? UserDefaults.standard.string(forKey: "shot") : nil

    static var me: Person {
        var p = SampleData.me
        p.username = "camille"; p.displayName = "camille"; p.nameTrim = "hearts"; p.face = "(=•ω•=)"
        return p
    }

    private static func post(_ asset: String, _ caption: String, by author: Person, tag: String, aspect: CGFloat,
                             day: LocalDay, hoursAgo: Double = 0) -> Post {
        var p = Post(id: UUID(), author: author, day: day, caption: caption, tags: [tag], visibility: .friends,
                     image: crop(UIImage(named: asset), aspect), aspect: aspect, tint: nil)
        p.createdAt = Date().addingTimeInterval(-hoursAgo * 3600)
        return p
    }

    /// The pics are square; trim them to a few shapes so the pages look like a real camera roll.
    private static func crop(_ image: UIImage?, _ aspect: CGFloat) -> UIImage? {
        guard let cg = image?.cgImage else { return image }
        let side = CGFloat(cg.width)
        let w = aspect > 1 ? side / aspect : side, h = aspect > 1 ? side : side * aspect
        return cg.cropping(to: CGRect(x: (side - w) / 2, y: (side - h) / 2, width: w, height: h)).map { UIImage(cgImage: $0) }
    }

    static func feed() -> [Post] {
        // everyone has their own border; sam drew theirs
        let looks = [("diamonds", "rose"), ("zigzag", "sage"), ("scallop", "peach"), ("sparkles", "sky"),
                     ("custom:.xx..xx..../xxxxxxxx.o../xxxxxxxx..../.xxxxxx..o../..xxxx....../...xx.......", "butter")]
        let f = zip(SampleData.friends, looks).map { friend, look in
            var p = friend; p.nameTrim = look.0; p.theme = look.1; return p
        }
        return [
            post("IntroCafe", "coffee run", by: f[0], tag: "coffee", aspect: 1.25, day: .today, hoursAgo: 0.4),
            post("IntroSunset", "last swim", by: f[3], tag: "outside", aspect: 0.8, day: .today, hoursAgo: 1.2),
            post("IntroFood", "worth the line", by: f[2], tag: "food", aspect: 1.0, day: .today, hoursAgo: 2.5),
            post("IntroGlass", "look up", by: f[1], tag: "outside", aspect: 1.2, day: .today, hoursAgo: 4),
            post("IntroCoffee", "slow morning", by: f[4], tag: "cozy", aspect: 1.0, day: .today, hoursAgo: 7),
        ]
    }

    /// My pics, newest first: on last week's days (for the recap), or the days just gone.
    static func mine(_ me: Person) -> [Post] {
        let thisMonday = LocalDay(Calendar.recapWeek.dateInterval(of: .weekOfYear, for: Date())?.start ?? Date())
        let start = screen == "recap" ? thisMonday : LocalDay.today
        let rows: [(Int, String, String, String, CGFloat)] = [
            (1, "IntroFriends", "us ✌︎", "friends", 1.0),
            (2, "IntroGlass", "look up", "outside", 1.2),
            (3, "IntroFood", "worth the line", "food", 0.85),
            (5, "IntroSunset", "last swim", "outside", 1.0),
            (6, "IntroCafe", "coffee run", "coffee", 1.2),
            (7, "IntroCoffee", "slow morning", "coffee", 1.0),
        ]
        return rows.map { back, asset, caption, tag, aspect in
            post(asset, caption, by: me, tag: tag, aspect: aspect, day: start.adding(days: -back), hoursAgo: Double(back) * 24)
        }
    }

    static func boards(_ posts: [Post]) -> [Board] {
        func pick(_ captions: [String]) -> [UUID] { captions.compactMap { c in posts.first { $0.caption == c }?.id } }
        return [Board(id: UUID(), name: "little things", postIDs: pick(["coffee run", "look up", "worth the line", "slow morning"])),
                Board(id: UUID(), name: "coffee", postIDs: pick(["coffee run", "slow morning"])),
                Board(id: UUID(), name: "summer", postIDs: pick(["last swim"]))]
    }
}
#endif
