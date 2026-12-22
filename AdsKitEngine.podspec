# The AppsKit Kotlin engine as a prebuilt static xcframework (device + simulator). Used by native iOS apps through AdsKitBridge/Core.
# Multiplatform apps do not use it: their own Kotlin framework already contains the engine.
Pod::Spec.new do |s|
  s.name         = 'AdsKitEngine'
  s.version      = '10.0.5.3'
  s.summary      = 'AppsKit ads engine for iOS (prebuilt).'
  s.homepage     = 'https://www.pentabitlabs.com/'
  s.license      = { :type => 'Proprietary', :text => 'Copyright Pentabit Labs. All rights reserved.' }
  s.author       = { 'Pentabit Labs' => 'support@pentabitlabs.com' }
  s.source       = { :http => 'https://github.com/Pentabit-Labs-LLC/appskitsdk-ios-pods/releases/download/10.0.5.3/AdsKit.xcframework.zip',
                     :type => :zip, :sha256 => '04355772bde5ad35ccdd66ceb513668fcab81a8216d6c8f9e17d0f5cdc7a400a' }
  s.platform     = :ios, '15.0'
  s.static_framework = true
  s.vendored_frameworks = 'AdsKit.xcframework'
end
