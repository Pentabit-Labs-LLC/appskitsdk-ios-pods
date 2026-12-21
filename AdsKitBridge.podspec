# AppsKit SDK for iOS: the Swift layer (AdMob, AppLovin MAX, consent, Firebase, attribution) compiled in the app with the app's own vendor pod versions.
#
# Native iOS app:   pod 'AdsKitEngine', :git => REPO, :tag => VERSION
#                   pod 'AdsKitBridge', :git => REPO, :tag => VERSION, :subspecs => ['Core', 'Pentabit', 'AppsFlyer', 'Adjust', 'Solar']
# Kotlin / Compose Multiplatform app (the engine is inside the app's own Kotlin framework, named Shared):
#                   pod 'AdsKitBridge', :git => REPO, :tag => VERSION, :subspecs => ['CmpBridge', 'Pentabit', ...]
Pod::Spec.new do |s|
  s.name         = 'AdsKitBridge'
  s.version      = '10.0.4.7'
  s.summary      = 'AppsKit ads SDK for iOS (AdMob, AppLovin MAX, consent, remote config, reporting).'
  s.homepage     = 'https://www.pentabitlabs.com/'
  s.license      = { :type => 'Proprietary', :text => 'Copyright Pentabit Labs. All rights reserved.' }
  s.author       = { 'Pentabit Labs' => 'support@pentabitlabs.com' }
  s.source       = { :git => 'https://github.com/Pentabit-Labs-LLC/appskitsdk-ios-pods.git', :tag => s.version.to_s }
  s.platform     = :ios, '15.0'
  s.swift_version = '5.9'
  s.static_framework = true
  s.default_subspecs = 'Core'

  # Native iOS apps: Swift bridge + the prebuilt engine.
  s.subspec 'Core' do |c|
    c.source_files = 'Sources/*.swift'
    c.dependency 'AdsKitEngine', s.version.to_s
    c.dependency 'Google-Mobile-Ads-SDK', '~> 13.0'
    c.dependency 'GoogleUserMessagingPlatform', '~> 3.0'
    c.dependency 'AppLovinSDK', '~> 13.0'
    c.dependency 'FirebaseCore'
    c.dependency 'FirebaseRemoteConfig'
    c.dependency 'FirebaseAnalytics'
    c.frameworks = 'UIKit', 'SwiftUI', 'StoreKit', 'AppTrackingTransparency', 'AdSupport', 'Network'
  end

  # Kotlin / Compose Multiplatform apps: the same Swift bridge, compiled against the app's own Kotlin framework (`Shared`). No second engine.
  s.subspec 'CmpBridge' do |c|
    c.source_files = 'Sources/*.swift'
    c.dependency 'Shared'
    c.dependency 'Google-Mobile-Ads-SDK', '~> 13.0'
    c.dependency 'GoogleUserMessagingPlatform', '~> 3.0'
    c.dependency 'AppLovinSDK', '~> 13.0'
    c.dependency 'FirebaseCore'
    c.dependency 'FirebaseRemoteConfig'
    c.dependency 'FirebaseAnalytics'
    c.frameworks = 'UIKit', 'SwiftUI', 'StoreKit', 'AppTrackingTransparency', 'AdSupport', 'Network'
    c.pod_target_xcconfig = { 'SWIFT_ACTIVE_COMPILATION_CONDITIONS' => '$(inherited) ADSKIT_IN_SHARED_FRAMEWORK' }
  end

  # Optional partners: the bridge compiles a partner's sink only when its module is visible, which these subspecs make so.
  s.subspec 'Pentabit' do |p|
    p.dependency 'PentabitAds'
  end
  s.subspec 'AppsFlyer' do |p|
    p.dependency 'AppsFlyerFramework', '~> 7.0'
  end
  s.subspec 'Adjust' do |p|
    p.dependency 'Adjust', '~> 5.0'
  end
  s.subspec 'Solar' do |p|
    p.dependency 'SolarEngineSDKiOSInter'
  end
end
