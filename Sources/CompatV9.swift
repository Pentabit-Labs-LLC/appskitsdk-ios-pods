#if ADSKIT_IN_SHARED_FRAMEWORK
import Shared
#else
import AdsKit
#endif
import FirebaseCore
@preconcurrency import FirebaseRemoteConfig
import GoogleMobileAds
import UIKit

// AppsKit v9 compatibility for iOS (the counterpart of the Android `pentabitessentials` layer).
//
// An app written for the v9 iOS SDK keeps its calls: `AppsKitSDKAdsManagerIOS.instance`, the callback classes, `AppsKitSDK.shared`,
// `AKSBaseAppDelegate`, `PlatformActivity(controller:)` and friends have the v9 names, labels and shapes. Everything runs on the v10 engine
// (`AdsKitSDK`), which does the consent, config, preloading and rules itself.
//
// What a v9 "placeholder" means here: the placement key in the remote config (for example `0_SPLASH`), passed straight through.
//
// Differences an app can notice:
//  - Consent comes from Google's UMP and the tracking prompt (the SDK asks); `userHasGivenConsent` / `isCCPAConsent` are not used.
//  - A full-screen ad reports once, when it is over: `onAdShown()` is followed straight away by `onAdDismissed()`.
//  - `BannerCallback.onBannerClicked` is never called.
//  - `showNative(res:)` takes the .xib name: its root view must be a `NativeAdView` with the standard outlets connected. Without `res`, the SDK template is used.
//  - Not included (no v10 equivalent): billing and paywall screens, cross promotion, icon ads, local notifications, the v9 test suite screens.

// MARK: - Platform types

open class PlatformContext: NSObject {
    public let delegate: Any?
    public init(delegate: Any?) { self.delegate = delegate }
}

public final class PlatformActivity: PlatformContext {
    public let controller: UIViewController?
    public init(controller: UIViewController?) { self.controller = controller; super.init(delegate: controller) }
}

public final class PlatformApplication: NSObject {
    public let application: UIApplication
    public init(application: UIApplication) { self.application = application }
}

// MARK: - Enums

public enum BannerSizes {
    case banner, largeBanner, mediumRectangle, fullBanner
    public var width: Int { switch self { case .banner: return 320; case .largeBanner: return 320; case .mediumRectangle: return 300; case .fullBanner: return 468 } }
    public var height: Int { switch self { case .banner: return 50; case .largeBanner: return 100; case .mediumRectangle: return 250; case .fullBanner: return 60 } }
}

// MARK: - Callbacks (subclass and override what you need, as in v9)

open class AdsCallback: NSObject {
    open func onFailedToLoad() {}
    open func onLoaded() {}
    open func onAdShown() {}
    open func onAdDismissed() {}
    open func onAdFailedToShow() {}
    open func isEligibleToShowDialog() {}
}

open class RewardedAdCallbacks: NSObject {
    open func onRewardedCompleted() {}
    open func onAdRewarded() {}
    open func onAdRewardedAdDismissed() {}
    open func onRewardedFailedToShow() {}
    open func onRewardedLoaded() {}
    open func onRewardedAdLoadFailure() {}
}

public protocol RewardedLoadAndShowCallback: AnyObject {
    func onRewardedAdFailed()
    func onRewardedAdSuccess()
}

open class AppOpenAdCallbacks: NSObject {
    open func onFailedToLoad() {}
    open func onLoaded() {}
    open func onDismiss() {}
    open func onAdShown() {}
    open func onAdFailToShow() {}
}

open class BannerCallback: NSObject {
    open func onBannerLoaded() {}
    open func onBannerFailedToLoad() {}
    open func onBannerClicked() {}
    open func onBannerShown() {}
    open func onBannerSizeChanged(bannerSizes: BannerSizes) {}
    open func setBannerSize(width: Double, height: Double) {}
}

open class NativeCallback: NSObject {
    open func onNativeLoaded() {}
    open func onNativeFailedToLoad() {}
    open func onNativeClicked() {}
    open func onNativeShown() {}
    open func setNativeSize(width: Double, height: Double) {}
}

public protocol OnRemoteConfigAvailable: AnyObject {
    func onRemoteConfigReadyToFetch(remoteConfig: RemoteConfig)
}

// MARK: - AppsKitSDK (settings the app makes before start-up)

public final class AppsKitSDK {
    public static let shared = AppsKitSDK()
    private init() {}

    private var testMode = false
    private var devMode = false
    fileprivate var fetchInterval: Int64 = 3600
    private var defaultConfig = ""
    private var defaultPaywallConfig = ""
    fileprivate var appVersion = ""
    /// Kept across launches: a pro user must not see ads between the app start and the next restore / purchase check.
    private var removeAds: Bool = UserDefaults.standard.bool(forKey: "com.pentabit.adskit.removeAds")
    private var started = false

    public func initialize(context: PlatformContext?, application: PlatformApplication?) -> Bool { true }
    public func maintainStateIfRequired(context: PlatformContext?, application: PlatformApplication?) {}
    /// v9 handed the Swift ad handlers to the SDK here; v10 has them built in.
    public func setIOSAdHandler(iosAdHandler: Any?) {}

    public func getVersion() -> String { AdsKitIos.shared.sdkVersion }
    public func isTestMode() -> Bool { testMode }
    /// True: test ads from AdMob and MAX. Call before `AppsKitSDKAdsManagerIOS.instance.initialize`.
    public func setTestMode(value: Bool) { testMode = value }
    public func isDevMode() -> Bool { devMode }
    /// True: the SDK reads the development remote config key (AKS_V2_IOS_DEV).
    public func setDevMode(value: Bool) { devMode = value }
    public func setTimeToFetchRemoteConfigInSeconds(intervalToFetchRemoteConfigInSeconds: Int64) { fetchInterval = intervalToFetchRemoteConfigInSeconds }
    public func getTimeToFetchRemoteConfigInSeconds() -> Int64 { fetchInterval }
    /// An encrypted config used when Firebase has no value of its own (before the remote_config_defaults.plist value). Call before `initializeAds`.
    public func saveDefaultConfigJson(encryptedJson: String) { defaultConfig = encryptedJson }
    public func getDefaultAdsJson() -> String { defaultConfig }
    /// The same for the paywall config.
    public func saveDefaultPaywallConfigJson(encryptedJson: String) { defaultPaywallConfig = encryptedJson }
    public func getDefaultPaywallJson() -> String { defaultPaywallConfig }
    /// The app's version (up to four numbers, for example "1.0.0.0"), sent as `x-app-version` on the app status call. Empty = the app's own short version. Call before `initialize`.
    public func setAppVersion(version: String) { appVersion = version }
    public func getAppVersion() -> String { appVersion }

    /// Calls the callback with Firebase Remote Config so the app can read its own keys. The SDK fetches its ads config itself.
    public func manageRemoteConfigs(onRemoteConfigReady: OnRemoteConfigAvailable) {
        onRemoteConfigReady.onRemoteConfigReadyToFetch(remoteConfig: RemoteConfig.remoteConfig())
    }

    /// True removes ads (a pro user): no ad is loaded or shown.
    public func setRemoveAdsStatus(status: Bool) {
        removeAds = status
        UserDefaults.standard.set(status, forKey: "com.pentabit.adskit.removeAds")
    }
    public func getRemoveAdsStatus() -> Bool { removeAds }
    public func getCurrentSession() -> Int32 { max(AdsKitIos.shared.sessionNumber, 1) }

    /// Opens the SDK diagnostics panel (what v9 called god mode).
    public func showGodModeScreen(activity: PlatformActivity?) { AdsKitSDK.showDebugPanel() }

    /// Starts the v10 SDK once, with what the app set above.
    @discardableResult
    func startAds() -> Bool {
        if started { return true }
        started = true
        let host = CompatHost(isDebug: devMode, isAdsFree: { [unowned self] in self.removeAds })
        // The default strings go to the SDK through the host (CompatHost): Firebase first, then these strings, then the plist default.
        AdsKitSDK.start(host: host, mode: testMode ? .testWithMax : .live)
        return true
    }
}

private final class CompatHost: AdsKitDefaultHost {
    override var remoteConfigMinFetchIntervalSec: Int64 { AppsKitSDK.shared.fetchInterval }
    override var appVersion: String { AppsKitSDK.shared.appVersion }
    override var defaultAdsConfig: String? { let s = AppsKitSDK.shared.getDefaultAdsJson(); return s.isEmpty ? nil : s }
    override var defaultPaywallConfig: String? { let s = AppsKitSDK.shared.getDefaultPaywallJson(); return s.isEmpty ? nil : s }
}

// MARK: - AppsKitSDKAdsManagerIOS

@objc public final class AppsKitSDKAdsManagerIOS: NSObject {
    @objc public static let instance = AppsKitSDKAdsManagerIOS()
    private override init() { super.init() }

    private var privacyFlowStarted = false

    /// Starts the ads (call it after the settings on `AppsKitSDK`, as in v9): the SDK, then the tracking prompt and the consent form.
    @objc public func initialize(userHasGivenConsent: Bool, isCCPAConsent: Bool) {
        Presenter.onMain {
            guard AppsKitSDK.shared.startAds() else { return }
            AdsKitSDK.enableAutoAppOpen(coldStart: false, onResume: true)
            self.startPrivacyFlow()
        }
    }

    /// App Tracking prompt first, then the consent form. iOS skips the prompt while the app is not active, so wait for an active app.
    private func startPrivacyFlow() {
        guard !privacyFlowStarted else { return }
        func run() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                guard !self.privacyFlowStarted else { return }
                guard UIApplication.shared.applicationState == .active else { wait(); return }
                self.privacyFlowStarted = true
                AdvertisingIdProvider.requestTrackingAuthorization { AdsKitSDK.gatherConsent() }
            }
        }
        func wait() {
            var token: NSObjectProtocol?
            token = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
                if let token { NotificationCenter.default.removeObserver(token) }
                run()
            }
        }
        run()
    }

    @objc public func updateClicks() { AdsKitSDK.recordClick() }

    // MARK: preload helper: callback fires once whatever happens

    private func preloadThen(_ key: String, _ format: AdFormat, onLoaded: @escaping () -> Void, onFailed: @escaping () -> Void, attempt: Int = 0) {
        guard AdsKitIos.shared.enabled else { onFailed(); return }
        AdsKitIos.shared.engine.preload(placementKey: key, format: format) { result in
            Presenter.onMain {
                switch result.status {
                case .loaded, .alreadyCached: onLoaded()
                case .alreadyLoading:
                    // Another request for this placement is running: ask again shortly (a ready ad answers "already cached").
                    if attempt < 30 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.preloadThen(key, format, onLoaded: onLoaded, onFailed: onFailed, attempt: attempt + 1) } }
                    else { onFailed() }
                default: onFailed()
                }
            }
        }
    }

    // MARK: interstitial

    @objc public func loadInterstitial(from viewController: UIViewController, placeholder: String, callback: AdsCallback?) {
        preloadThen(AdsKitIos.shared.interstitialKey(screenKey: placeholder), .interstitial,
                    onLoaded: { callback?.onLoaded() }, onFailed: { callback?.onFailedToLoad() })
    }

    @objc public func showInterstitial(from viewController: UIViewController, placeholder: String, callback: AdsCallback?) {
        AdsKitIos.shared.showInterstitialForResult(screenKey: placeholder) { result in
            Presenter.onMain {
                if result.shown { callback?.onAdShown(); callback?.onAdDismissed() } else { callback?.onAdFailedToShow() }
            }
        }
    }

    // MARK: rewarded

    public func loadAndShowRewarded(from viewController: UIViewController, placeholder: String, callback: RewardedLoadAndShowCallback) {
        // A show never starts a request, it only joins one that is cached or running: start the load first so the show waits for it
        // (with the "loading ad" dialog when SHOW_LOADING_BEFORE_REWARDED is on) instead of finding nothing.
        if AdsKitIos.shared.enabled { AdsKitIos.shared.engine.preload(placementKey: placeholder, format: .rewarded) { _ in } }
        AdsKitSDK.showRewarded(placeholder, onReward: { callback.onRewardedAdSuccess() }, onFailed: { callback.onRewardedAdFailed() })
    }

    @objc public func loadRewarded(from viewController: UIViewController, placeholder: String, callback: RewardedAdCallbacks) {
        preloadThen(placeholder, .rewarded, onLoaded: { callback.onRewardedLoaded() }, onFailed: { callback.onRewardedAdLoadFailure() })
    }

    @objc public func showRewarded(from viewController: UIViewController, placeholder: String, callback: RewardedAdCallbacks) {
        AdsKitSDK.showRewarded(placeholder, onReward: {
            callback.onAdRewarded(); callback.onRewardedCompleted(); callback.onAdRewardedAdDismissed()
        }, onFailed: { callback.onRewardedFailedToShow() })
    }

    // MARK: banner

    @objc public func loadBanner(from viewController: UIViewController, placeholder: String, callback: BannerCallback?) {
        preloadThen(placeholder, .banner, onLoaded: { callback?.onBannerLoaded() }, onFailed: { callback?.onBannerFailedToLoad() })
    }

    @objc public func showBanner(from viewController: UIViewController, placeholder: String, container: UIView, callback: BannerCallback?) {
        attach(AdSlotView(kind: .banner, placementKey: placeholder), to: container) { size in
            guard let size else { callback?.onBannerFailedToLoad(); return }
            callback?.onBannerLoaded()
            let w = Int(size.width), h = Int(size.height)
            let sized: BannerSizes = h >= 250 ? .mediumRectangle : (h >= 100 ? .largeBanner : (w >= 468 ? .fullBanner : .banner))
            callback?.onBannerSizeChanged(bannerSizes: sized)
            callback?.setBannerSize(width: Double(w), height: Double(h))
            callback?.onBannerShown()
        }
    }

    // MARK: native

    @objc public func loadNative(from viewController: UIViewController, placeholder: String, isShowInScrollView: Bool, callback: NativeCallback?) {
        preloadThen(placeholder, .native, onLoaded: { callback?.onNativeLoaded() }, onFailed: { callback?.onNativeFailedToLoad() })
    }

    /// - Parameter res: name of a .xib (no extension) in the app bundle whose root view is a `NativeAdView` with its outlets connected.
    ///   Nil: the SDK's template. Applies to AdMob native ads.
    @objc public func showNative(from viewController: UIViewController, container: UIView, placeholder: String, res: String?,
                                 isShowInScrollView: Bool, callback: NativeCallback?) {
        if let res, !res.isEmpty {
            AdsKitNativeLayouts.registerExplicit(placementKey: placeholder) {
                (Bundle.main.loadNibNamed(res, owner: nil)?.first as? NativeAdView) ?? NativeAdView()
            }
        }
        renderNative(container, placeholder, isShowInScrollView, callback)
    }

    @objc public func showTemplatedNative(from viewController: UIViewController, container: UIView, placeholder: String,
                                          isShowInScrollView: Bool, callback: NativeCallback?) {
        renderNative(container, placeholder, isShowInScrollView, callback)
    }

    private func renderNative(_ container: UIView, _ placeholder: String, _ shared: Bool, _ callback: NativeCallback?) {
        attach(AdSlotView(kind: .native, placementKey: placeholder, shared: shared), to: container) { size in
            guard let size else { callback?.onNativeFailedToLoad(); return }
            callback?.onNativeLoaded()
            callback?.setNativeSize(width: Double(size.width), height: Double(size.height))
            callback?.onNativeShown()
        }
    }

    /// Puts an ad slot into the app's container (it loads when it reaches the screen and gives its ad back when it leaves).
    private func attach(_ slot: AdSlotView, to container: UIView, result: @escaping (CGSize?) -> Void) {
        Presenter.onMain {
            container.subviews.compactMap { $0 as? AdSlotView }.forEach { $0.removeFromSuperview() }
            slot.onResult = result
            slot.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(slot)
            NSLayoutConstraint.activate([
                slot.topAnchor.constraint(equalTo: container.topAnchor), slot.bottomAnchor.constraint(lessThanOrEqualTo: container.bottomAnchor),
                slot.leadingAnchor.constraint(equalTo: container.leadingAnchor), slot.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            ])
        }
    }

    // MARK: app open

    @objc public func loadAppOpen(placeholder: String, callback: AppOpenAdCallbacks?) {
        guard AdsKitIos.shared.enabled else { callback?.onFailedToLoad(); return }
        AdsKitIos.shared.preloadAppOpen(placementKey: placeholder) { result in
            Presenter.onMain {
                switch result.status { case .loaded, .alreadyCached: callback?.onLoaded(); default: callback?.onFailedToLoad() }
            }
        }
    }

    @objc public func showAppOpen(from viewController: UIViewController, placeholder: String, callback: AppOpenAdCallbacks?) {
        AdsKitIos.shared.showAppOpen(placementKey: placeholder) { result in
            Presenter.onMain {
                if result.shown { callback?.onAdShown(); callback?.onDismiss() } else { callback?.onAdFailToShow() }
            }
        }
    }
}

// MARK: - AKSConnectivityMonitor (v9 name; the SDK now watches the connection itself)

public final class AKSConnectivityMonitor {
    public static let shared = AKSConnectivityMonitor()
    private init() {}
    public func start() {}
    public func recheck() { AdsKitIos.shared.recheckGate() }
}

// MARK: - AKSBaseAppDelegate

/// The v9 base app delegate: subclass it, override the hooks you need, and call `super` where you override the UIApplicationDelegate methods.
/// Firebase is configured here; the SDK itself starts when the app calls `AppsKitSDKAdsManagerIOS.instance.initialize(...)`.
open class AKSBaseAppDelegate: UIResponder, UIApplicationDelegate {
    private var isAppResumed = false
    private var onStartCalls = 0
    public var appOpenCallbacks: AppOpenAdCallbacks?

    open func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        if FirebaseApp.app() == nil { FirebaseApp.configure() }
        setupAdBridge()

        let sdk = AppsKitSDK.shared
        _ = sdk.initialize(context: PlatformContext(delegate: nil), application: PlatformApplication(application: application))
        sdk.setDevMode(value: isDevMode())
        sdk.setTestMode(value: isTestMode())
        sdk.setTimeToFetchRemoteConfigInSeconds(intervalToFetchRemoteConfigInSeconds: Int64(timeToFetchRemoteConfigInSeconds()))
        if let json = defaultConfigJson() { sdk.saveDefaultConfigJson(encryptedJson: json) }
        sdk.setAppVersion(version: appVersion())
        sdk.manageRemoteConfigs(onRemoteConfigReady: RemoteConfigReadyBridge { [weak self] in
            self?.onConfigsReadyToUse()
            AKSConnectivityMonitor.shared.recheck()
        })
        configureSDK()
        AKSConnectivityMonitor.shared.start()
        return true
    }

    open func applicationWillEnterForeground(_ application: UIApplication) { onStartCalls += 1 }
    open func applicationDidBecomeActive(_ application: UIApplication) { isAppResumed = true }
    open func applicationWillResignActive(_ application: UIApplication) { isAppResumed = false }
    open func applicationDidEnterBackground(_ application: UIApplication) { isAppResumed = false }

    // MARK: App Open API

    /// Loads an app open ad for the splash and shows it when it is ready, within `waitTimeInSeconds`.
    open func requestSplashAppOpenAd(callbacks: AppOpenAdCallbacks?, waitTimeInSeconds: Int = 5) {
        appOpenCallbacks = callbacks
        isAppResumed = true
        showAppOpenAd(callbacks: callbacks, waitTimeInSeconds: waitTimeInSeconds)
    }

    open func disableAppOpenSplashCallback() { appOpenCallbacks = nil }

    open func showAppOpenAd(callbacks: AppOpenAdCallbacks?, waitTimeInSeconds: Int) {
        guard !AppsKitSDK.shared.getRemoveAdsStatus(), AdsKitIos.shared.enabled else { callbacks?.onFailedToLoad(); return }
        let started = Date()
        var finished = false
        func fail() { if !finished { finished = true; callbacks?.onFailedToLoad() } }
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(max(waitTimeInSeconds, 1))) { fail() }
        AdsKitIos.shared.preloadAppOpen(placementKey: nil) { result in
            Presenter.onMain {
                guard !finished else { return }
                switch result.status {
                case .loaded, .alreadyCached:
                    guard Date().timeIntervalSince(started) <= Double(waitTimeInSeconds) else { fail(); return }
                    finished = true
                    callbacks?.onLoaded()
                    self.showAppOpenAdIfAvailable(callbacks)
                default: fail()
                }
            }
        }
    }

    open func showAppOpenAdIfAvailable() { showAppOpenAdIfAvailable(appOpenCallbacks) }

    private func showAppOpenAdIfAvailable(_ callbacks: AppOpenAdCallbacks?) {
        guard !AppsKitSDK.shared.getRemoveAdsStatus() else { callbacks?.onAdFailToShow(); return }
        AdsKitIos.shared.showAppOpen(placementKey: nil) { result in
            Presenter.onMain {
                if result.shown { callbacks?.onAdShown(); callbacks?.onDismiss() } else { callbacks?.onAdFailToShow() }
            }
        }
    }

    // MARK: Open hooks (override what you need)

    open func setupAdBridge() {}
    open func isDevMode() -> Bool { false }
    open func isTestMode() -> Bool { false }
    open func defaultConfigJson() -> String? { nil }
    open func timeToFetchRemoteConfigInSeconds() -> Int { 3600 }
    /// Override to send your own app version (for example "1.0.0.0") as `x-app-version`; empty = the app's own short version.
    open func appVersion() -> String { "" }
    open func onConfigsReadyToUse() {}
    open func configureSDK() {}
    /// Deprecated, ignored: controlled by the remote config (internet check / ad blocker check).
    open func isManageInternetConnectivity() -> Bool { false }
    open func isManageAdBlockDetection() -> Bool { false }
}

private final class RemoteConfigReadyBridge: OnRemoteConfigAvailable {
    private let onReady: () -> Void
    init(_ onReady: @escaping () -> Void) { self.onReady = onReady }
    func onRemoteConfigReadyToFetch(remoteConfig: RemoteConfig) { DispatchQueue.main.async { self.onReady() } }
}

extension UIApplication {
    /// The top-most view controller of the key window (v9 helper).
    public class func topViewController(_ base: UIViewController? = nil) -> UIViewController? {
        func walk(_ vc: UIViewController?) -> UIViewController? {
            if let nav = vc as? UINavigationController { return walk(nav.visibleViewController) }
            if let tab = vc as? UITabBarController { return walk(tab.selectedViewController) }
            if let presented = vc?.presentedViewController { return walk(presented) }
            return vc
        }
        return walk(base ?? Presenter.topViewController())
    }
}
