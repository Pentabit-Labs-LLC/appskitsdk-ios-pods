#if ADSKIT_IN_SHARED_FRAMEWORK
import Shared
#else
import AdsKit
#endif
import Foundation

/// The ready-made host: AdMob + AppLovin MAX, UMP consent, Firebase Remote Config and Analytics, NWPathMonitor and the IDFA.
/// Subclass it to change a switch (`isDebug`, `isAdsFree`, ...), or build your own `IosAdsHost` from the pieces in this package.
open class AdsKitDefaultHost: IosAdsHost {
    private let adNetworks: [IosAdNetwork]
    private let consentSource = UmpConsent()
    private let remoteConfigSource = FirebaseRemoteConfigSource()
    private let connectivitySource = ConnectivityMonitor()
    private let analytics = FirebaseAnalyticsSink()
    private let idfa = AdvertisingIdProvider()
    private let loading: LoadingOverlay
    private let debug: Bool
    private let first: String?
    private let adsFree: () -> Bool
    private let extraRevenueSinks: [RevenueSink]

    /// - Parameters:
    ///   - isDebug: uses the DEV remote config key and turns console logging on.
    ///   - isAdsFree: return true for Pro / premium users: no ad is loaded or shown.
    ///   - firstScreenKey: placement key of the first screen, preloaded first.
    ///   - revenueSinks: your AppsFlyer / Adjust / Solar sinks (each is a `RevenueSink`; the JSON switches them on).
    public init(
        isDebug: Bool = false,
        isAdsFree: @escaping () -> Bool = { false },
        firstScreenKey: String? = nil,
        loadingMessage: String = "Loading ad…",
        revenueSinks: [RevenueSink] = [],
        includeMax: Bool = true,
        includePentabit: Bool = true
    ) {
        self.debug = isDebug
        self.adsFree = isAdsFree
        self.first = firstScreenKey
        self.loading = LoadingOverlay(message: loadingMessage)
        self.extraRevenueSinks = BuiltInRevenueSinks.merge(hostSinks: revenueSinks, isDebug: { isDebug })
        var networks: [IosAdNetwork] = includeMax ? [AdMobNetwork(), MaxNetwork()] : [AdMobNetwork()]
        #if canImport(PentabitAds)
        if includePentabit { networks.append(PentabitNetwork()) } // the JSON's AD_NETWORKS decides whether it is used
        #endif
        self.adNetworks = networks
        super.init()
    }

    open override var isDebug: Bool { debug }
    open override func isAdsFree() -> Bool { adsFree() }
    open override var remoteConfigMinFetchIntervalSec: Int64 { debug ? 0 : 3600 }
    open override var firstScreenKey: String? { first }
    open override var networks: [IosAdNetwork] { adNetworks }
    open override var consent: IosConsentSource? { consentSource }
    open override var remoteConfig: IosRemoteConfigSource? { remoteConfigSource }
    open override var connectivity: IosConnectivitySource? { connectivitySource }
    open override var analyticsSink: AnalyticsSink? { analytics }
    open override var revenueSinks: [RevenueSink] { extraRevenueSinks }
    open override var advertisingId: IosAdvertisingIdSource? { idfa }
    open override var loadingIndicator: LoadingIndicator { loading }

    /// The AdMob and MAX adapters found in the app, for the status POST of a DEV build (see `IosAdapterScanner`).
    open override func adapterReport() -> AdapterReport { IosAdapterScanner.report() }

    /// The app's own native layout for the placement's JSON `type` / `local_id` (registered with `AdsKitNativeLayouts`), or nil for the SDK template.
    open override func nativeView(handle: IosAdHandle, placementKey: String, templateId: String?, local: Bool) -> Any? {
        guard let native = handle as? NativeHandle else { return nil }
        if let existing = native.customView { return existing }
        guard let view = AdsKitNativeLayouts.makeView(for: placementKey, templateId: templateId, local: local, ad: native.nativeAd) else { return nil }
        native.useCustomView(view)
        return view
    }

    /// The server design of the placement's `native_id` (JSON `type` "aks"), drawn for an AdMob or a Pentabit native ad; nil leaves the ad to the fallback
    /// (the app's default layout, then the SDK template). A native ad from AppLovin MAX keeps the SDK's template.
    open override func nativeDesignView(handle: IosAdHandle, placementKey: String, design: NativeAdDesignSpec) -> Any? {
        if let native = handle as? NativeHandle {
            if let existing = native.customView { return existing }
            let view = ServerDesignAdMobView(design: design, ad: native.nativeAd)
            native.useCustomView(view)
            return view
        }
        #if canImport(PentabitAds)
        if let pentabit = handle as? PentabitNativeHandle { return pentabit.useDesign(design) }
        #endif
        return nil
    }
}
