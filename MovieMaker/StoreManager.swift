//
//  StoreManager.swift
//  Channel Link
//
//  Handles StoreKit 2 subscriptions and Pro status
//

import Foundation
import StoreKit

@MainActor
class StoreManager: ObservableObject {

    // MARK: - Development Flag
    // Set to true to enable Pro features without purchase (for testing only)
    private let ENABLE_PRO_FOR_DEVELOPMENT = false

    // MARK: - Published Properties
    @Published var isPro: Bool = false
    @Published var isLoading: Bool = false
    @Published var products: [Product] = []
    /// Legacy coin balance. 1 coin = 1 export. Coins are no longer sold or
    /// granted to new installs, but anyone who already holds coins keeps
    /// spending them on exports until they run out.
    @Published var coinBalance: Int = 0

    /// True until a free user saves their first video. New installs get one
    /// free export; after that, saving a video needs Pro (or leftover coins).
    @Published var hasFreeExport: Bool = false

    // MARK: - Free tier config
    /// Coins the pre-v2.4 migration seeded. Only used to migrate v2.3 installs;
    /// new installs get `hasFreeExport` instead of coins.
    static let initialFreeCoins = 1
    private let coinBalanceKey = "moviemaker.coinBalance"
    private let firstFreeExportUsedKey = "moviemaker.firstFreeExportUsed"
    private let coinsInitializedKey = "moviemaker.coinsInitialized"
    // Legacy key from v2.3 (used-count model). Migrated on first launch of v2.4.
    private let legacyFreeExportsUsedKey = "moviemaker.freeExportsUsed"

    // MARK: - Daily Spin
    /// When the user last spun. Nil means they've never spun.
    @Published var lastSpinDate: Date?
    private let lastSpinKey = "moviemaker.lastSpinDate"

    /// When the user first spun — anchors the new-user window below. Set once.
    @Published var firstSpinDate: Date?
    private let firstSpinKey = "moviemaker.firstSpinDate"

    /// New users are guaranteed to win for their first few days to build the
    /// habit; after that the odds drop to the normal ~50% rate.
    static let newUserWinDays = 3
    var isInNewUserWindow: Bool {
        guard let first = firstSpinDate else { return false }
        return Date().timeIntervalSince(first) < Double(Self.newUserWinDays) * 86_400
    }

    /// Daily spin rules.
    ///   - First-ever spin: guaranteed win of 2 coins (seeds user to 3 total).
    ///   - First few days (newUserWinDays): always a win — mostly +1, 20% +2 —
    ///     so new users reliably earn free videos and build the habit.
    ///   - After that, odds drop to the normal ~50% total win rate:
    ///       1/8  (12.5%) → +2 coins  (jackpot)
    ///       1/2  (50%)   → +1 coin   (37.5% exclusive of jackpot band)
    ///       otherwise    → nothing (come back tomorrow)
    static let spinChance2Coins: Double = 1.0 / 8.0
    static let spinChance1Coin:  Double = 1.0 / 2.0

    /// Has today already been spun?
    var hasSpunToday: Bool {
        guard let last = lastSpinDate else { return false }
        return Calendar.current.isDateInToday(last)
    }

    /// User is eligible to spin now.
    var canSpinNow: Bool { !hasSpunToday }

    /// Result of a spin — announced back to the UI to animate the reveal.
    enum SpinResult {
        case win(Int)
        case lose
    }

    /// Roll the spin. Persists the spin date and credits coins if won.
    func performSpin() -> SpinResult {
        guard canSpinNow else { return .lose }

        let firstEver = lastSpinDate == nil
        // Anchor the new-user window on the very first spin.
        if firstSpinDate == nil {
            let d = Date()
            firstSpinDate = d
            UserDefaults.standard.set(d, forKey: firstSpinKey)
        }
        let result: SpinResult
        if firstEver {
            // Guaranteed +2 seeds new users at 3 total coins.
            result = .win(2)
        } else if isInNewUserWindow {
            // First few days: always a win (mostly +1, occasional +2) so new
            // users reliably earn free videos and build the habit.
            result = Double.random(in: 0..<1) < 0.2 ? .win(2) : .win(1)
        } else {
            let r = Double.random(in: 0..<1)
            if r < Self.spinChance2Coins {
                result = .win(2)
            } else if r < Self.spinChance1Coin {
                result = .win(1)
            } else {
                result = .lose
            }
        }

        if case .win(let amount) = result {
            addCoins(amount)
        }

        let now = Date()
        lastSpinDate = now
        UserDefaults.standard.set(now, forKey: lastSpinKey)

        return result
    }

    /// Whether the user can save a finished video right now without hitting the paywall.
    var canStartExport: Bool {
        isPro || hasFreeExport || coinBalance > 0
    }

    // MARK: - Product IDs
    // NOTE: These must match your App Store Connect configuration
    // and the .storekit file used for local testing.
    static let monthlySubscriptionID = "com.christianokeke.moviemaker.pro.monthly"
    static let yearlySubscriptionID  = "com.christianokeke.moviemaker.pro.yearly"
    static let coins5ID              = "com.christianokeke.moviemaker.coins.5"
    static let coins15ID             = "com.christianokeke.moviemaker.coins.15"

    static let subscriptionIDs = [monthlySubscriptionID, yearlySubscriptionID]
    /// Coin packs are no longer sold, but their IDs stay so late-arriving or
    /// re-delivered coin transactions are still credited.
    static let consumableIDs   = [coins5ID, coins15ID]
    static let allProductIDs   = subscriptionIDs + consumableIDs
    /// Products the paywall offers: Pro only, yearly first.
    static let sellableProductIDs = [yearlySubscriptionID, monthlySubscriptionID]

    /// How many coins a consumable product grants when purchased.
    static func coinsForProduct(_ id: String) -> Int {
        switch id {
        case coins5ID:  return 5
        case coins15ID: return 15
        default:        return 0
        }
    }

    // MARK: - Transaction Updates
    private var updateListenerTask: Task<Void, Error>? = nil

    // MARK: - Initialization
    init() {
        // First-launch bootstrap:
        //   - existing coin install: keep the stored balance; they already had
        //     their starter coin, so no extra free export.
        //   - v2.3 install: migrate the "freeExportsUsed" counter into coins.
        //   - brand-new install: no coins, one free export.
        let ud = UserDefaults.standard
        if ud.bool(forKey: coinsInitializedKey) {
            coinBalance = ud.integer(forKey: coinBalanceKey)
            if ud.object(forKey: firstFreeExportUsedKey) == nil {
                ud.set(true, forKey: firstFreeExportUsedKey)
            }
        } else if ud.object(forKey: legacyFreeExportsUsedKey) != nil {
            let migrated = max(0, Self.initialFreeCoins - ud.integer(forKey: legacyFreeExportsUsedKey))
            coinBalance = migrated
            ud.set(coinBalance, forKey: coinBalanceKey)
            ud.set(true, forKey: coinsInitializedKey)
            ud.removeObject(forKey: legacyFreeExportsUsedKey)
            ud.set(true, forKey: firstFreeExportUsedKey)
        } else {
            coinBalance = 0
            ud.set(coinBalance, forKey: coinBalanceKey)
            ud.set(true, forKey: coinsInitializedKey)
            ud.set(false, forKey: firstFreeExportUsedKey)
        }
        hasFreeExport = !ud.bool(forKey: firstFreeExportUsedKey)
        // Restore last spin date (nil if never spun).
        lastSpinDate = ud.object(forKey: lastSpinKey) as? Date
        firstSpinDate = ud.object(forKey: firstSpinKey) as? Date

        // Start listening for transaction updates
        updateListenerTask = listenForTransactions()

        Task {
            await loadProducts()
            await updateProStatus()
        }
    }

    /// Called by the export flow after a video is successfully saved to Photos.
    /// No-op for Pro users. Otherwise uses the free first export, then any
    /// leftover coins.
    func recordExport() {
        guard !isPro else { return }
        if hasFreeExport {
            hasFreeExport = false
            UserDefaults.standard.set(true, forKey: firstFreeExportUsedKey)
            return
        }
        coinBalance = max(0, coinBalance - 1)
        UserDefaults.standard.set(coinBalance, forKey: coinBalanceKey)
    }

    /// Credit coins from a completed consumable purchase (legacy) or a daily spin.
    func addCoins(_ n: Int) {
        guard n > 0 else { return }
        coinBalance += n
        UserDefaults.standard.set(coinBalance, forKey: coinBalanceKey)
    }

    deinit {
        updateListenerTask?.cancel()
    }

    // MARK: - Product Loading
    func loadProducts() async {
        isLoading = true
        defer { isLoading = false }

        do {
            let loadedProducts = try await Product.products(for: Self.sellableProductIDs)

            DispatchQueue.main.async {
                // Sort so the paywall UI can rely on a stable order (yearly → monthly).
                let order = Self.sellableProductIDs
                self.products = loadedProducts.sorted { a, b in
                    (order.firstIndex(of: a.id) ?? 99) < (order.firstIndex(of: b.id) ?? 99)
                }
                print("✅ Loaded \(loadedProducts.count) products")
            }
        } catch {
            print("❌ Failed to load products: \(error)")
        }
    }

    /// Convenience lookup by product ID for the paywall UI.
    func product(id: String) -> Product? {
        products.first { $0.id == id }
    }

    // MARK: - Purchase
    func purchase(_ product: Product) async throws -> Bool {
        isLoading = true
        defer { isLoading = false }

        // Start purchase
        let result = try await product.purchase()

        switch result {
        case .success(let verification):
            // Verify the transaction
            let transaction = try StoreManager.checkVerified(verification)

            // Consumable = grant coins. Subscription = flip isPro on.
            // Handled by the same function used by the background transaction
            // listener, so we don't double-credit if both paths race.
            await handleVerified(transaction)

            // Finish the transaction
            await transaction.finish()

            print("✅ Purchase successful: \(product.id)")
            return true

        case .userCancelled:
            print("ℹ️ User cancelled purchase")
            return false

        case .pending:
            print("⏳ Purchase pending")
            return false

        @unknown default:
            print("⚠️ Unknown purchase result")
            return false
        }
    }

    /// Apply the effect of a verified transaction. Consumables grant coins
    /// exactly once per unique transaction ID (idempotent even if the App Store
    /// resends). Subscriptions just trigger a Pro re-check.
    private func handleVerified(_ transaction: Transaction) async {
        if Self.consumableIDs.contains(transaction.productID) {
            // Idempotency: guard against re-applying the same transaction if
            // the App Store re-delivers it after a crash between crediting
            // and calling .finish().
            let key = "moviemaker.processedTx.\(transaction.id)"
            let ud = UserDefaults.standard
            if !ud.bool(forKey: key) {
                addCoins(Self.coinsForProduct(transaction.productID))
                ud.set(true, forKey: key)
            }
        } else if Self.subscriptionIDs.contains(transaction.productID) {
            await updateProStatus()
        }
    }

    // MARK: - Restore Purchases
    func restorePurchases() async {
        isLoading = true
        defer { isLoading = false }

        do {
            // Sync with App Store
            try await AppStore.sync()

            // Update Pro status
            await updateProStatus()

            print("✅ Purchases restored")
        } catch {
            print("❌ Failed to restore purchases: \(error)")
        }
    }

    // MARK: - Pro Status
    func updateProStatus() async {
        // Screenshot / demo hook: MM_PRO=1 pins isPro on regardless of receipt.
        // Safe because isPro=true is a bypass, not a state that grants entitlements.
        if ProcessInfo.processInfo.environment["MM_PRO"] == "1" {
            DispatchQueue.main.async { self.isPro = true }
            return
        }
        // Check development flag first
        if ENABLE_PRO_FOR_DEVELOPMENT {
            DispatchQueue.main.async {
                self.isPro = true
                print("🔓 Pro features enabled (development mode)")
            }
            return
        }

        var isProUser = false

        // Any active subscription in the Pro family flips isPro on.
        for await result in Transaction.currentEntitlements {
            do {
                let transaction = try StoreManager.checkVerified(result)
                if Self.subscriptionIDs.contains(transaction.productID) {
                    isProUser = true
                    break
                }
            } catch {
                print("❌ Transaction verification failed: \(error)")
            }
        }

        DispatchQueue.main.async {
            self.isPro = isProUser
            print(self.isPro ? "✅ User is Pro" : "ℹ️ User is Free")
        }
    }

    // MARK: - Transaction Listener
    func listenForTransactions() -> Task<Void, Error> {
        return Task.detached {
            for await result in Transaction.updates {
                do {
                    let transaction = try StoreManager.checkVerified(result)

                    Task { @MainActor in
                        await self.handleVerified(transaction)
                    }

                    await transaction.finish()
                } catch {
                    print("❌ Transaction verification failed: \(error)")
                }
            }
        }
    }

    // MARK: - Transaction Verification
    nonisolated static func checkVerified<T>(_ result: VerificationResult<T>) throws -> T {
        switch result {
        case .unverified:
            throw StoreError.failedVerification
        case .verified(let safe):
            return safe
        }
    }
}

// MARK: - Store Errors
enum StoreError: Error {
    case failedVerification
}
