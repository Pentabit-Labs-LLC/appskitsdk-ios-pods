#if ADSKIT_IN_SHARED_FRAMEWORK
import Shared
#else
import AdsKit
#endif
import Foundation

/// Swift-friendly entry point of the SDK. Everything here forwards to `AdsKitIos` (the shared Kotlin engine); use `AdsKitIos.shared` directly
/// for anything not listed. Call everything from the main thread.
///
///     // AppDelegate
///     FirebaseApp.configure()
///     AdsKitSDK.start(host: AdsKitDefaultHost(isDebug: isDebugBuild, firstScreenKey: "1_SPLASH"))
///     AdvertisingIdProvider.requestTrackingAuthorization { AdsKitSDK.gatherConsent() }   // ATT first, then the consent form
public enum AdsKitSDK {
    /// Once, at launch. `mode` = live ads, or Google/MAX test ads.
    public static func start(host: IosAdsHost, mode: AdsMode = .live) {
        AdsKitIos.shared.debugPanelPresenter = { AdsKitDebugPanel.show() }
        // the App Store (StoreKit 2) and the app's delegate for the server (`aks`) paywalls, which the SDK draws itself in Compose
        AdsKitIos.shared.aksPaywallBilling = StoreKitPaywallBilling()
        AdsKitIos.shared.aksPaywallListener = AksPaywallListenerAdapter()
        AdsKitIos.shared.start(host: host, mode: mode)
        GateOverlay.shared.start()
    }

    /// Told about the purchases and the closing of a server (`aks`) paywall, so the app can unlock its features. Held weakly.
    public static weak var aksPaywallDelegate: AksPaywallDelegate?

    /// The SDK shows its own "no internet / ad blocker" banner and blocks touches while the gate is closed. Set false if the app draws its own.
    public static var gateOverlayEnabled: Bool {
        get { GateOverlay.shared.enabled }
        set { GateOverlay.shared.enabled = newValue }
    }

    /// Texts of that banner (localize them here).
    public static var gateTexts: AdsKitGateTexts {
        get { GateOverlay.shared.texts }
        set { GateOverlay.shared.texts = newValue }
    }

    /// The app's placeholder names, sent to the SDK server in DEV mode (`host.aksMode`). Sent exactly as given, so build them in the format the
    /// backend expects, for example `Placeholder.allCases.enumerated().map { "\($0.offset)_\($0.element.rawValue)" }`. Call it before `start`.
    public static func setPlaceholders(_ names: [String]) { AdsKitIos.shared.setPlaceholders(names: names) }

    /// The SDK's developer panel (the iOS god mode): SDK state, why ads fail, the log, host app setup problems and the decrypted config.
    /// Open it from a hidden gesture or a debug menu; do not ship a visible entry to users.
    public static func showDebugPanel() { AdsKitDebugPanel.show() }

    /// Shows the consent form when needed, then lets ad networks start. Call when the first screen is visible.
    public static func gatherConsent() { AdsKitIos.shared.gatherConsent() }
    public static func showPrivacyOptions() { AdsKitIos.shared.showPrivacyOptions() }
    public static var privacyOptionsRequired: Bool { AdsKitIos.shared.privacyOptionsRequired() }

    // MARK: events

    public static func logScreen(_ screenId: Int32, _ name: String) { _ = AdsKitIos.shared.logScreen(screenId: screenId, name: name) }
    public static func logClick(_ screenId: Int32, _ name: String) { _ = AdsKitIos.shared.logClick(screenId: screenId, name: name, type: .button) }
    public static func recordClick() { AdsKitIos.shared.recordClick() }

    // MARK: ads

    /// Warms up the ads for a screen: its native and interstitial.
    public static func preload(_ screenKey: String) { AdsKitIos.shared.preload(screenKey: screenKey) }

    public static func loadInterstitial(_ screenKey: String) { AdsKitIos.shared.loadInterstitial(screenKey: screenKey) { _ in } }

    /// Loads the rewarded ad ahead of time. A show never starts a request, so call this before `showRewarded` (and again after each show).
    public static func loadRewarded(_ screenKey: String) { AdsKitIos.shared.loadRewarded(screenKey: screenKey) { _ in } }

    /// Loads the rewarded ad and tells you when it is ready: `ready` is true when an ad is cached and can be shown now. Show from the closure, and load again after each show.
    public static func loadRewarded(_ screenKey: String, completion: @escaping (_ ready: Bool) -> Void) {
        AdsKitIos.shared.loadRewardedReady(screenKey: screenKey) { ready in completion(ready.boolValue) }
    }

    /// `async` form of the above: `if await AdsKitSDK.loadRewardedReady("5_REWARD") { ... show ... }`.
    public static func loadRewardedReady(_ screenKey: String) async -> Bool {
        await withCheckedContinuation { c in loadRewarded(screenKey, completion: { c.resume(returning: $0) }) }
    }

    /// Shows the interstitial for the screen; `done` runs exactly once whatever happens: continue your navigation there.
    public static func showInterstitial(_ screenKey: String, done: @escaping () -> Void) {
        AdsKitIos.shared.showInterstitial(screenKey: screenKey, onDone: done)
    }

    public static func showInterstitial(_ screenKey: String) async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in showInterstitial(screenKey) { c.resume() } }
    }

    /// Rewarded: `onReward` when the user earned it, otherwise `onFailed`.
    public static func showRewarded(_ screenKey: String, onReward: @escaping () -> Void, onFailed: @escaping () -> Void = {}) {
        AdsKitIos.shared.showRewarded(screenKey: screenKey, onReward: onReward, onFailed: onFailed)
    }

    public static func showRewarded(_ screenKey: String) async -> Bool {
        await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            showRewarded(screenKey, onReward: { c.resume(returning: true) }, onFailed: { c.resume(returning: false) })
        }
    }

    public static func enableAutoAppOpen(coldStart: Bool = true, onResume: Bool = true, minBackgroundSec: Int32 = 0) {
        AdsKitIos.shared.enableAutoAppOpen(policy: IosAppOpenPolicy(coldStart: coldStart, onResume: onResume, minBackgroundSec: minBackgroundSec, coldStartMaxWaitSec: 7, placementKey: nil))
    }

    public static func preloadAppOpen() { AdsKitIos.shared.preloadAppOpen(placementKey: nil) { _ in } }
    public static func showAppOpen(done: @escaping () -> Void = {}) { AdsKitIos.shared.showAppOpen(placementKey: nil) { _ in done() } }
    public static func suppressNextAppOpenOnResume() { AdsKitIos.shared.suppressNextAppOpenOnResume() }

    // MARK: purchases and paywall analytics

    /// A finished purchase: revenue to the attribution partners and the `purchase` / `subscribed` row for the server analytics.
    public static func reportPurchase(
        productId: String, transactionId: String, price: Double, currency: String,
        isSubscription: Bool, environment: String = "unknown", paywallId: String? = nil, placeholder: String? = nil, purchaseToken: String? = nil
    ) {
        AdsKitIos.shared.reportPurchase(
            productId: productId, transactionId: transactionId, value: price, currencyCode: currency,
            isSubscription: isSubscription, receiptId: nil, startDate: nil, endDate: nil,
            environment: environment, paywallId: paywallId, placeholder: placeholder, purchaseToken: purchaseToken
        )
    }

    /// `eventType`: `.impression`, `.click`, `.closed`, `.request`, `.loaded`, `.failedToLoad` (purchases go through `reportPurchase`).
    /// `purchaseToken` and `orderId` (the store order id, sent as `order_id`) belong on purchase events only; a purchase normally goes through `reportPurchase`.
    public static func reportPaywallEvent(paywallId: String, eventType: PaywallEventType, sku: String? = nil, placeholder: String? = nil, purchaseToken: String? = nil, orderId: String? = nil) {
        AdsKitIos.shared.reportPaywallEventAsync(
            paywallId: paywallId, eventType: eventType, sku: sku, currency: nil, price: nil,
            placeholder: placeholder, purchaseEnvironment: nil, purchaseToken: purchaseToken, orderId: orderId
        ) { _ in }
    }

    // MARK: paywalls (the app's own paywalls, picked by the paywall JSON)

    /// Registers the app's paywall under `id`, the JSON's `local_id` of a `type: "local"` paywall (text). `launcher` shows the paywall (present a view controller,
    /// or set state a SwiftUI root observes) and reports through the handle: `shown()`, `cta(...)`, `purchased(...)`, `closed()`.
    /// Call `closed()` on every way out of the paywall: it starts the gap before the next automatic paywall.
    public static func registerPaywall(id: String, launcher: @escaping (PaywallHandle) -> Void) {
        AdsKitIos.shared.registerPaywall(id: id) { launcher(PaywallHandle($0)) }
    }

    /// Same with a numeric `local_id`.
    public static func registerPaywall(id: Int, launcher: @escaping (PaywallHandle) -> Void) {
        registerPaywall(id: String(id), launcher: launcher)
    }

    /// Used when a local paywall has no `local_id`, or one with no launcher of its own (not when a check fails).
    public static func registerDefaultPaywall(launcher: @escaping (PaywallHandle) -> Void) {
        AdsKitIos.shared.registerDefaultPaywall { launcher(PaywallHandle($0)) }
    }

    /// Call when a screen that may show a paywall opens, before `showPaywall`. A local paywall has nothing to load, so this reports the `request` and `loaded` (or `failed_to_load`) paywall events. Returns true when `loaded` was reported.
    @discardableResult
    public static func loadPaywall(screenKey: String) -> Bool {
        AdsKitIos.shared.loadPaywall(screenKey: screenKey)
    }

    /// Same, and `onResult` gets the outcome: a server (`aks`) paywall downloads its design, so it answers when the request ends (main thread), or at once when this launch already has it.
    @discardableResult
    public static func loadPaywall(screenKey: String, onResult: @escaping (PaywallLoadResult) -> Void) -> Bool {
        AdsKitIos.shared.loadPaywall(screenKey: screenKey, onResult: onResult)
    }

    /// An automatic paywall. Shows nothing, and calls `onFailedToShow` with the reason, unless every check passes. Returns true when the launcher was called.
    @discardableResult
    public static func showPaywall(screenKey: String, onFailedToShow: @escaping (String) -> Void = { _ in }) -> Bool {
        AdsKitIos.shared.showPaywall(screenKey: screenKey, onFailedToShow: onFailedToShow)
    }

    /// A button tap that asks for a paywall: like `showPaywall` but the gap between paywalls does not apply.
    @discardableResult
    public static func showPaywallWithoutDelay(screenKey: String, onFailedToShow: @escaping (String) -> Void = { _ in }) -> Bool {
        AdsKitIos.shared.showPaywallWithoutDelay(screenKey: screenKey, onFailedToShow: onFailedToShow)
    }

    // MARK: status

    public static var privacyPolicyUrl: String? { AdsKitIos.shared.getPrivacyPolicyUrl() }
    public static var termsOfUseUrl: String? { AdsKitIos.shared.getTermsOfUseUrl() }

    /// nil when ads can run, "no_internet" while the device is offline and the config asks for the check.
    public static var gateBlockReason: String? { AdsKitIos.shared.gateBlockReason() }
}

/// Handed to the launcher of a paywall. It already knows which paywall (`paywallId` for choosing your screen, `reportingId` for events) and which screen asked.
public final class PaywallHandle {
    private let session: PaywallSession
    init(_ session: PaywallSession) { self.session = session }

    /// The JSON's `local_id` for a local paywall (what you use to choose your screen), otherwise the `paywall_id`.
    public var paywallId: String { session.paywallId }
    /// The JSON's `paywall_id`: what every paywall event is reported under.
    public var reportingId: Int { Int(session.reportingId) }
    public var screenKey: String { session.screenKey }
    /// True when no launcher is registered under `paywallId` and the default paywall was launched instead.
    public var usedDefault: Bool { session.usedDefault }

    /// The paywall is on screen (impression). Counts once.
    public func shown() { session.shown() }

    /// The buy button was tapped, before the store sheet opens (click).
    public func cta(sku: String? = nil, price: Double? = nil, currency: String? = nil) {
        session.cta(sku: sku, price: price.map { KotlinDouble(value: $0) }, currency: currency)
    }

    /// The store confirmed a purchase: sends the revenue to the attribution partners and the subscribed / purchase event. Use the live store price.
    /// `environment`: "production", "sandbox", "xcode", "test" or "unknown".
    public func purchased(productId: String, transactionId: String, value: Double, currency: String, isSubscription: Bool = true,
                          environment: String = "unknown", receiptId: String? = nil, startDate: String? = nil, endDate: String? = nil, purchaseToken: String? = nil) {
        session.purchased(productId: productId, transactionId: transactionId, value: value, currency: currency, isSubscription: isSubscription,
                          environment: environment, receiptId: receiptId, startDate: startDate, endDate: endDate, purchaseToken: purchaseToken)
    }

    /// The paywall was dismissed, whatever the reason (closed). Counts once; starts the gap before the next automatic paywall.
    public func closed() { session.closed() }
}
