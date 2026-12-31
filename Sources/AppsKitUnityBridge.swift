#if ADSKIT_IN_SHARED_FRAMEWORK
import Shared
#else
import AdsKit
#endif
import FirebaseCore
import GoogleMobileAds
import UIKit

// The C face of the SDK for the Unity plugin (unity-plugin/Runtime/Platform/IosPlatform.cs calls these through DllImport("__Internal")).
// Same shape as the Android bridge (AppsKitBridge.kt): thin, every function may be called from any thread and never throws, every request that
// has an answer gets exactly one answer.
//
// ONE callback is registered with appskit_set_callback; every asynchronous answer goes through it as (token, code). The caller picks the token
// of a request and keeps its own map token -> continuation.
//
// Codes of the full-screen and native answers (the same numbers as AppsKitBridge.kt):
//   0 SHOWN, 1 REWARDED, 2 NO_AD, 3 THROTTLED, 4 SKIPPED, 7 ADS_DISABLED, 9 FAILED.
// The answer of appskit_initialize: 1 = ready, 0 = not usable.

public typealias AppsKitUnityCallback = @convention(c) (Int32, Int32) -> Void

enum UnityBridge {
    static let shown: Int32 = 0, rewarded: Int32 = 1, noAd: Int32 = 2, throttled: Int32 = 3, skipped: Int32 = 4, adsDisabled: Int32 = 7, failed: Int32 = 9

    private static let readyCapSeconds: TimeInterval = 10
    private static let readyPollSeconds: TimeInterval = 0.2

    /// Main thread only, apart from `callback` which is read from whatever thread answers.
    static var callback: AppsKitUnityCallback?
    static var removeAds = false
    private static var privacyScheduled = false
    private static var banners: [String: AdSlotView] = [:]
    private static var natives: [String: NativeEntry] = [:]
    private static var icons: [String: NativeEntry] = [:]

    private final class NativeEntry {
        let container: UIView
        let slot: AdSlotView
        init(container: UIView, slot: AdSlotView) { self.container = container; self.slot = slot }
    }

    /// Answers one request exactly once, on the main thread.
    final class Once {
        private let token: Int32
        private let lock = NSLock()
        private var done = false
        init(_ token: Int32) { self.token = token }
        func answer(_ code: Int32) {
            lock.lock(); let first = !done; done = true; lock.unlock()
            guard first else { return }
            Presenter.onMain { UnityBridge.callback?(self.token, code) }
        }
    }

    /// The ready-made host plus the two settings the game passes at start-up.
    private final class UnityHost: AdsKitDefaultHost {
        private let minFetchSec: Int64
        private let version: String
        init(isDebug: Bool, first: String?, loading: String, minFetchSec: Int64, version: String) {
            self.minFetchSec = minFetchSec
            self.version = version
            super.init(isDebug: isDebug, isAdsFree: { UnityBridge.removeAds }, firstScreenKey: first, loadingMessage: loading)
        }
        override var remoteConfigMinFetchIntervalSec: Int64 { minFetchSec }
        override var appVersion: String { version }
        override var remoteConfigRefreshAfterBackgroundSec: Int64 { IosUnityExtras.shared.refreshAfterBackgroundSec }
        override var defaultAdsConfig: String? { let s = IosUnityExtras.shared.defaultConfigJson; return s.isEmpty ? nil : s }
        override var defaultPaywallConfig: String? { let s = IosUnityExtras.shared.defaultPaywallConfigJson; return s.isEmpty ? nil : s }
    }

    // MARK: init

    /// `mode`: 0 live ads, 1 test ads. Safe to call again: a second call only re-checks readiness.
    static func initialize(mode: Int32, isDebug: Bool, first: String, loading: String, minFetchSec: Int64, appVersion: String, token: Int32) {
        let once = Once(token)
        Presenter.onMain {
            guard Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist") != nil else {
                NSLog("[AppsKitUnity] GoogleService-Info.plist is not in the app bundle: ads cannot start.")
                once.answer(0); return
            }
            if FirebaseApp.app() == nil { FirebaseApp.configure() }
            if !AdsKitIos.shared.enabled {
                let host = UnityHost(isDebug: isDebug, first: first.isEmpty ? nil : first, loading: loading, minFetchSec: minFetchSec, version: appVersion)
                AdsKitSDK.start(host: host, mode: mode == 1 ? .test : .live)
            }
            guard AdsKitIos.shared.enabled else { once.answer(0); return }
            startPrivacyFlow()
            waitUntilReady(deadline: Date().addingTimeInterval(readyCapSeconds), once)
        }
    }

    /// App Tracking prompt first, then the consent form. iOS skips the prompt while the app is not active, so wait for an active app.
    private static func startPrivacyFlow() {
        guard !privacyScheduled else { return }
        privacyScheduled = true
        attemptPrivacy()
    }

    private static func attemptPrivacy() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            guard UIApplication.shared.applicationState == .active else { UnityBridge.attemptPrivacy(); return }
            AdvertisingIdProvider.requestTrackingAuthorization { AdsKitSDK.gatherConsent() }
        }
    }

    /// Ready = a usable config exists. Waits at most `readyCapSeconds`, then reports ready anyway (a missing config just means ads do not load).
    private static func waitUntilReady(deadline: Date, _ once: Once) {
        let configReady = AdsKitIos.shared.isConfigReady()
        if configReady || Date() >= deadline { once.answer(AdsKitIos.shared.enabled ? 1 : 0); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + readyPollSeconds) { UnityBridge.waitUntilReady(deadline: deadline, once) }
    }

    static func setRemoveAds(_ value: Bool) {
        removeAds = value
        IosUnityExtras.shared.removeAds = value
    }

    // MARK: everything else the SDK exposes (IosUnityExtras.kt holds the logic; arguments are fields joined by U+001F)

    private static func fields(_ args: String) -> [String] { args.components(separatedBy: "\u{1F}") }

    static func command(_ name: String, _ args: String) {
        // Stored before the ads start: the host reads it while they start.
        if name == "setRefreshAfterBackground" { IosUnityExtras.shared.refreshAfterBackgroundSec = Int64(args) ?? 0; return }
        Presenter.onMain { IosUnityExtras.shared.command(name: name, a: fields(args)) }
    }

    static func query(_ name: String, _ args: String) -> String {
        let run = { IosUnityExtras.shared.query(name: name, a: fields(args)) }
        return Thread.isMainThread ? run() : DispatchQueue.main.sync(execute: run)
    }

    static func call(_ name: String, _ args: String, token: Int32) {
        let once = Once(token)
        Presenter.onMain {
            IosUnityExtras.shared.call(name: name, a: fields(args)) { code in once.answer(code.int32Value) }
        }
    }

    // MARK: full-screen ads

    static func loadInterstitial(_ key: String) {
        Presenter.onMain { if AdsKitIos.shared.enabled && !removeAds { AdsKitSDK.loadInterstitial(key) } }
    }

    static func showInterstitial(_ key: String, token: Int32) {
        let once = Once(token)
        Presenter.onMain {
            guard AdsKitIos.shared.enabled else { once.answer(skipped); return }
            guard !removeAds else { once.answer(adsDisabled); return }
            AdsKitIos.shared.showInterstitialForResult(screenKey: key) { result in once.answer(code(of: result)) }
        }
    }

    static func loadRewarded(_ key: String) {
        Presenter.onMain { if AdsKitIos.shared.enabled && !removeAds { AdsKitSDK.loadRewarded(key) } }
    }

    static func showRewarded(_ key: String, token: Int32) {
        let once = Once(token)
        Presenter.onMain {
            guard AdsKitIos.shared.enabled else { once.answer(skipped); return }
            guard !removeAds else { once.answer(adsDisabled); return }
            // iOS tells earned / not earned only (the Android engine call that says why is not exposed here): a miss is reported as NO_AD.
            AdsKitSDK.showRewarded(key, onReward: { once.answer(rewarded) }, onFailed: { once.answer(noAd) })
        }
    }

    static func preloadAppOpen() {
        Presenter.onMain { if AdsKitIos.shared.enabled && !removeAds { AdsKitSDK.preloadAppOpen() } }
    }

    static func showAppOpen(token: Int32) {
        let once = Once(token)
        Presenter.onMain {
            guard AdsKitIos.shared.enabled else { once.answer(skipped); return }
            guard !removeAds else { once.answer(adsDisabled); return }
            AdsKitIos.shared.showAppOpen(placementKey: nil) { result in once.answer(code(of: result)) }
        }
    }

    private static func code(of r: AdShowResult) -> Int32 {
        switch r.outcome {
        case .shown: return shown
        case .noAd: return noAd
        case .skippedThrottled, .skippedClicks: return throttled
        case .skippedAdsFree: return adsDisabled
        case .skippedNotSubscribed, .skippedNoConsent, .skippedDisabled: return skipped
        case .failed: return failed
        default: return failed
        }
    }

    // MARK: banners

    /// `position`: 0 top, 1 bottom. A second call for the same key replaces the first banner. Kept inside the safe area.
    static func showBanner(_ key: String, position: Int32) {
        Presenter.onMain {
            guard AdsKitIos.shared.enabled, !removeAds, let root = rootView() else { return }
            removeBanner(key)
            let slot = AdSlotView(kind: .banner, placementKey: key)
            slot.translatesAutoresizingMaskIntoConstraints = false
            slot.onResult = { [weak slot] size in
                if size == nil, let slot, banners[key] === slot { removeBanner(key) }
            }
            root.addSubview(slot)
            NSLayoutConstraint.activate([
                slot.leadingAnchor.constraint(equalTo: root.leadingAnchor),
                slot.trailingAnchor.constraint(equalTo: root.trailingAnchor),
                position == 0 ? slot.topAnchor.constraint(equalTo: root.safeAreaLayoutGuide.topAnchor)
                              : slot.bottomAnchor.constraint(equalTo: root.safeAreaLayoutGuide.bottomAnchor),
            ])
            banners[key] = slot
        }
    }

    static func hideBanner(_ key: String) { Presenter.onMain { removeBanner(key) } }

    private static func removeBanner(_ key: String) {
        guard let slot = banners.removeValue(forKey: key) else { return }
        slot.onResult = nil
        slot.removeFromSuperview() // the slot gives its ad back to the SDK when it leaves the window
    }

    // MARK: native ads

    /// Draws a native ad inside the rectangle (Unity screen pixels, origin top-left; `screenW` x `screenH` is Unity's screen size so the pixels can be
    /// turned into points). The answer is SHOWN once the ad is on screen, NO_AD when none could be loaded. A second call for the same key replaces the first.
    static func showNative(_ key: String, x: Int32, y: Int32, w: Int32, h: Int32, screenW: Int32, screenH: Int32, token: Int32) {
        let once = Once(token)
        Presenter.onMain {
            guard AdsKitIos.shared.enabled else { once.answer(skipped); return }
            guard !removeAds else { once.answer(adsDisabled); return }
            guard w > 0, h > 0, let root = rootView() else { once.answer(failed); return }
            removeNative(key)
            let container = UIView(frame: pointRect(root, x, y, w, h, screenW, screenH))
            container.clipsToBounds = true
            container.backgroundColor = .clear
            let slot = AdSlotView(kind: .native, placementKey: key)
            slot.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(slot)
            NSLayoutConstraint.activate([
                slot.topAnchor.constraint(equalTo: container.topAnchor),
                slot.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                slot.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                slot.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            ])
            let entry = NativeEntry(container: container, slot: slot)
            natives[key] = entry
            slot.onResult = { size in
                if size != nil { once.answer(shown) }
                else {
                    if natives[key] === entry { removeNative(key) }
                    once.answer(noAd)
                }
            }
            root.addSubview(container)
        }
    }

    static func updateNative(_ key: String, x: Int32, y: Int32, w: Int32, h: Int32, screenW: Int32, screenH: Int32) {
        Presenter.onMain {
            guard let entry = natives[key], let root = rootView() else { return }
            entry.container.frame = pointRect(root, x, y, w, h, screenW, screenH)
        }
    }

    static func hideNative(_ key: String) { Presenter.onMain { removeNative(key) } }

    // MARK: icon ads (Pentabit only)

    /// Draws a Pentabit icon ad inside the rectangle (same pixel rules as [showNative]); the icon sits at the top-left of it and keeps its own size.
    /// `size`: 0 small (64 pt), 1 medium (96), 2 large (128). `animation`: 0 none, 1 shake, 2 wiggle, 3 bounce, 4 rotate, 5 pulse.
    /// The answer is SHOWN once the icon is on screen, NO_AD when none could be loaded. A second call for the same key replaces the first.
    static func showIcon(_ key: String, x: Int32, y: Int32, w: Int32, h: Int32, screenW: Int32, screenH: Int32, size: Int32, animation: Int32, token: Int32) {
        let once = Once(token)
        Presenter.onMain {
            guard AdsKitIos.shared.enabled else { once.answer(skipped); return }
            guard !removeAds else { once.answer(adsDisabled); return }
            guard w > 0, h > 0, let root = rootView() else { once.answer(failed); return }
            removeIcon(key)
            let container = UIView(frame: pointRect(root, x, y, w, h, screenW, screenH))
            container.clipsToBounds = false
            container.backgroundColor = .clear
            let iconSize: IconAdSize = size == 2 ? .large : (size == 1 ? .medium : .small)
            let iconAnimation: IconAdAnimation
            switch animation {
            case 1: iconAnimation = .shake
            case 2: iconAnimation = .wiggle
            case 3: iconAnimation = .bounce
            case 4: iconAnimation = .rotate
            case 5: iconAnimation = .pulse
            default: iconAnimation = .none
            }
            let slot = AdSlotView(iconPlacementKey: key, size: iconSize, animation: iconAnimation)
            slot.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(slot)
            NSLayoutConstraint.activate([
                slot.topAnchor.constraint(equalTo: container.topAnchor),
                slot.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                slot.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                slot.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            ])
            let entry = NativeEntry(container: container, slot: slot)
            icons[key] = entry
            slot.onResult = { size in
                if size != nil { once.answer(shown) }
                else {
                    if icons[key] === entry { removeIcon(key) }
                    once.answer(noAd)
                }
            }
            root.addSubview(container)
        }
    }

    static func updateIcon(_ key: String, x: Int32, y: Int32, w: Int32, h: Int32, screenW: Int32, screenH: Int32) {
        Presenter.onMain {
            guard let entry = icons[key], let root = rootView() else { return }
            entry.container.frame = pointRect(root, x, y, w, h, screenW, screenH)
        }
    }

    static func hideIcon(_ key: String) { Presenter.onMain { removeIcon(key) } }

    private static func removeIcon(_ key: String) {
        guard let entry = icons.removeValue(forKey: key) else { return }
        entry.slot.onResult = nil
        entry.container.removeFromSuperview() // the slot releases its ad when it leaves the window
    }

    /// Warms up the placement's ads (its native and interstitial) so the next show is quick.
    static func preloadNative(_ key: String) {
        Presenter.onMain { if AdsKitIos.shared.enabled && !removeAds { AdsKitSDK.preload(key) } }
    }

    private static func removeNative(_ key: String) {
        guard let entry = natives.removeValue(forKey: key) else { return }
        entry.slot.onResult = nil
        entry.container.removeFromSuperview() // the slot releases its ad when it leaves the window
    }

    // MARK: helpers

    /// The view the overlays live in: the root view controller's view of the key window (Unity's view), not a view controller an ad presented on top.
    private static func rootView() -> UIView? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap { $0.windows }.first(where: { $0.isKeyWindow }) ?? scenes.flatMap { $0.windows }.first
        return window?.rootViewController?.view
    }

    /// Unity's screen pixels to UIKit points. Unity's pixel size may be smaller than the native one (resolution scaling), so use its own screen size.
    private static func pointRect(_ root: UIView, _ x: Int32, _ y: Int32, _ w: Int32, _ h: Int32, _ screenW: Int32, _ screenH: Int32) -> CGRect {
        let sx: CGFloat = screenW > 0 ? root.bounds.width / CGFloat(screenW) : 1 / UIScreen.main.nativeScale
        let sy: CGFloat = screenH > 0 ? root.bounds.height / CGFloat(screenH) : sx
        return CGRect(x: CGFloat(x) * sx, y: CGFloat(y) * sy, width: CGFloat(w) * sx, height: CGFloat(h) * sy)
    }
}

// MARK: - C functions

private func swiftString(_ p: UnsafePointer<CChar>?) -> String { p.map { String(cString: $0) } ?? "" }

@_cdecl("appskit_set_callback")
public func appskit_set_callback(_ cb: AppsKitUnityCallback?) { UnityBridge.callback = cb }

@_cdecl("appskit_initialize")
public func appskit_initialize(_ mode: Int32, _ isDebug: Int32, _ firstScreenKey: UnsafePointer<CChar>?, _ loadingMessage: UnsafePointer<CChar>?,
                               _ minFetchSec: Int64, _ appVersion: UnsafePointer<CChar>?, _ token: Int32) {
    UnityBridge.initialize(mode: mode, isDebug: isDebug != 0, first: swiftString(firstScreenKey), loading: swiftString(loadingMessage),
                           minFetchSec: minFetchSec, appVersion: swiftString(appVersion), token: token)
}

@_cdecl("appskit_set_remove_ads")
public func appskit_set_remove_ads(_ value: Int32) { UnityBridge.setRemoveAds(value != 0) }

@_cdecl("appskit_command")
public func appskit_command(_ name: UnsafePointer<CChar>?, _ args: UnsafePointer<CChar>?) { UnityBridge.command(swiftString(name), swiftString(args)) }

/// Copies the answer into `buffer` when it fits (answer length < capacity) and always returns the answer length in bytes, so the caller can retry with a bigger buffer.
@_cdecl("appskit_query")
public func appskit_query(_ name: UnsafePointer<CChar>?, _ args: UnsafePointer<CChar>?, _ buffer: UnsafeMutablePointer<CChar>?, _ capacity: Int32) -> Int32 {
    let bytes = Array(UnityBridge.query(swiftString(name), swiftString(args)).utf8)
    if let buffer = buffer, Int(capacity) > bytes.count {
        for (i, b) in bytes.enumerated() { buffer[i] = CChar(bitPattern: b) }
        buffer[bytes.count] = 0
    }
    return Int32(bytes.count)
}

@_cdecl("appskit_call")
public func appskit_call(_ name: UnsafePointer<CChar>?, _ args: UnsafePointer<CChar>?, _ token: Int32) { UnityBridge.call(swiftString(name), swiftString(args), token: token) }

@_cdecl("appskit_load_interstitial")
public func appskit_load_interstitial(_ key: UnsafePointer<CChar>?) { UnityBridge.loadInterstitial(swiftString(key)) }

@_cdecl("appskit_show_interstitial")
public func appskit_show_interstitial(_ key: UnsafePointer<CChar>?, _ token: Int32) { UnityBridge.showInterstitial(swiftString(key), token: token) }

@_cdecl("appskit_load_rewarded")
public func appskit_load_rewarded(_ key: UnsafePointer<CChar>?) { UnityBridge.loadRewarded(swiftString(key)) }

@_cdecl("appskit_show_rewarded")
public func appskit_show_rewarded(_ key: UnsafePointer<CChar>?, _ token: Int32) { UnityBridge.showRewarded(swiftString(key), token: token) }

@_cdecl("appskit_preload_app_open")
public func appskit_preload_app_open() { UnityBridge.preloadAppOpen() }

@_cdecl("appskit_show_app_open")
public func appskit_show_app_open(_ token: Int32) { UnityBridge.showAppOpen(token: token) }

@_cdecl("appskit_show_banner")
public func appskit_show_banner(_ key: UnsafePointer<CChar>?, _ position: Int32) { UnityBridge.showBanner(swiftString(key), position: position) }

@_cdecl("appskit_hide_banner")
public func appskit_hide_banner(_ key: UnsafePointer<CChar>?) { UnityBridge.hideBanner(swiftString(key)) }

@_cdecl("appskit_show_native")
public func appskit_show_native(_ key: UnsafePointer<CChar>?, _ x: Int32, _ y: Int32, _ w: Int32, _ h: Int32,
                                _ screenW: Int32, _ screenH: Int32, _ token: Int32) {
    UnityBridge.showNative(swiftString(key), x: x, y: y, w: w, h: h, screenW: screenW, screenH: screenH, token: token)
}

@_cdecl("appskit_update_native")
public func appskit_update_native(_ key: UnsafePointer<CChar>?, _ x: Int32, _ y: Int32, _ w: Int32, _ h: Int32, _ screenW: Int32, _ screenH: Int32) {
    UnityBridge.updateNative(swiftString(key), x: x, y: y, w: w, h: h, screenW: screenW, screenH: screenH)
}

@_cdecl("appskit_hide_native")
public func appskit_hide_native(_ key: UnsafePointer<CChar>?) { UnityBridge.hideNative(swiftString(key)) }

// ---- icon ads (Pentabit only) ----

@_cdecl("appskit_show_icon")
public func appskit_show_icon(_ key: UnsafePointer<CChar>?, _ x: Int32, _ y: Int32, _ w: Int32, _ h: Int32,
                              _ screenW: Int32, _ screenH: Int32, _ size: Int32, _ animation: Int32, _ token: Int32) {
    UnityBridge.showIcon(swiftString(key), x: x, y: y, w: w, h: h, screenW: screenW, screenH: screenH, size: size, animation: animation, token: token)
}

@_cdecl("appskit_update_icon")
public func appskit_update_icon(_ key: UnsafePointer<CChar>?, _ x: Int32, _ y: Int32, _ w: Int32, _ h: Int32, _ screenW: Int32, _ screenH: Int32) {
    UnityBridge.updateIcon(swiftString(key), x: x, y: y, w: w, h: h, screenW: screenW, screenH: screenH)
}

@_cdecl("appskit_hide_icon")
public func appskit_hide_icon(_ key: UnsafePointer<CChar>?) { UnityBridge.hideIcon(swiftString(key)) }

// ---- the game's own native layouts (iOS) ----

extension UnityBridge {
    /// Finds the compiled nib [name] in the app or in any framework bundle (Unity puts plugin resources in UnityFramework).
    static func nibBundle(_ name: String) -> Bundle? {
        for b in [Bundle.main] + Bundle.allBundles + Bundle.allFrameworks where b.path(forResource: name, ofType: "nib") != nil { return b }
        return nil
    }

    /// Registers the nib [nib] (a .xib whose root view is a NativeAdView with the asset outlets connected) under the JSON `local_id` [id],
    /// or as the default layout when [id] is empty. False when no nib of that name is in the app.
    static func registerNativeLayout(id: String, nib: String) -> Bool {
        guard let bundle = nibBundle(nib) else { NSLog("AppsKit: no nib '%@' in the app", nib); return false }
        let factory: () -> NativeAdView = {
            (UINib(nibName: nib, bundle: bundle).instantiate(withOwner: nil, options: nil).first as? NativeAdView) ?? NativeAdView()
        }
        if id.isEmpty { AdsKitNativeLayouts.registerDefault(factory: factory) } else { AdsKitNativeLayouts.register(id: id, factory: factory) }
        return true
    }
}

/// [id] empty = the default layout. Returns 1 when registered, 0 when the nib is not in the app.
@_cdecl("appskit_register_native_layout")
public func appskit_register_native_layout(_ id: UnsafePointer<CChar>?, _ nib: UnsafePointer<CChar>?) -> Int32 {
    UnityBridge.registerNativeLayout(id: swiftString(id), nib: swiftString(nib)) ? 1 : 0
}

// ---- paywalls (the game's own paywall screens, chosen by the paywall JSON) ----

/// (kind, handle, s1, s2, n1, n2). kind 1 launch (handle = session, s1 = paywallId, s2 = screenKey, n1 = reportingId, n2 = usedDefault);
/// 2 show failed (handle = request token, s1 = reason); 3 load answered (handle = request token, n1 = 1 ready); 4 show accepted (handle = request token).
/// The strings are only valid during the call.
public typealias AppsKitPaywallCallback = @convention(c) (Int32, Int32, UnsafePointer<CChar>?, UnsafePointer<CChar>?, Int32, Int32) -> Void

extension UnityBridge {
    static var paywallCallback: AppsKitPaywallCallback?
    private static let paywallLock = NSLock()
    private static var paywallSessions: [Int32: PaywallHandle] = [:]
    private static var nextPaywallHandle: Int32 = 0

    /// The SDK decided a paywall shows (main thread): keep the session and tell the game.
    static func launchPaywall(_ session: PaywallHandle) {
        guard let cb = paywallCallback else { session.closed(); return } // nobody to open it: never leave the gap blocked
        paywallLock.lock(); nextPaywallHandle += 1; let handle = nextPaywallHandle; paywallSessions[handle] = session; paywallLock.unlock()
        session.paywallId.withCString { pid in
            session.screenKey.withCString { key in
                cb(1, handle, pid, key, Int32(session.reportingId), session.usedDefault ? 1 : 0)
            }
        }
    }

    /// Empty [id] registers the default paywall.
    static func registerPaywall(id: String) {
        if id.isEmpty { AdsKitSDK.registerDefaultPaywall { launchPaywall($0) } } else { AdsKitSDK.registerPaywall(id: id) { launchPaywall($0) } }
    }

    static func loadPaywall(_ key: String, token: Int32) {
        Presenter.onMain {
            let ready = AdsKitSDK.loadPaywall(screenKey: key)
            paywallCallback?(3, token, nil, nil, ready ? 1 : 0, 0)
        }
    }

    static func showPaywall(_ key: String, withoutDelay: Bool, token: Int32) {
        Presenter.onMain {
            let fail: (String) -> Void = { reason in reason.withCString { paywallCallback?(2, token, $0, nil, 0, 0) } }
            let shown = withoutDelay ? AdsKitSDK.showPaywallWithoutDelay(screenKey: key, onFailedToShow: fail)
                                     : AdsKitSDK.showPaywall(screenKey: key, onFailedToShow: fail)
            if shown { paywallCallback?(4, token, nil, nil, 0, 0) }
        }
    }

    static func paywallSession(_ handle: Int32) -> PaywallHandle? {
        paywallLock.lock(); defer { paywallLock.unlock() }
        return paywallSessions[handle]
    }

    static func endPaywallSession(_ handle: Int32) -> PaywallHandle? {
        paywallLock.lock(); defer { paywallLock.unlock() }
        return paywallSessions.removeValue(forKey: handle)
    }
}

@_cdecl("appskit_set_paywall_callback")
public func appskit_set_paywall_callback(_ cb: AppsKitPaywallCallback?) { UnityBridge.paywallCallback = cb }

/// [id] empty = the default paywall. Returns 1 when registered. Call after the SDK is ready.
@_cdecl("appskit_register_paywall")
public func appskit_register_paywall(_ id: UnsafePointer<CChar>?) -> Int32 {
    Presenter.onMain { UnityBridge.registerPaywall(id: swiftString(id)) }
    return 1
}

@_cdecl("appskit_load_paywall")
public func appskit_load_paywall(_ key: UnsafePointer<CChar>?, _ token: Int32) { UnityBridge.loadPaywall(swiftString(key), token: token) }

@_cdecl("appskit_show_paywall")
public func appskit_show_paywall(_ key: UnsafePointer<CChar>?, _ withoutDelay: Int32, _ token: Int32) {
    UnityBridge.showPaywall(swiftString(key), withoutDelay: withoutDelay != 0, token: token)
}

@_cdecl("appskit_paywall_shown")
public func appskit_paywall_shown(_ handle: Int32) { Presenter.onMain { UnityBridge.paywallSession(handle)?.shown() } }

@_cdecl("appskit_paywall_cta")
public func appskit_paywall_cta(_ handle: Int32, _ sku: UnsafePointer<CChar>?, _ price: Double, _ hasPrice: Int32, _ currency: UnsafePointer<CChar>?) {
    let skuText = swiftString(sku), currencyText = swiftString(currency)
    Presenter.onMain {
        UnityBridge.paywallSession(handle)?.cta(sku: skuText.isEmpty ? nil : skuText, price: hasPrice != 0 ? price : nil, currency: currencyText.isEmpty ? nil : currencyText)
    }
}

@_cdecl("appskit_paywall_purchased")
public func appskit_paywall_purchased(_ handle: Int32, _ productId: UnsafePointer<CChar>?, _ transactionId: UnsafePointer<CChar>?, _ value: Double,
                                      _ currency: UnsafePointer<CChar>?, _ isSubscription: Int32, _ environment: UnsafePointer<CChar>?,
                                      _ receiptId: UnsafePointer<CChar>?, _ startDate: UnsafePointer<CChar>?, _ endDate: UnsafePointer<CChar>?) {
    let product = swiftString(productId), transaction = swiftString(transactionId), cur = swiftString(currency), env = swiftString(environment)
    let receipt = swiftString(receiptId), start = swiftString(startDate), end = swiftString(endDate)
    Presenter.onMain {
        UnityBridge.paywallSession(handle)?.purchased(
            productId: product, transactionId: transaction, value: value, currency: cur, isSubscription: isSubscription != 0,
            environment: env.isEmpty ? "unknown" : env, receiptId: receipt.isEmpty ? nil : receipt,
            startDate: start.isEmpty ? nil : start, endDate: end.isEmpty ? nil : end)
    }
}

/// Ends the session: starts the gap before the next automatic paywall.
@_cdecl("appskit_paywall_closed")
public func appskit_paywall_closed(_ handle: Int32) { Presenter.onMain { UnityBridge.endPaywallSession(handle)?.closed() } }

@_cdecl("appskit_preload_native")
public func appskit_preload_native(_ key: UnsafePointer<CChar>?) { UnityBridge.preloadNative(swiftString(key)) }
