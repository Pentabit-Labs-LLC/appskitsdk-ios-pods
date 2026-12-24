#if ADSKIT_IN_SHARED_FRAMEWORK
import Shared
#else
import AdsKit
#endif
import GoogleMobileAds
import UIKit

/// Google Mobile Ads (AdMob) as an `IosAdNetwork`. Written against Google Mobile Ads SDK 12.x; if a method name differs in your version
/// (Google renamed several in 11 -> 12), the compiler points at the exact line.
public final class AdMobNetwork: NSObject, IosAdNetwork {
    public let network = "admob"
    public private(set) var isReady = false
    private var consentAllowsRequests = false
    private var started = false
    private var paid: ((AdFormat, String, String?, KotlinDouble, String, String?) -> Void)?

    public override init() { super.init() }

    // MARK: IosAdNetwork

    public func setPaidListener(listener: @escaping (AdFormat, String, String?, KotlinDouble, String, String?) -> Void) {
        paid = listener
    }

    public func start(idOrKey: String, childDirected: Bool, testDeviceIds: [String], onStarted: @escaping () -> Void, onFailed: @escaping (String) -> Void) {
        Presenter.onMain { [self] in
            if started { return }
            started = true
            // The AdMob app id itself is read from Info.plist (GADApplicationIdentifier); the id from the remote config is only checked for presence.
            if Bundle.main.object(forInfoDictionaryKey: "GADApplicationIdentifier") == nil {
                started = false
                onFailed("GADApplicationIdentifier is missing in Info.plist")
                return
            }
            if childDirected {
                MobileAds.shared.requestConfiguration.tagForChildDirectedTreatment = true
            }
            MobileAds.shared.start { [self] _ in
                isReady = true
                onStarted()
            }
        }
    }

    public func setConsentAllowsRequests(allowed: Bool) { consentAllowsRequests = allowed }

    public func requestUnitId(request: AdRequest, useTestUnit: Bool) -> String {
        useTestUnit ? AdMobNetwork.testUnit(for: request.format) : request.adId
    }

    public func load(request: AdRequest, useTestUnit: Bool, onLoaded: @escaping (IosAdHandle) -> Void, onFailed: @escaping (String, String?, String?) -> Void) {
        Presenter.onMain { [self] in
            guard isReady && consentAllowsRequests else {
                onFailed("AdMob is not ready", "NOT_READY", nil)
                return
            }
            let unit = requestUnitId(request: request, useTestUnit: useTestUnit)
            let logicalId = request.adId
            let fail: (Error?) -> Void = { error in
                let ns = error as NSError?
                onFailed(AdMobNetwork.reason(for: ns), ns.map { String($0.code) }, ns?.localizedDescription)
            }
            switch request.format {
            case .interstitial:
                InterstitialAd.load(with: unit, request: Request()) { [self] ad, error in
                    guard let ad else { fail(error); return }
                    onLoaded(FullScreenHandle(ad: ad, adId: logicalId, format: .interstitial, paid: paid))
                }
            case .rewarded:
                RewardedAd.load(with: unit, request: Request()) { [self] ad, error in
                    guard let ad else { fail(error); return }
                    onLoaded(FullScreenHandle(ad: ad, adId: logicalId, format: .rewarded, paid: paid))
                }
            case .appOpen:
                AppOpenAd.load(with: unit, request: Request()) { [self] ad, error in
                    guard let ad else { fail(error); return }
                    onLoaded(FullScreenHandle(ad: ad, adId: logicalId, format: .appOpen, paid: paid))
                }
            case .native:
                let loader = NativeLoadHandle(unit: unit, logicalId: logicalId, paid: paid, onLoaded: onLoaded, onFailed: fail)
                pending[ObjectIdentifier(loader)] = loader
                loader.onDone = { [weak self] in self?.pending.removeValue(forKey: ObjectIdentifier(loader)) }
                loader.start()
            case .banner:
                let banner = BannerHandle(unit: unit, logicalId: logicalId, type: request.bannerType, paid: paid, onLoaded: onLoaded, onFailed: fail)
                pending[ObjectIdentifier(banner)] = banner
                banner.onDone = { [weak self] in self?.pending.removeValue(forKey: ObjectIdentifier(banner)) }
                pendingBanners[request.adId + "|" + String(describing: request.bannerType)] = banner
                banner.start()
            default:
                onFailed("Unsupported ad format", "UNSUPPORTED", nil)
            }
        }
    }

    public func abandonLoad(request: AdRequest) {
        Presenter.onMain { [self] in
            let key = request.adId + "|" + String(describing: request.bannerType)
            pendingBanners.removeValue(forKey: key)?.abandon()
        }
    }

    private var pending: [ObjectIdentifier: AnyObject] = [:]
    private var pendingBanners: [String: BannerHandle] = [:]

    // MARK: helpers

    static func testUnit(for format: AdFormat) -> String {
        switch format {
        case .interstitial: return "ca-app-pub-3940256099942544/4411468910"
        case .rewarded: return "ca-app-pub-3940256099942544/1712485313"
        case .appOpen: return "ca-app-pub-3940256099942544/5575463023"
        case .banner: return "ca-app-pub-3940256099942544/2435281174"
        default: return "ca-app-pub-3940256099942544/3986624511" // native advanced
        }
    }

    /// GADErrorCode values on iOS (they differ from Android's).
    static func reason(for error: NSError?) -> String {
        guard let error else { return "The ad request failed" }
        switch error.code {
        case 0: return "Invalid ad request"
        case 1: return "No ad available"
        case 2: return "Network error"
        case 3: return "Ad server error"
        case 5: return "The ad request timed out"
        case 8: return "The app is not allowed to request ads (check the app id / app-ads.txt)"
        case 9: return "Internal ad SDK error"
        default: return "The ad request failed"
        }
    }

    static func report(_ paid: ((AdFormat, String, String?, KotlinDouble, String, String?) -> Void)?, format: AdFormat, adId: String, source: String?, value: AdValue) {
        paid?(format, adId, source, KotlinDouble(double: value.value.doubleValue), value.currencyCode, String(describing: value.precision.rawValue))
    }
}

// MARK: - full-screen

private final class FullScreenHandle: NSObject, IosAdHandle, FullScreenContentDelegate {
    let adId: String
    let format: AdFormat
    var sourceName: String? { responseSource }
    let view: Any? = nil
    private let ad: FullScreenPresentingAd
    private var responseSource: String?
    private var impression: (() -> Void)?
    private var click: (() -> Void)?
    private var onDone: ((KotlinBoolean, KotlinBoolean, KotlinBoolean) -> Void)?
    private var rewardEarned = false
    private var presented = false

    init(ad: FullScreenPresentingAd, adId: String, format: AdFormat, paid: ((AdFormat, String, String?, KotlinDouble, String, String?) -> Void)?) {
        self.ad = ad
        self.adId = adId
        self.format = format
        super.init()
        ad.fullScreenContentDelegate = self
        let report: (AdValue) -> Void = { [weak self] value in
            guard let self else { return }
            AdMobNetwork.report(paid, format: format, adId: adId, source: self.responseSource, value: value)
        }
        switch ad {
        case let a as InterstitialAd:
            responseSource = a.responseInfo.loadedAdNetworkResponseInfo?.adSourceName
            a.paidEventHandler = report
        case let a as RewardedAd:
            responseSource = a.responseInfo.loadedAdNetworkResponseInfo?.adSourceName
            a.paidEventHandler = report
        case let a as AppOpenAd:
            responseSource = a.responseInfo.loadedAdNetworkResponseInfo?.adSourceName
            a.paidEventHandler = report
        default: break
        }
    }

    func setListeners(onImpression: @escaping () -> Void, onClick: @escaping () -> Void) {
        impression = onImpression
        click = onClick
    }

    func show(onDone: @escaping (KotlinBoolean, KotlinBoolean, KotlinBoolean) -> Void) {
        Presenter.onMain { [self] in
            self.onDone = onDone
            guard let vc = Presenter.topViewController() else { finish(shown: false, retryable: false); return }
            switch ad {
            case let a as InterstitialAd: a.present(from: vc)
            case let a as AppOpenAd: a.present(from: vc)
            case let a as RewardedAd: a.present(from: vc) { [weak self] in self?.rewardEarned = true }
            default: finish(shown: false, retryable: false)
            }
        }
    }

    func destroy() {}

    private func finish(shown: Bool, retryable: Bool) {
        guard let done = onDone else { return }
        onDone = nil
        done(.of(shown), .of(rewardEarned), .of(retryable))
    }

    // FullScreenContentDelegate
    func adWillPresentFullScreenContent(_ ad: FullScreenPresentingAd) { presented = true }
    func adDidRecordImpression(_ ad: FullScreenPresentingAd) { impression?() }
    func adDidRecordClick(_ ad: FullScreenPresentingAd) { click?() }
    func ad(_ ad: FullScreenPresentingAd, didFailToPresentFullScreenContentWithError error: Error) { finish(shown: false, retryable: !presented) }
    func adDidDismissFullScreenContent(_ ad: FullScreenPresentingAd) { finish(shown: true, retryable: false) }
}

// MARK: - native

private final class NativeLoadHandle: NSObject, AdLoaderDelegate, NativeAdLoaderDelegate {
    private let unit: String
    private let logicalId: String
    private let paid: ((AdFormat, String, String?, KotlinDouble, String, String?) -> Void)?
    private let onLoaded: (IosAdHandle) -> Void
    private let onFailed: (Error?) -> Void
    private var loader: AdLoader?
    var onDone: (() -> Void)?

    init(unit: String, logicalId: String, paid: ((AdFormat, String, String?, KotlinDouble, String, String?) -> Void)?, onLoaded: @escaping (IosAdHandle) -> Void, onFailed: @escaping (Error?) -> Void) {
        self.unit = unit; self.logicalId = logicalId; self.paid = paid; self.onLoaded = onLoaded; self.onFailed = onFailed
        super.init()
    }

    func start() {
        let l = AdLoader(adUnitID: unit, rootViewController: Presenter.topViewController(), adTypes: [.native], options: nil)
        l.delegate = self
        loader = l
        l.load(Request())
    }

    func adLoader(_ adLoader: AdLoader, didReceive nativeAd: NativeAd) {
        onLoaded(NativeHandle(nativeAd: nativeAd, adId: logicalId, paid: paid))
        onDone?()
    }

    func adLoader(_ adLoader: AdLoader, didFailToReceiveAdWithError error: Error) {
        onFailed(error)
        onDone?()
    }
}

/// A loaded native ad. `view` is a ready-to-use `NativeAdView` (headline, body, icon, media, call to action).
final class NativeHandle: NSObject, IosAdHandle, NativeAdDelegate {
    let adId: String
    let sourceName: String?
    let nativeAd: NativeAd
    private var impression: (() -> Void)?
    private var click: (() -> Void)?
    private lazy var templateView: NativeAdTemplateView = NativeAdTemplateView(nativeAd: nativeAd)
    /// The app's own layout (see `AdsKitNativeLayouts`), when it registered one; it replaces the SDK template.
    private(set) var customView: NativeAdView?
    var view: Any? { customView ?? templateView }

    func useCustomView(_ view: NativeAdView) { customView = view }

    init(nativeAd: NativeAd, adId: String, paid: ((AdFormat, String, String?, KotlinDouble, String, String?) -> Void)?) {
        self.nativeAd = nativeAd
        self.adId = adId
        self.sourceName = nativeAd.responseInfo.loadedAdNetworkResponseInfo?.adSourceName
        super.init()
        nativeAd.delegate = self
        let source = sourceName
        nativeAd.paidEventHandler = { value in AdMobNetwork.report(paid, format: .native, adId: adId, source: source, value: value) }
    }

    func setListeners(onImpression: @escaping () -> Void, onClick: @escaping () -> Void) { impression = onImpression; click = onClick }
    func show(onDone: @escaping (KotlinBoolean, KotlinBoolean, KotlinBoolean) -> Void) { onDone(.of(false), .of(false), .of(false)) }
    func destroy() { (view as? UIView)?.removeFromSuperview() }

    func nativeAdDidRecordImpression(_ nativeAd: NativeAd) { impression?() }
    func nativeAdDidRecordClick(_ nativeAd: NativeAd) { click?() }
}

// MARK: - banner

private final class BannerHandle: NSObject, IosAdHandle, IosRefreshable, BannerViewDelegate {
    let adId: String
    var sourceName: String? { banner.responseInfo?.loadedAdNetworkResponseInfo?.adSourceName }
    var view: Any? { banner }
    private let unit: String
    private let paid: ((AdFormat, String, String?, KotlinDouble, String, String?) -> Void)?
    private let onLoaded: (IosAdHandle) -> Void
    private let onFailed: (Error?) -> Void
    private let banner: BannerView
    private var impression: (() -> Void)?
    private var click: (() -> Void)?
    private var abandoned = false
    /// True once the first ad was handed to the SDK. AdMob then refreshes the view by itself: the same delegate callbacks come again.
    private var delivered = false
    private var refresh: ((String?, String?, String?) -> Void)?
    var onDone: (() -> Void)?

    init(unit: String, logicalId: String, type: BannerType?, paid: ((AdFormat, String, String?, KotlinDouble, String, String?) -> Void)?, onLoaded: @escaping (IosAdHandle) -> Void, onFailed: @escaping (Error?) -> Void) {
        self.unit = unit; self.adId = logicalId; self.paid = paid; self.onLoaded = onLoaded; self.onFailed = onFailed
        let width = UIScreen.main.bounds.width
        let size: AdSize
        switch type {
        case .some(.largeBanner): size = AdSizeLargeBanner
        case .some(.mediumRectangularBanner): size = AdSizeMediumRectangle
        case .some(.banner): size = AdSizeBanner
        default: size = currentOrientationAnchoredAdaptiveBanner(width: width)
        }
        banner = BannerView(adSize: size)
        super.init()
        banner.adUnitID = unit
        banner.rootViewController = Presenter.topViewController()
        banner.delegate = self
        banner.paidEventHandler = { [weak self] value in
            guard let self else { return }
            AdMobNetwork.report(paid, format: .banner, adId: logicalId, source: self.sourceName, value: value)
        }
    }

    func start() { banner.load(Request()) }
    func abandon() { abandoned = true; banner.delegate = nil }
    func setListeners(onImpression: @escaping () -> Void, onClick: @escaping () -> Void) { impression = onImpression; click = onClick }
    func show(onDone: @escaping (KotlinBoolean, KotlinBoolean, KotlinBoolean) -> Void) { onDone(.of(false), .of(false), .of(false)) }
    func destroy() { banner.delegate = nil; banner.removeFromSuperview() }

    /// reason == nil: a new ad arrived in the view; otherwise the refresh request failed (reason, code, detail).
    func setRefreshListener(onRefresh: @escaping (String?, String?, String?) -> Void) { refresh = onRefresh }

    func bannerViewDidReceiveAd(_ bannerView: BannerView) {
        if abandoned { destroy(); onDone?(); return }
        // A refresh: the view stays where it is (it used to be destroyed here), and the SDK is told, because AdMob counts it as a request.
        if delivered { refresh?(nil, nil, nil); return }
        delivered = true
        onLoaded(self)
        onDone?()
    }

    func bannerView(_ bannerView: BannerView, didFailToReceiveAdWithError error: Error) {
        if delivered {
            let ns = error as NSError
            refresh?(AdMobNetwork.reason(for: ns), String(ns.code), ns.localizedDescription)
            return
        }
        onFailed(error)
        onDone?()
    }

    func bannerViewDidRecordImpression(_ bannerView: BannerView) { impression?() }
    func bannerViewDidRecordClick(_ bannerView: BannerView) { click?() }
}
