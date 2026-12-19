#if canImport(PentabitAds)
// This file imports ONLY the Pentabit modules (never AdsKit or Google Mobile Ads): the three libraries export Kotlin/Native types with the
// same names (PlatformContext, AdError, NativeAd, AdFormat ...), so mixing them in one file does not compile. Everything here is plain Swift
// types; `PentabitNetwork.swift` (which imports AdsKit) adapts them to `IosAdNetwork`.
import Foundation
import UIKit
import PentabitAds
import PentabitAdsVideo
#if canImport(PentabitAnalytics)
import PentabitAnalytics
#endif

/// A Pentabit load / show error as plain strings.
struct PentabitIssue {
    let code: String
    let message: String
    init(_ error: AdError) {
        code = String(describing: error.code)
        message = error.message ?? ""
    }
}

/// Tri-state used for consent so callers need no Pentabit type: 0 = false, 1 = true, 2 = unknown.
enum PentabitBackend {
    private static var started = false

    static func start(appKey: String, childDirected: Bool, debug: Bool) {
        guard !started else { return }
        started = true
        PentabitAdsVideo.shared.install() // required before initialize: most interstitial / rewarded ads are video
        PentabitAds.shared.initialize(
            context: PlatformContext(),
            options: PentabitAdsOptions(appKey: appKey, audience: childDirected ? .childDirected : .general, debug: debug)
        )
    }

    private static func tri(_ v: Int) -> TriState { v == 1 ? .true_ : (v == 0 ? .false_ : .unknown) }

    static func setConsent(personalized: Int, gdprApplies: Int, tcf: String?, usOptOut: Bool, underAge: Int) {
        PentabitAds.shared.setConsent(signals: ConsentSignals(
            personalizedAdsAllowed: tri(personalized), gdprApplies: tri(gdprApplies), tcfString: tcf,
            usPrivacyOptOut: usOptOut, isUnderAgeOfConsent: tri(underAge)))
    }

    // MARK: full-screen

    /// 0 = interstitial, 1 = rewarded, 2 = app open.
    static func loadFullScreen(kind: Int, placementId: String, onLoaded: @escaping (PentabitFullAd) -> Void, onFailed: @escaping (PentabitIssue) -> Void) {
        let listener = LoadEvents()
        let holder = PentabitFullAd()
        listener.loaded = { onLoaded(holder) }
        listener.failed = { onFailed(PentabitIssue($0)) }
        holder.keep(listener)
        switch kind {
        case 1:
            let ad = PentabitAds.shared.rewarded(placementId: placementId)
            holder.isReadyFn = { ad.isReady }
            holder.showFn = { host, events in ad.show(host: host, listener: events) }
            ad.load(listener: listener)
        case 2:
            let ad = PentabitAds.shared.appOpen(placementId: placementId)
            holder.isReadyFn = { ad.isReady }
            holder.showFn = { host, events in ad.show(host: host, listener: events) }
            ad.load(listener: listener)
        default:
            let ad = PentabitAds.shared.interstitial(placementId: placementId)
            holder.isReadyFn = { ad.isReady }
            holder.showFn = { host, events in ad.show(host: host, listener: events) }
            ad.load(listener: listener)
        }
    }

    // MARK: banner

    /// `size`: 0 = 320x50, 1 = 320x100, 2 = 300x250.
    static func makeBanner(size: Int, placementId: String, events: PentabitViewEvents, onLoaded: @escaping () -> Void, onFailed: @escaping (PentabitIssue) -> Void) -> UIView {
        let dims: CGSize = size == 2 ? CGSize(width: 300, height: 250) : (size == 1 ? CGSize(width: 320, height: 100) : CGSize(width: 320, height: 50))
        let banner = PentabitBannerView(frame: CGRect(origin: .zero, size: dims))
        banner.adSize = size == 2 ? .mediumRectangle : (size == 1 ? .largeBanner : .banner)
        let listener = BannerEvents()
        listener.loadedFn = onLoaded
        listener.failedFn = { onFailed(PentabitIssue($0)) }
        listener.events = events
        objc_setAssociatedObject(banner, &AssociatedKeys.listener, listener, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        banner.load(placementId: placementId, listener: listener)
        return banner
    }

    static func destroyBanner(_ view: UIView) { (view as? PentabitBannerView)?.destroy() }

    // MARK: native / icon

    static func loadNative(icon: Bool, placementId: String, onLoaded: @escaping (PentabitNativeData) -> Void, onFailed: @escaping (PentabitIssue) -> Void) {
        let listener = NativeLoad()
        listener.loadedFn = { onLoaded(PentabitNativeData($0, keep: listener)) }
        listener.failedFn = { onFailed(PentabitIssue($0)) }
        if icon { PentabitAds.shared.iconAds(placementId: placementId).load(listener: listener) }
        else { PentabitAds.shared.nativeAds(placementId: placementId).load(listener: listener) }
    }

    // MARK: analytics (the actions only the app knows; installs and retention are reported by the library itself)

    static func trackPurchase(revenue: Double, currency: String, productId: String) {
        #if canImport(PentabitAnalytics)
        PentabitAnalytics.shared.trackPurchase(revenue: revenue, currency: currency, productId: productId)
        #endif
    }
    static func trackSubscribe(revenue: Double, currency: String, productId: String) {
        #if canImport(PentabitAnalytics)
        PentabitAnalytics.shared.trackSubscribe(revenue: revenue, currency: currency, productId: productId)
        #endif
    }
    static func trackRegistration(method: String?) {
        #if canImport(PentabitAnalytics)
        PentabitAnalytics.shared.trackRegistration(method: method)
        #endif
    }
    static func trackLevelReached(_ level: Int) {
        #if canImport(PentabitAnalytics)
        PentabitAnalytics.shared.trackLevelReached(level: Int32(level))
        #endif
    }
    static func trackTutorialComplete() {
        #if canImport(PentabitAnalytics)
        PentabitAnalytics.shared.trackTutorialComplete()
        #endif
    }
}

private enum AssociatedKeys { static var listener = 0 }

/// Reads Pentabit's `AdSource` without depending on how the framework spells the case (`CROSS_PROMOTION`, `crossPromotion`...).
enum PentabitAdSource {
    static func isCrossPromotion(_ source: Any) -> Bool {
        String(describing: source).lowercased().replacingOccurrences(of: "_", with: "") == "crosspromotion"
    }
}

/// What a banner / native view reports back, as closures.
final class PentabitViewEvents {
    var impression: () -> Void = {}
    /// micros, currency code, and whether Pentabit says this ad was served as cross promotion (`AdValue.source`).
    var paid: (Int64, String, Bool) -> Void = { _, _, _ in }
    var clicked: () -> Void = {}
}

// MARK: - full-screen holder

final class PentabitFullAd {
    fileprivate var isReadyFn: () -> Bool = { false }
    fileprivate var showFn: (UIViewController, AdShowListener) -> Void = { _, _ in }
    private var keepAlive: [AnyObject] = []
    fileprivate func keep(_ o: AnyObject) { keepAlive.append(o) }

    var isReady: Bool { isReadyFn() }

    /// All callbacks arrive on the main thread. `onClosed` is called once, for a normal close and for a failed show alike (`failed` tells which).
    func show(host: UIViewController, events: PentabitViewEvents, onReward: @escaping () -> Void, onClosed: @escaping (_ failed: PentabitIssue?) -> Void) {
        let l = ShowEvents()
        l.events = events
        l.reward = onReward
        l.closed = { issue in onClosed(issue) }
        keep(l)
        showFn(host, l)
    }
}

private final class LoadEvents: AdLoadListener {
    var loaded: () -> Void = {}
    var failed: (AdError) -> Void = { _ in }
    override func onLoaded() { loaded() }
    override func onLoadFailed(error: AdError) { failed(error) }
}

private final class ShowEvents: AdShowListener {
    var events = PentabitViewEvents()
    var reward: () -> Void = {}
    var closed: (PentabitIssue?) -> Void = { _ in }
    private var done = false
    private func finish(_ issue: PentabitIssue?) { if !done { done = true; closed(issue) } }
    override func onShown() {}
    override func onClicked() { events.clicked() }
    override func onClosed() { finish(nil) }
    override func onShowFailed(error: AdError) { finish(PentabitIssue(error)) }
    override func onRewardEarned(reward item: RewardItem) { reward() }
    override func onAdImpression() { events.impression() }
    override func onAdPaid(value: AdValue) { events.paid(Int64(value.valueMicros), value.currencyCode, PentabitAdSource.isCrossPromotion(value.source)) }
}

private final class BannerEvents: BannerListener {
    var loadedFn: () -> Void = {}
    var failedFn: (AdError) -> Void = { _ in }
    var events = PentabitViewEvents()
    override func onLoaded() { loadedFn() }
    override func onLoadFailed(error: AdError) { failedFn(error) }
    override func onShown() {}
    override func onClicked() { events.clicked() }
    override func onAdImpression() { events.impression() }
    override func onAdPaid(value: AdValue) { events.paid(Int64(value.valueMicros), value.currencyCode, PentabitAdSource.isCrossPromotion(value.source)) }
}

// MARK: - native

private final class NativeLoad: NativeAdListener {
    var loadedFn: (NativeAd) -> Void = { _ in }
    var failedFn: (AdError) -> Void = { _ in }
    override func onLoaded(ad: NativeAd) { loadedFn(ad) }
    override func onLoadFailed(error: AdError) { failedFn(error) }
}

private final class NativeEvents: NativeAdEventListener {
    let events: PentabitViewEvents
    init(_ events: PentabitViewEvents) { self.events = events; super.init() }
    override func onAdImpression() { events.impression() }
    override func onAdPaid(value: AdValue) { events.paid(Int64(value.valueMicros), value.currencyCode, PentabitAdSource.isCrossPromotion(value.source)) }
    override func onClicked() { events.clicked() }
}

/// A loaded Pentabit native / icon ad as plain data plus the three calls the app must make (impression, click, privacy policy).
final class PentabitNativeData {
    private let ad: NativeAd
    private var listener: NativeEvents?
    private let keepAlive: AnyObject
    let title: String
    let body: String
    let callToAction: String
    let sponsoredLabel: String
    let iconPath: String?
    let imagePath: String?

    fileprivate init(_ ad: NativeAd, keep: AnyObject) {
        self.ad = ad
        self.keepAlive = keep
        title = ad.title ?? ""
        body = ad.body ?? ""
        callToAction = ad.callToAction ?? ""
        sponsoredLabel = ad.sponsoredLabel
        iconPath = ad.iconPath
        imagePath = ad.imagePath
    }

    /// Must be called before [recordImpression] (the library takes the listener at that moment).
    func setEvents(_ events: PentabitViewEvents) {
        let l = NativeEvents(events)
        listener = l
        ad.setEventListener(listener: l)
    }
    func recordImpression() { ad.recordImpression() }
    func recordClick() { _ = ad.recordClick() }
    func openPrivacyPolicy() { _ = ad.openPrivacyPolicy() }
    func destroy() { ad.destroy() }
}
#endif
