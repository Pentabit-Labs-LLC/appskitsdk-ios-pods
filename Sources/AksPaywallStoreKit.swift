#if ADSKIT_IN_SHARED_FRAMEWORK
import Shared
#else
import AdsKit
#endif
import Foundation
import StoreKit

/// Told what happens inside a server (`aks`) paywall, so the app can unlock its features: the purchase is made by the SDK (StoreKit 2),
/// so nothing else in the app hears about it. Set `AdsKitSDK.aksPaywallDelegate`. Called on the main thread.
///
/// An Ask to Buy purchase that a parent approves later arrives through StoreKit's `Transaction.updates`, which the app should observe itself.
public protocol AksPaywallDelegate: AnyObject {
    /// The App Store confirmed a purchase made in the paywall.
    func onPurchased(paywallId: Int, productId: String, transactionId: String, isSubscription: Bool)
    /// The purchase failed or was cancelled; the paywall stays open.
    func onPurchaseFailed(paywallId: Int, reason: String)
    /// The App Store accepted the purchase but it is not approved yet (Ask to Buy). Nothing is unlocked.
    func onPurchasePending(paywallId: Int, productId: String)
    /// The paywall was dismissed. `purchased` is true when a purchase happened while it was open.
    func onClosed(paywallId: Int, purchased: Bool)
}

public extension AksPaywallDelegate {
    func onPurchaseFailed(paywallId: Int, reason: String) {}
    func onPurchasePending(paywallId: Int, productId: String) {}
    func onClosed(paywallId: Int, purchased: Bool) {}
}

/// Forwards the Kotlin listener calls to the app's `AdsKitSDK.aksPaywallDelegate`.
final class AksPaywallListenerAdapter: NSObject, IosAksPaywallListener {
    func onPurchased(paywallId: Int32, productId: String, transactionId: String, isSubscription: Bool) {
        AdsKitSDK.aksPaywallDelegate?.onPurchased(paywallId: Int(paywallId), productId: productId, transactionId: transactionId, isSubscription: isSubscription)
    }
    func onPurchaseFailed(paywallId: Int32, reason: String) {
        AdsKitSDK.aksPaywallDelegate?.onPurchaseFailed(paywallId: Int(paywallId), reason: reason)
    }
    func onPurchasePending(paywallId: Int32, productId: String) {
        AdsKitSDK.aksPaywallDelegate?.onPurchasePending(paywallId: Int(paywallId), productId: productId)
    }
    func onClosed(paywallId: Int32, purchased: Bool) {
        AdsKitSDK.aksPaywallDelegate?.onClosed(paywallId: Int(paywallId), purchased: purchased)
    }
}

private actor ProductCache {
    private var items: [String: Product] = [:]
    func store(_ products: [Product]) { for p in products { items[p.id] = p } }
    func product(_ id: String) -> Product? { items[id] }
}

/// The App Store behind a server paywall, with StoreKit 2: the prices, the introductory offer the user can still get, what the user owns, and the purchase.
final class StoreKitPaywallBilling: NSObject, IosPaywallBilling {
    private let cache = ProductCache()

    func loadProducts(productIds: [String], onResult: @escaping (IosPaywallProducts) -> Void) {
        Task {
            var described: [IosPaywallProduct] = []
            do {
                let found = try await Product.products(for: productIds)
                await cache.store(found)
                for p in found { described.append(await Self.describe(p)) }
            } catch {
                NSLog("[AdsKit] The paywall products could not be loaded: \(error.localizedDescription)")
            }
            var owned: [String] = []
            for await entitlement in Transaction.currentEntitlements {
                if case .verified(let t) = entitlement, t.revocationDate == nil { owned.append(t.productID) }
            }
            onResult(IosPaywallProducts(products: described, ownedProductIds: owned))
        }
    }

    func purchase(productId: String, onResult: @escaping (IosPaywallPurchase) -> Void) {
        Task {
            onResult(await self.run(productId))
        }
    }

    private func run(_ productId: String) async -> IosPaywallPurchase {
        func outcome(_ kind: String, _ transactionId: String = "", _ environment: String = "", _ message: String = "") -> IosPaywallPurchase {
            IosPaywallPurchase(kind: kind, productId: productId, transactionId: transactionId, environment: environment, message: message)
        }
        do {
            var product = await cache.product(productId)
            if product == nil {
                product = try await Product.products(for: [productId]).first
                if let p = product { await cache.store([p]) }
            }
            guard let product else { return outcome("failed", "", "", "the App Store has no product \(productId)") }
            switch try await product.purchase() {
            case .success(let verification):
                switch verification {
                case .verified(let transaction):
                    await transaction.finish()
                    return outcome("success", String(transaction.id), Self.environmentName(transaction))
                case .unverified(_, let error):
                    return outcome("failed", "", "", "the purchase could not be verified: \(error.localizedDescription)")
                }
            case .pending:
                return outcome("pending")
            case .userCancelled:
                return outcome("cancelled", "", "", "cancelled")
            @unknown default:
                return outcome("failed", "", "", "unknown purchase result")
            }
        } catch {
            return outcome("failed", "", "", error.localizedDescription)
        }
    }

    private static func environmentName(_ t: Transaction) -> String {
        if #available(iOS 16.0, *) {
            if t.environment == .production { return "production" }
            if t.environment == .sandbox { return "sandbox" }
            return "xcode"
        }
        return ""
    }

    private static func describe(_ p: Product) async -> IosPaywallProduct {
        var mode: String? = nil
        var unit: String? = nil
        var value = 0, count = 0
        var introDisplay: String? = nil
        var introAmount = 0.0
        if let sub = p.subscription, let offer = sub.introductoryOffer, await sub.isEligibleForIntroOffer {
            if offer.paymentMode == .freeTrial { mode = "free_trial" }
            else if offer.paymentMode == .payAsYouGo { mode = "pay_as_you_go" }
            else if offer.paymentMode == .payUpFront { mode = "pay_up_front" }
            if offer.period.unit == .day { unit = "day" }
            else if offer.period.unit == .week { unit = "week" }
            else if offer.period.unit == .month { unit = "month" }
            else if offer.period.unit == .year { unit = "year" }
            value = offer.period.value
            count = offer.periodCount
            introDisplay = offer.displayPrice
            introAmount = NSDecimalNumber(decimal: offer.price).doubleValue
        }
        return IosPaywallProduct(
            productId: p.id,
            displayPrice: p.displayPrice,
            price: NSDecimalNumber(decimal: p.price).doubleValue,
            currency: p.priceFormatStyle.currencyCode,
            isSubscription: p.subscription != nil,
            introMode: mode,
            introPeriodUnit: unit,
            introPeriodValue: Int32(value),
            introPeriodCount: Int32(count),
            introDisplayPrice: introDisplay,
            introPrice: introAmount
        )
    }
}
