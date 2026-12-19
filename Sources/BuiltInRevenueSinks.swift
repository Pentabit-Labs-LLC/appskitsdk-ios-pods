#if ADSKIT_IN_SHARED_FRAMEWORK
import Shared
#else
import AdsKit
#endif
import FirebaseAnalytics
import Foundation
#if canImport(AppsFlyerLib)
import AppsFlyerLib
#endif
#if canImport(AdjustSdk)
import AdjustSdk
#endif
#if canImport(SolarEngineSDK)
import SolarEngineSDK
#endif

/// Revenue sinks the package provides itself, the iOS counterpart of the Android `BuiltInSinks`. Each one is switched on from the JSON
/// (`MMP_CONFIGURATIONS.<NAME>`: `REPORT_AD_REV` / `REPORT_IAP_REV`). The partner SDKs are not dependencies of this package: AppsFlyer and Adjust
/// are only compiled in when the app has their library (CocoaPods `AppsFlyerFramework`, `Adjust`); without it the entry in the JSON is
/// reported in the log as "no support" and nothing else changes. A sink the app passes to `AdsKitDefaultHost(revenueSinks:)` for the same
/// partner wins.
enum BuiltInRevenueSinks {
    /// The partners whose integration was compiled into this build (the app, or the package, had the partner's module when it was built).
    static var compiledPartners: Set<String> {
        var set: Set<String> = ["FIREBASE"]
        #if canImport(AppsFlyerLib)
        set.insert("APPSFLYER")
        #endif
        #if canImport(AdjustSdk)
        set.insert("ADJUST")
        #endif
        #if canImport(SolarEngineSDK)
        set.insert("SOLAR_ENGINE")
        #endif
        return set
    }

    static func merge(hostSinks: [RevenueSink], isDebug: @escaping () -> Bool) -> [RevenueSink] {
        let provided = Set(hostSinks.map { $0.mmp.uppercased() })
        var extra: [RevenueSink] = []
        if !provided.contains("FIREBASE") { extra.append(FirebaseAdImpressionSink()) }
        #if canImport(PentabitAds)
        if !provided.contains("PENTABITADS") { extra.append(PentabitActionSink()) } // not switched by the JSON: advertisers are billed on these actions
        #endif
        #if canImport(AppsFlyerLib)
        if !provided.contains("APPSFLYER") { extra.append(AppsFlyerRevenueSink(isDebug: isDebug)) }
        #endif
        #if canImport(AdjustSdk)
        if !provided.contains("ADJUST") { extra.append(AdjustRevenueSink(isDebug: isDebug)) }
        #endif
        #if canImport(SolarEngineSDK)
        if !provided.contains("SOLAR_ENGINE") { extra.append(SolarRevenueSink(mmp: "SOLAR_ENGINE", isDebug: isDebug)) }
        // Some configs name the entry "SOLAR"; accept it too (only the entry present in the JSON is ever started).
        if !provided.contains("SOLAR") { extra.append(SolarRevenueSink(mmp: "SOLAR", isDebug: isDebug)) }
        #endif
        return hostSinks + extra
    }
}

/// The words the previous AppsKit SDK used when it reported revenue, so existing dashboards and filters keep working.
enum RevenueWords {
    static func format(_ event: AdRevenueEvent) -> String { event.format.name.lowercased() }
    static func legacyMediator(_ event: AdRevenueEvent) -> String {
        switch event.mediator { case "max": return "appLovin"; case "pentabitads": return "pentabit"; default: return "adMob" }
    }
    static func network(_ event: AdRevenueEvent) -> String {
        if let source = event.sourceNetwork, !source.isEmpty { return source }
        return legacyMediator(event)
    }
    /// ISO 4217 code, or nil when it is not 3 letters (a wrong code would put the amount in the wrong currency, so it is not sent).
    static func currency(_ code: String) -> String? {
        let c = code.trimmingCharacters(in: .whitespaces).uppercased()
        return c.count == 3 ? c : nil
    }
}

/// `MMP_CONFIGURATIONS.FIREBASE`: the standard Firebase `ad_impression` event for AppLovin MAX impressions (AdMob impressions are already
/// logged for Firebase through the AdMob SDK), same as the Android SDK.
final class FirebaseAdImpressionSink: NSObject, RevenueSink {
    let mmp = "FIREBASE"
    func hasCredentials(settings: MmpSettings) -> Bool { true }
    func configure(settings: MmpSettings) {}
    func onIapRevenue(event: IapRevenueEvent, settings: MmpSettings) {}

    func onAdRevenue(event: AdRevenueEvent) {
        guard event.mediator != "admob" else { return } // AdMob impressions are already logged for Firebase by the AdMob SDK; MAX and Pentabit are not
        Analytics.logEvent(AnalyticsEventAdImpression, parameters: [
            AnalyticsParameterAdPlatform: RevenueWords.legacyMediator(event),
            AnalyticsParameterAdUnitName: event.adUnitId,
            AnalyticsParameterAdSource: RevenueWords.network(event),
            AnalyticsParameterAdFormat: RevenueWords.format(event),
            AnalyticsParameterCurrency: event.currencyCode,
            AnalyticsParameterValue: event.value,
        ])
    }
}

private func opt<T>(_ value: T?) -> T? { value }

#if canImport(AppsFlyerLib)
/// `MMP_CONFIGURATIONS.APPSFLYER`: `key` = the AppsFlyer dev key, `token` = the numeric Apple app id (AppsFlyer on iOS needs both).
/// Ad revenue goes through `logAdRevenue` (AppsFlyer SDK 6.15+); purchases as `af_purchase` / `af_subscription`.
/// Starts once, waiting up to 60 s for the App Tracking answer so the first launch can be attributed with the IDFA.
final class AppsFlyerRevenueSink: NSObject, RevenueSink {
    let mmp = "APPSFLYER"
    private let isDebug: () -> Bool
    private var started = false
    init(isDebug: @escaping () -> Bool) { self.isDebug = isDebug }

    func hasCredentials(settings: MmpSettings) -> Bool { !settings.key.isEmpty } // dev key; the Apple app id (token) is needed for attribution, see configure

    func configure(settings: MmpSettings) {
        DispatchQueue.main.async { [self] in
            guard !started else { return }
            started = true
            let af = AppsFlyerLib.shared()
            // SDK 7: key and Apple app id go in together (an empty app id: AppsFlyer logs an error and cannot attribute installs; put the numeric App Store id in `token`).
            af.initialize(devKey: settings.key, appId: settings.token)
            af.isDebug = isDebug()
            af.waitForATTUserAuthorization(timeoutInterval: 60)
            af.start()
        }
    }

    func onAdRevenue(event: AdRevenueEvent) {
        guard started, let currency = RevenueWords.currency(event.currencyCode) else { return }
        let mediation: MediationNetworkType = event.mediator == "max" ? .applovinMax : (event.mediator == "pentabitads" ? .custom : .googleAdMob)
        let data = AFAdRevenueData(monetizationNetwork: RevenueWords.network(event), mediationNetwork: mediation,
                                   currencyIso4217Code: currency, eventRevenue: NSNumber(value: event.value))
        AppsFlyerLib.shared().logAdRevenue(data, additionalParameters: ["ad_unit": event.adUnitId, "ad_type": RevenueWords.format(event)])
    }

    func onIapRevenue(event: IapRevenueEvent, settings: MmpSettings) {
        guard started else { return }
        var values: [String: Any] = [
            "af_revenue": String(event.value), "af_currency": event.currencyCode, "af_content_id": event.productId, "af_quantity": 1,
            "af_product_id": event.productId, "af_transaction_id": event.transactionId,
            "purchase_environment": event.environment, "is_test_purchase": event.isTest,
        ]
        if let receipt = event.receiptId { values["af_receipt_id"] = receipt }
        if let start = event.startDate { values["af_event_start_date"] = start }
        if let end = event.endDate { values["af_event_end_date"] = end }
        AppsFlyerLib.shared().logEvent(name: event.isSubscription ? "af_subscription" : "af_purchase", values: values, completionHandler: nil)
    }
}
#endif

#if canImport(AdjustSdk)
/// `MMP_CONFIGURATIONS.ADJUST` (Adjust iOS SDK v5): `token` = the app token, `key` = optional purchase event token.
/// Sandbox environment in debug builds, production otherwise.
final class AdjustRevenueSink: NSObject, RevenueSink {
    let mmp = "ADJUST"
    private let isDebug: () -> Bool
    private var started = false
    init(isDebug: @escaping () -> Bool) { self.isDebug = isDebug }

    func hasCredentials(settings: MmpSettings) -> Bool { !settings.token.isEmpty }

    func configure(settings: MmpSettings) {
        DispatchQueue.main.async { [self] in
            guard !started else { return }
            let environment = isDebug() ? ADJEnvironmentSandbox : ADJEnvironmentProduction
            guard let config = opt(ADJConfig(appToken: settings.token, environment: environment)) else { return }
            Adjust.initSdk(config)
            started = true
        }
    }

    func onAdRevenue(event: AdRevenueEvent) {
        guard started, let currency = RevenueWords.currency(event.currencyCode),
              let revenue = opt(ADJAdRevenue(source: event.mediator == "max" ? "applovin_max_sdk" : (event.mediator == "pentabitads" ? "pentabit_sdk" : "admob_sdk"))) else { return }
        revenue.setRevenue(event.value, currency: currency)
        revenue.setAdImpressionsCount(1)
        if let source = event.sourceNetwork, !source.isEmpty { revenue.setAdRevenueNetwork(source) }
        if !event.adUnitId.isEmpty { revenue.setAdRevenueUnit(event.adUnitId) }
        revenue.setAdRevenuePlacement(RevenueWords.format(event))
        Adjust.trackAdRevenue(revenue)
    }

    func onIapRevenue(event: IapRevenueEvent, settings: MmpSettings) {
        guard started, !settings.key.isEmpty, let currency = RevenueWords.currency(event.currencyCode),
              let purchase = opt(ADJEvent(eventToken: settings.key)) else { return }
        purchase.setRevenue(event.value, currency: currency)
        purchase.setDeduplicationId(event.transactionId)
        Adjust.trackEvent(purchase)
    }
}
#endif

#if canImport(SolarEngineSDK)
/// `MMP_CONFIGURATIONS.SOLAR_ENGINE` (pod `SolarEngineSDKiOSInter`, module `SolarEngineSDK`): `key` = the Solar app key.
/// Reports an ad impression (network, mediation platform, ad type, ad unit, eCPM = revenue x 1000, currency) and a purchase event, like Android.
/// Starts once (pre-init, then start), whichever of the "SOLAR_ENGINE" / "SOLAR" entries asks first.
final class SolarRevenueSink: NSObject, RevenueSink {
    let mmp: String
    private let isDebug: () -> Bool
    private static var started = false
    init(mmp: String, isDebug: @escaping () -> Bool) { self.mmp = mmp; self.isDebug = isDebug }

    func hasCredentials(settings: MmpSettings) -> Bool { !settings.key.isEmpty }

    func configure(settings: MmpSettings) {
        DispatchQueue.main.async { [self] in
            guard !Self.started else { return }
            Self.started = true
            let sdk = SolarEngineSDK.sharedInstance()
            sdk.preInit(withAppKey: settings.key) // without it Solar drops every event (error 101)
            let config = SEConfig()
            config.isDebugModel = isDebug()
            sdk.start(withAppKey: settings.key, config: config)
        }
    }

    /// Solar only knows its own platform names ("admob", "applovin", "facebook" ...). AdMob / MAX report their source as a display name
    /// ("AdMob Network", "AppLovin", "Meta Audience Network"), which Solar does not match, so map it to Solar's name.
    private static func solarPlatform(_ raw: String) -> String {
        let n = raw.lowercased()
        let map: [(String, String)] = [("admob", "admob"), ("google", "admob"), ("applovin", "applovin"), ("meta", "facebook"), ("facebook", "facebook"),
                                       ("pangle", "pangle"), ("mintegral", "mintegral"), ("vungle", "vungle"), ("liftoff", "vungle"), ("unity", "unity"),
                                       ("ironsource", "is"), ("chartboost", "chartboost"), ("fyber", "fyber"), ("dt exchange", "fyber"), ("inmobi", "inmobi")]
        for (needle, name) in map where n.contains(needle) { return name }
        return n
    }

    func onAdRevenue(event: AdRevenueEvent) {
        guard Self.started else {
            print("AKS Solar Engine: ad revenue dropped, the SDK is not started yet (needs MMP_CONFIGURATIONS key and REPORT_AD_REV true).")
            return
        }
        let model = SEAdImpressionEventAttribute()
        model.adNetworkPlatform = Self.solarPlatform(RevenueWords.network(event))
        model.mediationPlatform = event.mediator == "max" ? "max" : (event.mediator == "pentabitads" ? "pentabit" : "admob")
        let type: Int
        switch event.format.name.lowercased() {
        case "rewarded": type = 1
        case "app_open": type = 2
        case "interstitial": type = 3
        case "banner": type = 5
        case "native": type = 6
        default: type = 0
        }
        model.setValue(type, forKey: "adType") // NS_ENUM property: set by raw value
        model.adNetworkPlacementID = event.adUnitId
        model.ecpm = event.value * 1000
        model.currency = event.currencyCode
        model.rendered = true
        // Solar's SDK is not documented as thread-safe: send from the main thread like the start-up call.
        DispatchQueue.main.async { SolarEngineSDK.sharedInstance().trackAdImpression(withAttributes: model) }
    }

    func onIapRevenue(event: IapRevenueEvent, settings: MmpSettings) {
        guard Self.started else { return }
        let model = SEIAPEventAttribute()
        model.productID = event.productId
        model.productName = event.productId
        model.productCount = 1
        model.orderId = event.transactionId
        model.payAmount = event.value
        model.currencyType = event.currencyCode
        model.payType = SEIAPEventPayTypeApplePay
        model.setValue(1, forKey: "payStatus") // 1 = success
        model.failReason = ""
        SolarEngineSDK.sharedInstance().trackIAP(withAttributes: model)
    }
}
#endif
