#if ADSKIT_IN_SHARED_FRAMEWORK
import Shared
#else
import AdsKit
#endif
import FirebaseAnalytics
import FirebaseCore
import FirebaseRemoteConfig
import Foundation

/// Remote Config for the ads JSON. Needs `FirebaseApp.configure()` to have run (GoogleService-Info.plist in the app).
public final class FirebaseRemoteConfigSource: NSObject, IosRemoteConfigSource, IosRemoteConfigOrigin {
    public override init() { super.init() }

    /// True when the key's current value is the in-app default (remote_config_defaults.plist), not a value from Firebase. The SDK puts the default string the app
    /// passed (`defaultAdsConfig` / `defaultPaywallConfig`) before the plist value.
    public func isDefault(key: String) -> Bool {
        guard FirebaseApp.app() != nil else { return false }
        return RemoteConfig.remoteConfig().configValue(forKey: key).source == .default
    }

    public func fetch(minFetchIntervalSec: Int64, onResult: @escaping ([String: String]?, String?) -> Void) {
        guard FirebaseApp.app() != nil else {
            onResult(nil, "FirebaseApp.configure() has not run (is GoogleService-Info.plist in the app?)")
            return
        }
        let rc = RemoteConfig.remoteConfig()
        let settings = RemoteConfigSettings()
        settings.minimumFetchInterval = TimeInterval(minFetchIntervalSec)
        settings.fetchTimeout = 15
        rc.configSettings = settings
        // In-app defaults (remote_config_defaults.plist in the app bundle); used until the first fetch succeeds.
        rc.setDefaults(fromPlist: "remote_config_defaults")
        rc.fetchAndActivate { _, error in
            // Even a failed fetch reports what is already on the device (the last activated values), like the Android SDK.
            var values: [String: String] = [:]
            for key in rc.allKeys(from: .remote) + rc.allKeys(from: .default) {
                let text = rc.configValue(forKey: key).stringValue   // not optional in Firebase 11+
                if !text.isEmpty { values[key] = text }
            }
            onResult(values, error?.localizedDescription)
        }
    }
}

/// Screen / click events to Firebase Analytics.
public final class FirebaseAnalyticsSink: NSObject, AnalyticsSink {
    public override init() { super.init() }

    public func send(name: String, params: [String: Any]) {
        var cleaned: [String: Any] = [:]
        for (key, value) in params {
            switch value {
            case let number as NSNumber: cleaned[key] = number
            default: cleaned[key] = String(describing: value).prefix(100).description
            }
        }
        Analytics.logEvent(name, parameters: cleaned)
    }
}
