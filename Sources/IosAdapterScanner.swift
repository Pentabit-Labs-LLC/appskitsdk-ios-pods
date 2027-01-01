#if ADSKIT_IN_SHARED_FRAMEWORK
import Shared
#else
import AdsKit
#endif
import Foundation
import GoogleMobileAds
import ObjectiveC

/// Finds the mediation adapters inside the app, for the status POST of a DEV build. No adapter list is kept here: every class of the Objective-C
/// runtime is looked at, so whatever the app links is reported.
///  - AdMob layer: classes that conform to `GADMediationAdapter` (Swift: `MediationAdapter`) and do not live in the Google Mobile Ads framework itself.
///    The version comes from `+adapterVersion` (major, minor, patch where patch = third number * 100 + fourth), shown as four numbers.
///  - MAX layer: classes that conform to `MAAdapter` and whose name ends with `MediationAdapter`. The version comes from the adapter's
///    `adapterVersion` string, read from an instance made with the shared `ALSdk` (found by name, so this file needs no AppLovin import).
/// Network names come from the SDK's shared table (`AdapterNetworks`); a class that matches none is reported under its own name.
/// Written against Google Mobile Ads SDK 12.x like `AdMobNetwork`; if a Swift name differs in your version, the compiler points at the line.
enum IosAdapterScanner {
    static let unknownVersion = "unknown"

    static func report() -> AdapterReport {
        var admob: [AdapterEntry] = []
        var max: [AdapterEntry] = []
        let admobProtocol = objc_getProtocol("GADMediationAdapter")
        let maxProtocol = objc_getProtocol("MAAdapter")
        for cls in allClasses() {
            let name = NSStringFromClass(cls)
            if let proto = admobProtocol, class_conformsToProtocol(cls, proto), !isGoogleMobileAds(cls) {
                admob.append(AdapterEntry(network: network(from: admobLabel(name), admobLayer: true, raw: name), version: admobVersion(cls)))
            } else if let proto = maxProtocol, name.hasSuffix("MediationAdapter"), class_conformsToProtocol(cls, proto) {
                max.append(AdapterEntry(network: network(from: maxLabel(name), admobLayer: false, raw: name), version: maxVersion(cls)))
            }
        }
        return AdapterReport(admob: unique(admob), max: unique(max), sdks: sdks())
    }

    /// Every id of `SdkIds`, each with whether the app has that SDK. Decided at build time with `canImport`, like the revenue sinks:
    /// the partner's module is there when the app has its pod. The ids are the ones of the SDK's `SdkIds` (written out here because Swift sees no constants);
    /// `pentabit_billing` is Android only, so it is always false here.
    static func sdks() -> [SdkEntry] {
        var added: Set<String> = []
        #if canImport(PentabitAds)
        added.insert("pentabit_ads")
        #endif
        #if canImport(PentabitAnalytics)
        added.insert("pentabit_analytics")
        #endif
        #if canImport(AdjustSdk)
        added.insert("adjust")
        #endif
        #if canImport(AppsFlyerLib)
        added.insert("appsflyer")
        #endif
        #if canImport(SolarEngineSDK)
        added.insert("solar_engine")
        #endif
        // A prebuilt package was compiled without the app's pods, so `canImport` cannot see them; the Objective-C runtime can, once the app links the pod.
        if NSClassFromString("Adjust") != nil { added.insert("adjust") }
        if NSClassFromString("AppsFlyerLib") != nil { added.insert("appsflyer") }
        if NSClassFromString("SolarEngineSDK") != nil { added.insert("solar_engine") }
        return SdkIds.shared.report(added: added, versions: sdkVersions(added))
    }

    /// The version of each SDK that is in the app, by id; an id missing here is reported as `unknown`. Every step is checked with `responds(to:)`, so a changed
    /// partner API only costs the version. Order: the SDK's own version call, then the version of the framework's bundle (a static pod is linked into the app,
    /// whose bundle is the main one: that is the app's version, not the SDK's, so it is not used).
    private static func sdkVersions(_ added: Set<String>) -> [String: String] {
        var out: [String: String] = [:]
        func put(_ id: String, _ value: String?) {
            guard added.contains(id), out[id] == nil, let v = clean(value) else { return }
            out[id] = v
        }
        if let cls = NSClassFromString("Adjust") {
            put("adjust", classString(cls, ["sdkVersion", "getSdkVersion"]) ?? bundleVersion(cls))
        }
        if let cls = NSClassFromString("AppsFlyerLib") {
            put("appsflyer", instanceString(cls, shared: ["shared", "sharedInstance"], getters: ["getSDKVersion", "sdkVersion"]) ?? bundleVersion(cls))
        }
        if let cls = NSClassFromString("SolarEngineSDK") {
            put("solar_engine", instanceString(cls, shared: ["sharedInstance", "shared"], getters: ["getSDKVersion", "sdkVersion", "version"]) ?? bundleVersion(cls))
        }
        #if canImport(PentabitAds)
        put("pentabit_ads", PentabitBackend.libraryVersion())
        #endif
        return out
    }

    private static func classString(_ cls: AnyClass, _ selectors: [String]) -> String? {
        guard let type = cls as? NSObject.Type else { return nil }
        for name in selectors {
            let sel = NSSelectorFromString(name)
            if type.responds(to: sel), let v = type.perform(sel)?.takeUnretainedValue() as? String { return v }
        }
        return nil
    }

    private static func instanceString(_ cls: AnyClass, shared: [String], getters: [String]) -> String? {
        guard let type = cls as? NSObject.Type else { return nil }
        for s in shared {
            let sharedSel = NSSelectorFromString(s)
            guard type.responds(to: sharedSel), let instance = type.perform(sharedSel)?.takeUnretainedValue() as? NSObject else { continue }
            for g in getters {
                let sel = NSSelectorFromString(g)
                if instance.responds(to: sel), let v = instance.perform(sel)?.takeUnretainedValue() as? String { return v }
            }
        }
        return nil
    }

    private static func bundleVersion(_ cls: AnyClass) -> String? {
        let bundle = Bundle(for: cls)
        guard bundle != Bundle.main else { return nil }
        return bundle.infoDictionary?["CFBundleShortVersionString"] as? String
    }

    private static func clean(_ raw: String?) -> String? {
        var v = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        for prefix in ["ios", "iOS"] where v.hasPrefix(prefix) { v = String(v.dropFirst(prefix.count)) }
        return (v.isEmpty || v.count > 40) ? nil : v
    }

    // MARK: classes

    private static func allClasses() -> [AnyClass] {
        let expected = objc_getClassList(nil, 0)
        guard expected > 0 else { return [] }
        let buffer = UnsafeMutablePointer<AnyClass>.allocate(capacity: Int(expected))
        defer { buffer.deallocate() }
        let count = objc_getClassList(AutoreleasingUnsafeMutablePointer<AnyClass>(buffer), expected)
        return (0..<Int(count)).map { buffer[$0] }
    }

    /// True for classes inside the Google Mobile Ads framework (its own classes may conform to the adapter protocol; they are not adapters of the app).
    private static func isGoogleMobileAds(_ cls: AnyClass) -> Bool {
        guard let image = class_getImageName(cls) else { return false }
        return String(cString: image).contains("GoogleMobileAds")
    }

    // MARK: names

    /// `GADMediationAdapterFacebook` / `GADMAdapterUnity` -> `facebook` / `unity`.
    private static func admobLabel(_ className: String) -> String {
        var n = className.split(separator: ".").last.map(String.init) ?? className
        for prefix in ["GADMediationAdapter", "GADMAdapter", "GADMediation", "GADM"] where n.hasPrefix(prefix) && n.count > prefix.count {
            n = String(n.dropFirst(prefix.count)); break
        }
        return n.lowercased()
    }

    /// `ALFacebookMediationAdapter` -> `facebook`.
    private static func maxLabel(_ className: String) -> String {
        var n = className.split(separator: ".").last.map(String.init) ?? className
        if n.hasPrefix("AL"), n.count > 2 { n = String(n.dropFirst(2)) }
        if n.hasSuffix("MediationAdapter") { n = String(n.dropLast("MediationAdapter".count)) }
        return n.lowercased()
    }

    private static func network(from label: String, admobLayer: Bool, raw: String) -> String {
        if let known = AdapterNetworks.shared.displayName(label: label, admobLayer: admobLayer) { return known }
        return label.isEmpty ? raw : label
    }

    private static func unique(_ list: [AdapterEntry]) -> [AdapterEntry] {
        var seen = Set<String>()
        return list.filter { seen.insert("\($0.network)|\($0.version)").inserted }
    }

    // MARK: versions

    private static func admobVersion(_ cls: AnyClass) -> String {
        guard let adapter = cls as? MediationAdapter.Type else { return unknownVersion }
        let v = adapter.adapterVersion()
        return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion / 100).\(v.patchVersion % 100)"
    }

    private static func maxVersion(_ cls: AnyClass) -> String {
        if Thread.isMainThread { return maxVersionOnMain(cls) }
        var result = unknownVersion
        DispatchQueue.main.sync { result = maxVersionOnMain(cls) }
        return result
    }

    /// Makes an adapter with the shared `ALSdk` and reads its `adapterVersion`; every step is checked with `responds(to:)` so a changed AppLovin API gives "unknown".
    private static func maxVersionOnMain(_ cls: AnyClass) -> String {
        guard let sdkClass = NSClassFromString("ALSdk") as? NSObject.Type,
              sdkClass.responds(to: NSSelectorFromString("shared")),
              let sdk = sdkClass.perform(NSSelectorFromString("shared"))?.takeUnretainedValue(),
              let adapterClass = cls as? NSObject.Type,
              adapterClass.responds(to: NSSelectorFromString("alloc")),
              let raw = adapterClass.perform(NSSelectorFromString("alloc"))?.takeUnretainedValue() as? NSObject,
              raw.responds(to: NSSelectorFromString("initWithSdk:")),
              let adapter = raw.perform(NSSelectorFromString("initWithSdk:"), with: sdk)?.takeUnretainedValue() as? NSObject,
              adapter.responds(to: NSSelectorFromString("adapterVersion")),
              let version = adapter.perform(NSSelectorFromString("adapterVersion"))?.takeUnretainedValue() as? String,
              !version.isEmpty else { return unknownVersion }
        return version
    }
}
