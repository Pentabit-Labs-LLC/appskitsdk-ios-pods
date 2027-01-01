# AppsKit SDK v10: iOS integration guide (Swift / SwiftUI / UIKit)

Ads, consent, remote config, analytics and revenue reporting for native iOS apps. One Remote Config JSON decides which ads run, where, in what order and how often.

- **Version:** `10.1.0.1`
- **iOS:** 15.0 or higher, real devices and Apple-silicon simulators
- **Networks:** Google AdMob, AppLovin MAX, Pentabit Ads
- **Formats:** app open, interstitial, rewarded, banner, native, icon

**Analytics.** Ad, paywall and purchase events are reported to the Pentabit Analytics library, which the SDK starts and keys for you with `SETTINGS.ANALYTICS_KEY` from your config (no key, no reporting). Your own events: `PentabitActions.track(...)`. Nothing else to wire.

---

## 1. Install (CocoaPods)

```ruby
platform :ios, '15.0'
use_frameworks!

target 'MyApp' do
  pod 'AdsKitEngine', :git => 'https://github.com/Pentabit-Labs-LLC/appskitsdk-ios-pods.git', :tag => '10.1.0.1'
  pod 'AdsKitBridge', :git => 'https://github.com/Pentabit-Labs-LLC/appskitsdk-ios-pods.git', :tag => '10.1.0.1',
      :subspecs => ['Core', 'Pentabit', 'AppsFlyer', 'Adjust', 'Solar']     # keep only the partners you use
  pod 'PentabitAds', :git => 'https://github.com/Pentabit-Labs-LLC/pentabitads.git', :tag => '0.2.0.2'
  pod 'PentabitAnalytics', :git => 'https://github.com/Pentabit-Labs-LLC/pentabitads.git', :tag => 'analytics-0.3.0.1'
end
```

Then `pod install` and open the `.xcworkspace`. The pod brings AdMob, UMP, AppLovin MAX, Firebase Core, Remote Config and Analytics.

If you write the Podfile with static linkage (`use_frameworks! :linkage => :static`), pods that ship a dynamic framework must also be listed in the app target, or the app closes right after launch with `Library not loaded: @rpath/<Name>.framework/<Name>`:

```ruby
target 'MyApp' do
  # ... the lines above, then:
  pod 'AppLovinSDK'
  pod 'AdjustSignature'     # only when the Adjust subspec is used
end
```

## 2. Project settings

1. `Info.plist`: `GADApplicationIdentifier` (your AdMob iOS app id), `NSUserTrackingUsageDescription`, `SKAdNetworkItems` (Google's and AppLovin's lists), and `CADisableMinimumFrameDurationOnPhone` set to `YES` (required: some ads and paywalls are drawn with Compose, which aborts the app on an iPhone when this key is missing).
2. Add `GoogleService-Info.plist` (the iOS app of your Firebase project). Its bundle id must equal the app's bundle id.
3. Remote Config keys: `AKS_V2_IOS_DEV` (debug) and `AKS_V2_IOS_LIVE` (release). Publish the encrypted JSON from the AppsKit portal under them. The decryption key is derived from the **bundle id**.

## 3. Start the SDK

```swift
import AdsKitBridge
import FirebaseCore

@main
struct MyApp: App {
    init() {
        FirebaseApp.configure()
        AdsKitSDK.start(host: AdsKitDefaultHost(isDebug: isDebugBuild, firstScreenKey: "1_SPLASH"))
    }
    var body: some Scene { WindowGroup { RootView() } }
}

// when the first screen is visible: tracking permission first, then the consent form
AdvertisingIdProvider.requestTrackingAuthorization { AdsKitSDK.gatherConsent() }
```

Optional last resort for a launch where Firebase gives nothing (no internet, key not published): subclass the host and give only the encrypted `config` value (the text of the `config` field of the Remote Config value). The order is the Firebase value, then these strings, then your `remote_config_defaults.plist`. A default never replaces a saved config that is as new or newer.

```swift
final class MyHost: AdsKitDefaultHost {
    override var defaultAdsConfig: String? { DefaultConfigs.ads }
    override var defaultPaywallConfig: String? { DefaultConfigs.paywall }
}
```

`isDebug` selects the DEV key and test ads. `firstScreenKey` is warmed up first. Start is local: no network call blocks launch.

### AKS mode and placeholders (optional)

The SDK checks the app's subscription with the SDK server. In a **live** build it asks only when its saved answer has expired; in a **dev** build it asks on every launch and also sends the mediation adapters it finds in the app (with their versions) and your placeholders. By default a debug build is `dev` and a release build is `live`; override `aksMode` in your host subclass to decide yourself. Placeholders are your placement names in the format the backend expects, sent exactly as you give them:

```swift
AdsKitSDK.setPlaceholders(Placeholder.allCases.enumerated().map { "\($0.offset)_\($0.element.rawValue)" })   // before AdsKitSDK.start
```

`AdsKitDefaultHost` finds the AdMob and AppLovin MAX adapters itself; a host you build from scratch returns its own list from `adapterReport()`.

## 4. Ads

Every call takes a **placement key**: a number, an underscore and a name (`"4_HOME"`, `"4_HOME_BTN_BACK"`). It must exist in your AppsKit JSON; the JSON decides whether it is enabled, how often it shows and which networks serve it.

```swift
AdsKitSDK.preload("4_HOME")                                   // native + interstitial for the screen and its _BTN_ placements
AdsKitSDK.showInterstitial("4_HOME_BTN_BACK") { navigateBack() }   // the closure always runs, ad or not
AdsKitSDK.showRewarded("5_REWARD", onReward: { giveCoins() }, onFailed: { })
```

SwiftUI and UIKit slots:

```swift
NativeAdSlot("4_HOME")                                        // SwiftUI; collapses to zero height when there is no ad
BannerAdSlot("4_HOME_BANNER")
AdSlotView(kind: .native, placementKey: "4_HOME")             // UIKit
```

Load a placement ahead of time with `AdsKitSDK.loadInterstitial("4_HOME_BTN_BACK")` and `AdsKitSDK.loadRewarded("5_REWARD")`. A show never starts a request, so a rewarded ad must have been loaded first, and loaded again after every show. ```swift
AdsKitSDK.loadRewarded("5_REWARD") { ready in
    guard ready else { return }                    // false: no ad yet (try again later)
    AdsKitSDK.showRewarded("5_REWARD", onReward: { giveCoins() }, onFailed: { })
    AdsKitSDK.loadRewarded("5_REWARD")             // load the next one
}
// or: if await AdsKitSDK.loadRewardedReady("5_REWARD") { ... }
```

Load when the screen opens (or the user taps "Watch ad") and show from your own button once the ad has had a moment to load; the show itself reports `onFailed` when no ad was ready.

App open is off unless you enable it with the app-open calls of `AdsKitSDK` (cold start and return from the background); an ad that covers the app never counts as leaving it.

## 5. Events, taps and purchases

```swift
AdsKitSDK.logScreen(4, name: "Home")
AdsKitSDK.logClick(4, name: "SaveButton")          // also counts the tap
AdsKitSDK.reportPurchase(productId: ..., transactionId: ..., price: ..., currency: ..., isSubscription: true,
                         environment: "production", paywallId: "own_paywall")  // on iOS the transaction id is also the row token; purchaseToken is for Google Play
```

Count every intentional tap from the first screen on (the interstitial skip rules use it). Revenue goes to Adjust, AppsFlyer, Solar Engine and Firebase according to `MMP_CONFIGURATIONS` in your JSON; do not report the same revenue or start those SDKs yourself.

## 6. Ads-free users

Pass an `isAdsFree` closure when creating the host (`AdsKitDefaultHost(isAdsFree: { ... })`) that returns `true` for subscribers; every load and show checks it.

## 7. What differs from Android

- No ad-blocker check; the gate is the internet check only.
- Test ads: AdMob uses Google's demo units; MAX uses the device IDFA as a test device, so tracking must be allowed.
- IDFA is sent only when tracking is authorised; `device_id` is the identifier for vendor.
- Region comes from the device locale.

## 8. Common problems

| Symptom | Cause |
|---|---|
| Crash at launch, `Library not loaded` | Dynamic pod missing from the app target (section 1) |
| Link error about the vendor SDKs | Opened the `.xcodeproj` instead of the `.xcworkspace` |
| No ads, log says no config | `AKS_V2_IOS_*` key not published, or the JSON was encrypted for another bundle id |
| Rewarded shows nothing | It was not loaded before showing (section 4) |
| Simulator on an Intel Mac fails to link | The engine ships arm64 slices only: use a device or an Apple-silicon simulator |

Xcode console filter: `AKS`. Tags: `AKS_INIT`, `AKS_CONFIG`, `AKS_ADS`, `AKS_NETWORK`, `AKS_ERROR`.
