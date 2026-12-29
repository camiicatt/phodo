import StoreKit
import SwiftUI

/// In-app purchases (StoreKit 2): the one-time "draw your own trim" unlock, and tips.
///
/// Products live in App Store Connect → phodo → Monetization → In-App Purchases, with
/// these ids. `Config/Products.storekit` has the same ones for testing from Xcode
/// (Run uses it, so nothing is charged).
///
/// - draw your own trim: non-consumable, yours for good, restores on a new phone
///   (tied to your Apple Account, not your phodo account).
/// - tips: consumable, can be given again and again, unlock nothing.
@MainActor @Observable
final class Purchases {
    static let drawTrimID = "app.phodo.trim.draw"
    static let tipIDs = ["app.phodo.tip.small", "app.phodo.tip.medium", "app.phodo.tip.large"]

    /// Products as the App Store knows them (names and local prices). Empty until loaded,
    /// or when the App Store can't be reached.
    private(set) var products: [String: Product] = [:]
    /// Unlocked drawing your own trim. Remembered on the phone, so it works offline.
    private(set) var ownsDrawing: Bool {
        didSet { UserDefaults.standard.set(ownsDrawing, forKey: Self.ownsKey) }
    }
    /// Goes up after each tip, for the thank-you (text and haptic).
    private(set) var tipsGiven = 0
    /// What's being bought right now (its button shows "…").
    private(set) var buying: String?

    var drawTrim: Product? { products[Self.drawTrimID] }
    var tips: [Product] { Self.tipIDs.compactMap { products[$0] } }

    private static let ownsKey = "ownsTrimDrawing"
    private var listener: Task<Void, Never>?

    init() {
        #if DEBUG
        // simulator runs from the command line don't use the .storekit test file
        let pretend = ProcessInfo.processInfo.arguments.contains("-unlockDrawing")
        #else
        let pretend = false
        #endif
        ownsDrawing = pretend || UserDefaults.standard.bool(forKey: Self.ownsKey)
    }

    /// Call once at launch: hears about purchases made elsewhere (another device, Ask to
    /// Buy approved later, a refund), loads prices, and checks what you own.
    func start() async {
        guard listener == nil else { return }
        listener = Task { [weak self] in
            for await update in StoreKit.Transaction.updates {
                await self?.handle(update)
            }
        }
        await load()
        await refreshOwned()
    }

    func load() async {
        guard let list = try? await Product.products(for: [Self.drawTrimID] + Self.tipIDs) else { return }
        products = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })
    }

    enum Outcome { case bought, cancelled, pending }

    /// Shows Apple's purchase sheet. `.pending` = waiting on Ask to Buy or similar.
    func buy(_ product: Product) async throws -> Outcome {
        buying = product.id
        defer { buying = nil }
        switch try await product.purchase() {
        case .success(let result):
            guard case .verified = result else { throw PurchaseError.notVerified }
            await handle(result)
            return .bought
        case .pending:
            return .pending
        case .userCancelled:
            return .cancelled
        @unknown default:
            return .cancelled
        }
    }

    /// "restore purchases": asks the App Store for what this Apple Account owns.
    func restore() async throws {
        try await StoreKit.AppStore.sync()
        await refreshOwned()
    }

    private func refreshOwned() async {
        var owns = false
        for await entitlement in StoreKit.Transaction.currentEntitlements {
            if case .verified(let t) = entitlement, t.productID == Self.drawTrimID, t.revocationDate == nil {
                owns = true
            }
        }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-unlockDrawing") { owns = true }
        #endif
        // only trust a "no" when the App Store actually answered (prices loaded), so a
        // phone that's offline doesn't lose the unlock
        if owns || !products.isEmpty { ownsDrawing = owns }
    }

    private func handle(_ result: VerificationResult<StoreKit.Transaction>) async {
        guard case .verified(let t) = result else { return }   // never unlock on a bad receipt
        if t.productID == Self.drawTrimID {
            ownsDrawing = t.revocationDate == nil
        } else if Self.tipIDs.contains(t.productID), t.revocationDate == nil, t.purchaseDate > Date().addingTimeInterval(-120) {
            tipsGiven += 1
        }
        await t.finish()
    }

    enum PurchaseError: LocalizedError {
        case notVerified
        var errorDescription: String? { "apple couldn't confirm that purchase. you weren't charged twice, try restore" }
    }
}
