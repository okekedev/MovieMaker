//
//  StoreManagerTests.swift
//  MovieMakerTests
//
//  Tests StoreManager's coin + Pro accounting directly, without going through
//  StoreKit itself. StoreKit is Apple's code; what we own (and what breaks in
//  practice) is the balance/state math on top of it.
//
//  Pricing model (v2.9+): one free export for new installs, then Pro
//  (monthly or yearly). Coins are no longer sold, but existing balances and
//  late coin transactions are still credited and spent.
//    • fresh install → 0 coins, one free export
//    • first save uses the free export; the next one needs Pro or coins
//    • addCoins(5/15) → balance +5/+15, isPro unchanged (legacy credits)
//    • flip isPro on (as if monthly/yearly sub verified) → metering bypassed
//    • balances and the free-export flag persist across re-init
//    • existing coin installs and v2.3 installs migrate without a bonus export
//

import XCTest
@testable import MovieMaker

@MainActor
final class StoreManagerTests: XCTestCase {
    var store: StoreManager!

    override func setUp() async throws {
        try await super.setUp()

        // Wipe UserDefaults keys so we start as a brand-new install.
        for key in Self.storeKeys {
            UserDefaults.standard.removeObject(forKey: key)
        }
        // Also clear any leftover consumable idempotency markers.
        for key in UserDefaults.standard.dictionaryRepresentation().keys
            where key.hasPrefix("moviemaker.processedTx.") {
            UserDefaults.standard.removeObject(forKey: key)
        }

        store = StoreManager()
        XCTAssertEqual(store.coinBalance, 0, "fresh install gets no coins")
        XCTAssertTrue(store.hasFreeExport, "fresh install gets one free export")
        XCTAssertFalse(store.isPro, "fresh install is not Pro")
    }

    static let storeKeys = [
        "moviemaker.coinBalance",
        "moviemaker.coinsInitialized",
        "moviemaker.freeExportsUsed",
        "moviemaker.firstFreeExportUsed",
        "moviemaker.lastSpinDate",
    ]

    /// Wipe state and build a StoreManager as if upgrading from an older build.
    private func reinitAfter(_ prepare: (UserDefaults) -> Void) {
        store = nil
        let ud = UserDefaults.standard
        for key in Self.storeKeys { ud.removeObject(forKey: key) }
        prepare(ud)
        store = StoreManager()
    }

    /// Spend the new-install free export so coin math can be tested on its own.
    private func useFreeExport() {
        store.recordExport()
        XCTAssertFalse(store.hasFreeExport)
    }

    override func tearDown() async throws {
        store = nil
        try await super.tearDown()
    }

    // MARK: - Consumable coin accounting

    func testBuy5CoinsIncrementsBy5() {
        let before = store.coinBalance
        store.addCoins(5)
        XCTAssertEqual(store.coinBalance, before + 5,
                       "buying the 5-coin pack should add exactly 5 coins")
        XCTAssertFalse(store.isPro, "consumables must not flip isPro on")
    }

    func testBuy15CoinsIncrementsBy15() {
        let before = store.coinBalance
        store.addCoins(15)
        XCTAssertEqual(store.coinBalance, before + 15,
                       "buying the 15-coin pack should add exactly 15 coins")
        XCTAssertFalse(store.isPro)
    }

    func testCoinsAreCumulativeAcrossPurchases() {
        let before = store.coinBalance
        store.addCoins(5)
        store.addCoins(15)
        store.addCoins(5)
        XCTAssertEqual(store.coinBalance, before + 25)
    }

    func testAddCoinsGuardsAgainstNegativeOrZero() {
        let before = store.coinBalance
        store.addCoins(0)
        store.addCoins(-3)
        XCTAssertEqual(store.coinBalance, before,
                       "addCoins should no-op on zero/negative amounts")
    }

    // MARK: - Free first export

    func testFirstExportIsFreeThenPaywall() {
        XCTAssertTrue(store.canStartExport, "first export needs no purchase")
        store.recordExport()
        XCTAssertFalse(store.hasFreeExport, "free export is used up after one save")
        XCTAssertEqual(store.coinBalance, 0, "free export must not touch coins")
        XCTAssertFalse(store.canStartExport,
                       "second export as a free user must hit the paywall")
    }

    func testFreeExportUsedPersistsAcrossReInit() {
        store.recordExport()
        store = nil
        store = StoreManager()
        XCTAssertFalse(store.hasFreeExport,
                       "relaunching must not hand out another free export")
        XCTAssertFalse(store.canStartExport)
    }

    func testUnusedFreeExportPersistsAcrossReInit() {
        store = nil
        store = StoreManager()
        XCTAssertTrue(store.hasFreeExport,
                      "an unused free export survives relaunch")
    }

    func testProDoesNotConsumeFreeExport() {
        store.isPro = true
        store.recordExport()
        XCTAssertTrue(store.hasFreeExport)
    }

    // MARK: - Existing users keep what they have

    func testExistingCoinInstallKeepsCoinsWithoutBonusExport() {
        reinitAfter { ud in
            ud.set(true, forKey: "moviemaker.coinsInitialized")
            ud.set(4, forKey: "moviemaker.coinBalance")
        }
        XCTAssertEqual(store.coinBalance, 4, "existing coins are kept")
        XCTAssertFalse(store.hasFreeExport,
                       "existing installs already had their starter coin")
        XCTAssertTrue(store.canStartExport, "leftover coins still export")
    }

    func testExistingInstallWithNoCoinsHitsPaywall() {
        reinitAfter { ud in
            ud.set(true, forKey: "moviemaker.coinsInitialized")
            ud.set(0, forKey: "moviemaker.coinBalance")
        }
        XCTAssertFalse(store.canStartExport)
    }

    func testLegacyV23InstallMigratesToCoins() {
        reinitAfter { ud in
            ud.set(0, forKey: "moviemaker.freeExportsUsed")
        }
        XCTAssertEqual(store.coinBalance, StoreManager.initialFreeCoins,
                       "v2.3 users who never exported keep their starter coin")
        XCTAssertFalse(store.hasFreeExport, "and get no extra free export")
    }

    func testLeftoverCoinsSpendAfterFreeExport() {
        store.addCoins(2)
        store.recordExport()                 // free export
        XCTAssertEqual(store.coinBalance, 2)
        store.recordExport()                 // first coin
        store.recordExport()                 // second coin
        XCTAssertEqual(store.coinBalance, 0)
        XCTAssertFalse(store.canStartExport)
    }

    // MARK: - What the paywall sells

    func testPaywallSellsProOnly() {
        XCTAssertEqual(StoreManager.sellableProductIDs,
                       [StoreManager.yearlySubscriptionID, StoreManager.monthlySubscriptionID])
        for id in StoreManager.consumableIDs {
            XCTAssertFalse(StoreManager.sellableProductIDs.contains(id),
                           "coin packs must not be offered")
        }
    }

    func testLegacyCoinTransactionsStillCredit() {
        // Coins are no longer sold, but a re-delivered coin transaction must
        // still be recognised and credited.
        XCTAssertEqual(StoreManager.coinsForProduct(StoreManager.coins5ID), 5)
        XCTAssertEqual(StoreManager.coinsForProduct(StoreManager.coins15ID), 15)
        XCTAssertTrue(StoreManager.allProductIDs.contains(StoreManager.coins5ID))
    }

    // MARK: - Export metering

    func testExportDecrementsCoinBalance() {
        useFreeExport()
        store.addCoins(3)
        let before = store.coinBalance
        store.recordExport()
        XCTAssertEqual(store.coinBalance, before - 1)
    }

    func testExportFloorsAtZero() {
        useFreeExport()
        // Burn everything, then try one more.
        while store.coinBalance > 0 { store.recordExport() }
        store.recordExport()
        XCTAssertEqual(store.coinBalance, 0,
                       "recordExport must never go negative")
    }

    func testCanStartExportReflectsBalance() {
        useFreeExport()
        store.addCoins(1)
        XCTAssertTrue(store.canStartExport, "leftover coins allow an export")
        while store.coinBalance > 0 { store.recordExport() }
        XCTAssertFalse(store.canStartExport,
                       "no coins = cannot start export as a free user")
    }

    // MARK: - Pro bypass semantics

    func testProUserBypassesCoinMetering() {
        store.isPro = true
        let before = store.coinBalance
        store.recordExport()
        store.recordExport()
        store.recordExport()
        XCTAssertEqual(store.coinBalance, before,
                       "Pro users should not have coins deducted")
        XCTAssertTrue(store.canStartExport)
    }

    func testMonthlyProGrantsUnlimited() {
        // A monthly sub becomes isPro = true after handleVerified. Simulate.
        store.isPro = true
        XCTAssertTrue(store.canStartExport)
    }

    func testYearlyProGrantsUnlimited() {
        store.isPro = true
        XCTAssertTrue(store.canStartExport)
    }

    // MARK: - Persistence / restore semantics

    func testCoinBalancePersistsAcrossReInit() {
        store.addCoins(20)
        let saved = store.coinBalance

        // A new StoreManager instance should read the persisted balance —
        // this is exactly what happens after Restore Purchases when the app
        // relaunches, or after a subscription verification pass.
        store = nil
        store = StoreManager()
        XCTAssertEqual(store.coinBalance, saved,
                       "coin balance must survive StoreManager re-init")
    }

    func testFreshInitDoesNotDoubleGrantFreeCoins() {
        // First init: no coins, one free export.
        XCTAssertEqual(store.coinBalance, 0)
        // Second init on same UserDefaults: keeps whatever's stored, does
        // NOT grant coins.
        store.addCoins(2)
        let saved = store.coinBalance
        store = StoreManager()
        XCTAssertEqual(store.coinBalance, saved,
                       "second launch must not re-seed free coins")
    }

    // MARK: - Daily Spin

    func testFirstSpinIsGuaranteedTwoCoins() {
        let before = store.coinBalance
        let result = store.performSpin()
        if case .win(let n) = result {
            XCTAssertEqual(n, 2, "first spin should always award +2 coins")
        } else {
            XCTFail("first spin should not lose — user's onboarding hook")
        }
        XCTAssertEqual(store.coinBalance, before + 2)
    }

    func testCanOnlySpinOncePerDay() {
        _ = store.performSpin()
        XCTAssertFalse(store.canSpinNow,
                       "same-day second spin must be blocked")
    }
}
