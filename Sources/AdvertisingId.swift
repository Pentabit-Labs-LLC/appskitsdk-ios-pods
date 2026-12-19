#if ADSKIT_IN_SHARED_FRAMEWORK
import Shared
#else
import AdsKit
#endif
import AdSupport
import AppTrackingTransparency

/// The IDFA, only when the user allowed tracking. Add `NSUserTrackingUsageDescription` to Info.plist.
public final class AdvertisingIdProvider: NSObject, IosAdvertisingIdSource {
    public override init() { super.init() }

    public func advertisingId() -> String? {
        guard ATTrackingManager.trackingAuthorizationStatus == .authorized else { return nil }
        return ASIdentifierManager.shared().advertisingIdentifier.uuidString
    }

    /// Asks for tracking permission (once the app is active). Call before consent and ad start-up.
    public static func requestTrackingAuthorization(_ done: @escaping () -> Void = {}) {
        guard ATTrackingManager.trackingAuthorizationStatus == .notDetermined else { done(); return }
        ATTrackingManager.requestTrackingAuthorization { _ in DispatchQueue.main.async(execute: done) }
    }
}
