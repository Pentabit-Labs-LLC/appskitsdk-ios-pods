#if ADSKIT_IN_SHARED_FRAMEWORK
import Shared
#else
import AdsKit
#endif
import AppLovinSDK
import UIKit

/// AppLovin MAX as an `IosAdNetwork`. Written against AppLovin MAX SDK 13.x. MAX has no test unit ids: in test mode the SDK passes this device's
/// advertising id as a test device at start, and the real unit ids are used.
public final class MaxNetwork: NSObject, IosAdNetwork {
    public let network = "max"
    public private(set) var isReady = false
    private var consentAllowsRequests = false
    private var started = false
    fileprivate var paid: ((AdFormat, String, String?, KotlinDouble, String, String?) -> Void)?
    private var live: [ObjectIdentifier: AnyObject] = [:]

    public override init() { super.init() }

    public func setPaidListener(listener: @escaping (AdFormat, String, String?, KotlinDouble, String, String?) -> Void) { paid = listener }

    public func start(idOrKey: String, childDirected: Bool, testDeviceIds: [String], onStarted: @escaping () -> Void, onFailed: @escaping (String) -> Void) {
        Presenter.onMain { [self] in
            if started { return }
            started = true
            let config = ALSdkInitializationConfiguration(sdkKey: idOrKey) { builder in
                builder.mediationProvider = ALMediationProviderMAX
                if !testDeviceIds.isEmpty { builder.testDeviceAdvertisingIdentifiers = testDeviceIds }
            }
            ALSdk.shared().initialize(with: config) { [self] _ in
                isReady = true
                onStarted()
            }
        }
    }

    public func setConsentAllowsRequests(allowed: Bool) { consentAllowsRequests = allowed }

    public func requestUnitId(request: AdRequest, useTestUnit: Bool) -> String { request.adId }

    public func load(request: AdRequest, useTestUnit: Bool, onLoaded: @escaping (IosAdHandle) -> Void, onFailed: @escaping (String, String?, String?) -> Void) {
        Presenter.onMain { [self] in
            guard isReady && consentAllowsRequests else {
                onFailed("AppLovin MAX is not ready", "NOT_READY", nil)
                return
            }
            let remember: (MaxHandle) -> Void = { h in
                live[ObjectIdentifier(h)] = h
                h.onFinished = { [weak self] in self?.live.removeValue(forKey: ObjectIdentifier(h)) }
            }
            switch request.format {
            case .interstitial, .rewarded, .appOpen:
                let h = MaxFullScreenHandle(format: request.format, adId: request.adId, paid: paid, onLoaded: onLoaded, onFailed: onFailed)
                remember(h); h.load()
            case .banner:
                let h = MaxBannerHandle(adId: request.adId, type: request.bannerType, paid: paid, onLoaded: onLoaded, onFailed: onFailed)
                remember(h); h.load()
            case .native:
                let h = MaxNativeHandle(adId: request.adId, paid: paid, onLoaded: onLoaded, onFailed: onFailed)
                remember(h); h.load()
            default:
                onFailed("Unsupported ad format", "UNSUPPORTED", nil)
            }
        }
    }

    public func abandonLoad(request: AdRequest) {}
}

// MARK: - shared pieces

private func maxReason(_ error: MAError?) -> (String, String?, String?) {
    guard let error else { return ("The ad request failed", nil, nil) }
    let code = error.code.rawValue
    let reason: String
    switch code {
    case 204: reason = "No ad available"
    case -1009, -1001, -1000: reason = "Network error"
    case -5001, -5201: reason = "Internal ad SDK error"
    default: reason = "The ad request failed"
    }
    return (reason, String(code), error.message)
}

private func reportPaid(_ paid: ((AdFormat, String, String?, KotlinDouble, String, String?) -> Void)?, format: AdFormat, adId: String, ad: MAAd) {
    paid?(format, adId, ad.networkName, KotlinDouble(double: ad.revenue), "USD", ad.revenuePrecision)
}

fileprivate class MaxHandle: NSObject {
    var onFinished: (() -> Void)?
}

// MARK: - full-screen

private final class MaxFullScreenHandle: MaxHandle, IosAdHandle, MARewardedAdDelegate, MAAdRevenueDelegate {
    let adId: String
    private(set) var sourceName: String?
    let view: Any? = nil
    private let format: AdFormat
    private let paid: ((AdFormat, String, String?, KotlinDouble, String, String?) -> Void)?
    private var onLoaded: ((IosAdHandle) -> Void)?
    private var onFailed: ((String, String?, String?) -> Void)?
    private var impression: (() -> Void)?
    private var click: (() -> Void)?
    private var onDone: ((KotlinBoolean, KotlinBoolean, KotlinBoolean) -> Void)?
    private var rewardEarned = false
    private var interstitial: MAInterstitialAd?
    private var rewarded: MARewardedAd?
    private var appOpen: MAAppOpenAd?

    init(format: AdFormat, adId: String, paid: ((AdFormat, String, String?, KotlinDouble, String, String?) -> Void)?, onLoaded: @escaping (IosAdHandle) -> Void, onFailed: @escaping (String, String?, String?) -> Void) {
        self.format = format; self.adId = adId; self.paid = paid; self.onLoaded = onLoaded; self.onFailed = onFailed
        super.init()
    }

    func load() {
        switch format {
        case .interstitial:
            let ad = MAInterstitialAd(adUnitIdentifier: adId)
            ad.delegate = self; ad.revenueDelegate = self; interstitial = ad; ad.load()
        case .rewarded:
            let ad = MARewardedAd.shared(withAdUnitIdentifier: adId)
            ad.delegate = self; ad.revenueDelegate = self; rewarded = ad; ad.load()
        default:
            let ad = MAAppOpenAd(adUnitIdentifier: adId)
            ad.delegate = self; ad.revenueDelegate = self; appOpen = ad; ad.load()
        }
    }

    func setListeners(onImpression: @escaping () -> Void, onClick: @escaping () -> Void) { impression = onImpression; click = onClick }

    func show(onDone: @escaping (KotlinBoolean, KotlinBoolean, KotlinBoolean) -> Void) {
        Presenter.onMain { [self] in
            self.onDone = onDone
            switch format {
            case .interstitial: if interstitial?.isReady == true { interstitial?.show() } else { finish(shown: false, retryable: true) }
            case .rewarded: if rewarded?.isReady == true { rewarded?.show() } else { finish(shown: false, retryable: true) }
            default: if appOpen?.isReady == true { appOpen?.show() } else { finish(shown: false, retryable: true) }
            }
        }
    }

    func destroy() { interstitial?.delegate = nil; appOpen?.delegate = nil; rewarded = nil }

    private func finish(shown: Bool, retryable: Bool) {
        guard let done = onDone else { return }
        onDone = nil
        done(.of(shown), .of(rewardEarned), .of(retryable))
    }

    // MAAdDelegate
    func didLoad(_ ad: MAAd) {
        sourceName = ad.networkName
        onLoaded?(self); onLoaded = nil; onFailed = nil; onFinished?()
    }
    func didFailToLoadAd(forAdUnitIdentifier adUnitIdentifier: String, withError error: MAError) {
        let r = maxReason(error)
        onFailed?(r.0, r.1, r.2); onLoaded = nil; onFailed = nil; onFinished?()
    }
    // The impression is the moment the ad is displayed; the revenue comes with its own (paid) callback.
    func didDisplay(_ ad: MAAd) { impression?() }
    func didHide(_ ad: MAAd) { finish(shown: true, retryable: false) }
    func didClick(_ ad: MAAd) { click?() }
    func didFail(toDisplay ad: MAAd, withError error: MAError) { finish(shown: false, retryable: true) }
    // MARewardedAdDelegate
    func didRewardUser(for ad: MAAd, with reward: MAReward) { rewardEarned = true }
    // MAAdRevenueDelegate: the revenue only (the impression is reported by didDisplay).
    func didPayRevenue(for ad: MAAd) {
        reportPaid(paid, format: format, adId: adId, ad: ad)
    }
}

// MARK: - banner

private final class MaxBannerHandle: MaxHandle, IosAdHandle, MAAdViewAdDelegate, MAAdRevenueDelegate {
    let adId: String
    private(set) var sourceName: String?
    var view: Any? { adView }
    private let adView: MAAdView
    private let paid: ((AdFormat, String, String?, KotlinDouble, String, String?) -> Void)?
    private var onLoaded: ((IosAdHandle) -> Void)?
    private var onFailed: ((String, String?, String?) -> Void)?
    private var impression: (() -> Void)?
    private var click: (() -> Void)?

    init(adId: String, type: BannerType?, paid: ((AdFormat, String, String?, KotlinDouble, String, String?) -> Void)?, onLoaded: @escaping (IosAdHandle) -> Void, onFailed: @escaping (String, String?, String?) -> Void) {
        self.adId = adId; self.paid = paid; self.onLoaded = onLoaded; self.onFailed = onFailed
        let isMrec = type == .some(.mediumRectangularBanner)
        adView = isMrec ? MAAdView(adUnitIdentifier: adId, adFormat: MAAdFormat.mrec) : MAAdView(adUnitIdentifier: adId)
        super.init()
        let height: CGFloat = isMrec ? 250 : (UIDevice.current.userInterfaceIdiom == .pad ? 90 : 50)
        adView.frame = CGRect(x: 0, y: 0, width: isMrec ? 300 : UIScreen.main.bounds.width, height: height)
        adView.delegate = self
        adView.revenueDelegate = self
        adView.stopAutoRefresh() // the SDK reloads views through its own cache, not through MAX's refresh
    }

    func load() { adView.loadAd() }
    func setListeners(onImpression: @escaping () -> Void, onClick: @escaping () -> Void) { impression = onImpression; click = onClick }
    func show(onDone: @escaping (KotlinBoolean, KotlinBoolean, KotlinBoolean) -> Void) { onDone(.of(false), .of(false), .of(false)) }
    func destroy() { adView.delegate = nil; adView.removeFromSuperview() }

    func didLoad(_ ad: MAAd) { sourceName = ad.networkName; onLoaded?(self); onLoaded = nil; onFailed = nil; onFinished?() }
    func didFailToLoadAd(forAdUnitIdentifier adUnitIdentifier: String, withError error: MAError) {
        let r = maxReason(error)
        onFailed?(r.0, r.1, r.2); onLoaded = nil; onFailed = nil; onFinished?()
    }
    func didDisplay(_ ad: MAAd) {}
    func didHide(_ ad: MAAd) {}
    func didClick(_ ad: MAAd) { click?() }
    func didFail(toDisplay ad: MAAd, withError error: MAError) {}
    func didExpand(_ ad: MAAd) {}
    func didCollapse(_ ad: MAAd) {}
    func didPayRevenue(for ad: MAAd) { reportPaid(paid, format: .banner, adId: adId, ad: ad); impression?() }
}

// MARK: - native

private final class MaxNativeHandle: MaxHandle, IosAdHandle, MANativeAdDelegate, MAAdRevenueDelegate {
    let adId: String
    private(set) var sourceName: String?
    private(set) var nativeView: MANativeAdView?
    var view: Any? { nativeView }
    private let loader: MANativeAdLoader
    private var loadedAd: MAAd?
    private let paid: ((AdFormat, String, String?, KotlinDouble, String, String?) -> Void)?
    private var onLoaded: ((IosAdHandle) -> Void)?
    private var onFailed: ((String, String?, String?) -> Void)?
    private var impression: (() -> Void)?
    private var click: (() -> Void)?

    init(adId: String, paid: ((AdFormat, String, String?, KotlinDouble, String, String?) -> Void)?, onLoaded: @escaping (IosAdHandle) -> Void, onFailed: @escaping (String, String?, String?) -> Void) {
        self.adId = adId; self.paid = paid; self.onLoaded = onLoaded; self.onFailed = onFailed
        loader = MANativeAdLoader(adUnitIdentifier: adId)
        super.init()
        loader.nativeAdDelegate = self
        loader.revenueDelegate = self
    }

    func load() { loader.loadAd() }
    func setListeners(onImpression: @escaping () -> Void, onClick: @escaping () -> Void) { impression = onImpression; click = onClick }
    func show(onDone: @escaping (KotlinBoolean, KotlinBoolean, KotlinBoolean) -> Void) { onDone(.of(false), .of(false), .of(false)) }
    func destroy() {
        if let ad = loadedAd { loader.destroy(ad) }
        nativeView?.removeFromSuperview()
    }

    func didLoadNativeAd(_ nativeAdView: MANativeAdView?, for ad: MAAd) {
        loadedAd = ad
        nativeView = nativeAdView
        sourceName = ad.networkName
        onLoaded?(self); onLoaded = nil; onFailed = nil; onFinished?()
    }
    func didFailToLoadNativeAd(forAdUnitIdentifier adUnitIdentifier: String, withError error: MAError) {
        let r = maxReason(error)
        onFailed?(r.0, r.1, r.2); onLoaded = nil; onFailed = nil; onFinished?()
    }
    func didClickNativeAd(_ ad: MAAd) { click?() }
    func didPayRevenue(for ad: MAAd) { reportPaid(paid, format: .native, adId: adId, ad: ad); impression?() }
}
