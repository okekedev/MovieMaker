//
//  PaywallView.swift
//  Channel Link
//
//  Pro paywall — one offer (unlimited exports), billed monthly or yearly.
//  Coins are no longer sold; leftover balances still work.
//

import SwiftUI
import StoreKit

struct PaywallView: View {
    /// True when shown at the moment of value: a finished reel is waiting to
    /// be saved to Photos.
    var reelReady: Bool = false

    @EnvironmentObject var storeManager: StoreManager
    @Environment(\.dismiss) var dismiss
    @State private var showProductLoadError = false
    @State private var showPurchaseError = false
    @State private var purchaseErrorMessage = ""
    /// Yearly is preselected; monthly is one tap away.
    @State private var selectedProductID = StoreManager.yearlySubscriptionID
    @State private var trialEligible = false

    var body: some View {
        ZStack {
            LinearGradient(
                colors: Color.brandGradient,
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            ScrollView {
                VStack(spacing: 24.scaled) {
                    Spacer().frame(height: 24.scaled)

                    hero

                    // One offer: Pro, billed monthly or yearly.
                    if storeManager.products.isEmpty {
                        productLoadingState
                    } else {
                        planSection
                        purchaseButton
                    }

                    // Restore + legal
                    restoreAndLegal

                    // Continue with free
                    Button(action: { dismiss() }) {
                        Text("Not now")
                            .font(.system(size: 15.scaled))
                            .foregroundColor(.white.opacity(0.7))
                    }
                    .padding(.bottom, 40.scaled)
                }
                .padding(.horizontal, 24.scaled)
                .iPadReadableWidth()
            }
        }
        .task(id: storeManager.products.count) {
            // Only promise the trial to people Apple will actually give it to.
            if let sub = storeManager.product(id: StoreManager.yearlySubscriptionID)?.subscription {
                trialEligible = await sub.isEligibleForIntroOffer
            } else {
                trialEligible = false
            }
        }
        .alert("Purchase Error", isPresented: $showPurchaseError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(purchaseErrorMessage)
        }
    }

    // MARK: - Sections

    private var hero: some View {
        VStack(spacing: 12.scaled) {
            Image(systemName: "crown.fill")
                .font(.system(size: 44.scaled, weight: .semibold))
                .foregroundColor(.white)

            Text(reelReady ? "Your reel is ready" : "Movie Maker Pro")
                .font(.system(size: 30.scaled, weight: .bold))
                .foregroundColor(.white)
                .multilineTextAlignment(.center)

            Text(reelReady
                 ? "Go Pro to save it to Photos and make unlimited videos."
                 : "Unlimited video exports. Every feature included.")
                .font(.system(size: 16.scaled))
                .foregroundColor(.white.opacity(0.9))
                .multilineTextAlignment(.center)

            if !storeManager.isPro && storeManager.hasFreeExport {
                Text("Your first export is free. No purchase needed.")
                    .font(.system(size: 13.scaled, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 12.scaled)
                    .padding(.vertical, 6.scaled)
                    .background(Color.white.opacity(0.2))
                    .clipShape(Capsule())
            } else if !storeManager.isPro && storeManager.coinBalance > 0 {
                // Legacy coins still work until they run out.
                HStack(spacing: 6.scaled) {
                    Text("You still have")
                    Text("\(storeManager.coinBalance)")
                        .fontWeight(.bold)
                    GoldCoin(size: 18.scaled)
                    Text(storeManager.coinBalance == 1 ? "coin" : "coins")
                }
                .font(.system(size: 14.scaled))
                .foregroundColor(.white.opacity(0.9))
            }
        }
    }

    private var planSection: some View {
        let monthly = storeManager.product(id: StoreManager.monthlySubscriptionID)
        let yearly = storeManager.product(id: StoreManager.yearlySubscriptionID)
        return VStack(spacing: 10.scaled) {
            if let yearly {
                PlanRow(
                    title: "Yearly",
                    price: yearly.displayPrice,
                    period: "/ year",
                    detail: yearlyTrialDetail(yearly),
                    badge: yearlySavingsBadge(monthly: monthly, yearly: yearly),
                    isSelected: selectedProductID == yearly.id,
                    action: { selectedProductID = yearly.id }
                )
            }
            if let monthly {
                PlanRow(
                    title: "Monthly",
                    price: monthly.displayPrice,
                    period: "/ month",
                    detail: nil,
                    badge: nil,
                    isSelected: selectedProductID == monthly.id,
                    action: { selectedProductID = monthly.id }
                )
            }
        }
    }

    private var purchaseButton: some View {
        let selected = storeManager.product(id: selectedProductID)
        return VStack(spacing: 8.scaled) {
            Button(action: {
                if let selected { purchase(selected) }
            }) {
                Text("Continue")
                    .font(.system(size: 18.scaled, weight: .bold))
                    .foregroundColor(.brandPrimary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16.scaled)
                    .background(Color.white)
                    .cornerRadius(14)
            }
            .buttonStyle(.plain)
            .disabled(selected == nil || storeManager.isLoading)

            if let selected {
                Text(billingTerms(for: selected))
                    .font(.system(size: 12.scaled))
                    .foregroundColor(.white.opacity(0.8))
                    .multilineTextAlignment(.center)
            }
        }
    }

    // Real yearly savings vs. paying monthly for 12 months, computed from live
    // prices so the badge always matches the store instead of a hardcoded %.
    private func yearlySavingsBadge(monthly: Product?, yearly: Product) -> String? {
        guard let monthly else { return nil }
        let annual = (monthly.price as NSDecimalNumber).doubleValue * 12
        let yr = (yearly.price as NSDecimalNumber).doubleValue
        guard annual > 0, yr < annual else { return nil }
        let pct = Int((((annual - yr) / annual) * 100).rounded())
        return pct > 0 ? "Save \(pct)%" : nil
    }

    /// Secondary line under the yearly price — only when a trial will apply.
    private func yearlyTrialDetail(_ yearly: Product) -> String? {
        guard trialEligible, let trial = introOfferBadge(for: yearly) else { return nil }
        return "Includes \(trial)"
    }

    /// What the user will be charged, stated plainly under the button.
    private func billingTerms(for product: Product) -> String {
        let isYearly = product.id == StoreManager.yearlySubscriptionID
        let period = isYearly ? "year" : "month"
        if isYearly, trialEligible, let trial = introOfferBadge(for: product) {
            return "\(trial), then \(product.displayPrice) per \(period). Renews automatically until canceled. Cancel anytime in Settings."
        }
        return "\(product.displayPrice) per \(period). Renews automatically until canceled. Cancel anytime in Settings."
    }

    private var restoreAndLegal: some View {
        VStack(spacing: 16) {
            Button(action: {
                Task {
                    await storeManager.restorePurchases()
                    if storeManager.isPro { dismiss() }
                }
            }) {
                Text("Restore Purchases")
                    .font(.system(size: 15))
                    .foregroundColor(.white.opacity(0.85))
            }
            .disabled(storeManager.isLoading)

            HStack(spacing: 12) {
                Link("Privacy", destination: URL(string: "https://okekedev.github.io/MovieMaker/privacy.html")!)
                Text("•").foregroundColor(.white.opacity(0.4))
                Link("Terms", destination: URL(string: "https://okekedev.github.io/MovieMaker/terms.html")!)
                Text("•").foregroundColor(.white.opacity(0.4))
                Link("Support", destination: URL(string: "https://okekedev.github.io/MovieMaker/support.html")!)
            }
            .font(.system(size: 12))
            .foregroundColor(.white.opacity(0.6))
        }
    }

    private var productLoadingState: some View {
        VStack(spacing: 12) {
            if showProductLoadError {
                Text("Unable to load products")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.white)
                Button(action: {
                    showProductLoadError = false
                    Task {
                        await storeManager.loadProducts()
                        try? await Task.sleep(nanoseconds: 3_000_000_000)
                        if storeManager.products.isEmpty { showProductLoadError = true }
                    }
                }) {
                    Text("Retry")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(.brandPrimary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(Color.white)
                        .cornerRadius(12)
                }
            } else {
                ProgressView()
                    .progressViewStyle(CircularProgressViewStyle(tint: .white))
                    .onAppear {
                        Task {
                            try? await Task.sleep(nanoseconds: 5_000_000_000)
                            if storeManager.products.isEmpty { showProductLoadError = true }
                        }
                    }
            }
        }
        .padding(.vertical, 30)
    }

    // MARK: - Helpers

    private func purchase(_ product: Product) {
        Task {
            do {
                let success = try await storeManager.purchase(product)
                if success { dismiss() }
            } catch {
                purchaseErrorMessage = "Unable to complete purchase. Please try again."
                showPurchaseError = true
            }
        }
    }

    /// If the subscription has an introductory offer (free trial), surface it as a badge.
    private func introOfferBadge(for product: Product) -> String? {
        guard let sub = product.subscription, let offer = sub.introductoryOffer else { return nil }
        switch offer.paymentMode {
        case .freeTrial:
            let days = offer.period.value * offer.period.unit.approxDays
            return "\(days)-day free trial"
        default:
            return nil
        }
    }
}

// MARK: - Feature Row (unchanged shape)
struct FeatureRow: View {
    let icon: String
    let title: String
    let description: String

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 22))
                .foregroundColor(.white)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 16, weight: .semibold)).foregroundColor(.white)
                Text(description).font(.system(size: 13)).foregroundColor(.white.opacity(0.85))
            }
            Spacer()
        }
    }
}

// MARK: - Plan row
struct PlanRow: View {
    let title: String
    let price: String
    let period: String
    let detail: String?
    let badge: String?
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12.scaled) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22.scaled))
                    .foregroundColor(isSelected ? .brandSecondary : .gray)
                VStack(alignment: .leading, spacing: 2.scaled) {
                    HStack(spacing: 8.scaled) {
                        Text(title)
                            .font(.system(size: 15.scaled, weight: .semibold))
                            .foregroundColor(.brandPrimary)
                        if let badge {
                            Text(badge)
                                .font(.system(size: 11.scaled, weight: .bold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 8.scaled)
                                .padding(.vertical, 3.scaled)
                                .background(Color.brandSecondary)
                                .cornerRadius(6)
                        }
                    }
                    // The billed amount is the most prominent price on the row.
                    HStack(alignment: .firstTextBaseline, spacing: 4.scaled) {
                        Text(price)
                            .font(.system(size: 24.scaled, weight: .bold))
                            .foregroundColor(.brandPrimary)
                        Text(period)
                            .font(.system(size: 14.scaled))
                            .foregroundColor(.gray)
                    }
                    if let detail {
                        Text(detail)
                            .font(.system(size: 13.scaled))
                            .foregroundColor(.gray)
                    }
                }
                Spacer()
            }
            .padding(14.scaled)
            .background(Color.white)
            .cornerRadius(12)
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(isSelected ? Color.brandSecondary : Color.clear, lineWidth: 3)
            )
        }
        .buttonStyle(.plain)
    }
}

// Gold coin glyph — dollar sign in a gold-gradient circle. Feels like a
// coin, doesn't rely on emoji rendering (which varies by iOS version).
struct GoldCoin: View {
    var size: CGFloat = 24

    var body: some View {
        ZStack {
            // Gold body
            Circle()
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 1.00, green: 0.90, blue: 0.35),
                            Color(red: 0.98, green: 0.72, blue: 0.12),
                            Color(red: 0.80, green: 0.55, blue: 0.05),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            // Darker rim
            Circle()
                .stroke(Color(red: 0.55, green: 0.38, blue: 0.02), lineWidth: max(1, size * 0.045))
            // Subtle inner ring for coin depth
            Circle()
                .stroke(Color(red: 1.0, green: 0.95, blue: 0.55).opacity(0.7), lineWidth: max(0.5, size * 0.03))
                .padding(size * 0.12)
            // Dollar sign
            Image(systemName: "dollarsign")
                .font(.system(size: size * 0.55, weight: .heavy))
                .foregroundStyle(
                    LinearGradient(
                        colors: [Color(red: 0.55, green: 0.38, blue: 0.02),
                                 Color(red: 0.72, green: 0.50, blue: 0.03)],
                        startPoint: .top, endPoint: .bottom
                    )
                )
        }
        .frame(width: size, height: size)
    }
}

// Small helper to turn StoreKit's Product.SubscriptionPeriod.Unit into an
// approximate number of days for trial-length copy.
private extension Product.SubscriptionPeriod.Unit {
    var approxDays: Int {
        switch self {
        case .day:   return 1
        case .week:  return 7
        case .month: return 30
        case .year:  return 365
        @unknown default: return 0
        }
    }
}
