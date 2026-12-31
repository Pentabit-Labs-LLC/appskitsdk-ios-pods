# The AppsKit Kotlin engine as a prebuilt static xcframework (device + simulator). Used by native iOS apps through AdsKitBridge/Core.
# Multiplatform apps do not use it: their own Kotlin framework already contains the engine.
Pod::Spec.new do |s|
  s.name         = 'AdsKitEngine'
  s.version      = '10.1.0.0'
  s.summary      = 'AppsKit ads engine for iOS (prebuilt).'
  s.homepage     = 'https://www.pentabitlabs.com/'
  s.license      = { :type => 'Proprietary', :text => 'Copyright Pentabit Labs. All rights reserved.' }
  s.author       = { 'Pentabit Labs' => 'support@pentabitlabs.com' }
  s.source       = { :http => 'https://github.com/Pentabit-Labs-LLC/appskitsdk-ios-pods/releases/download/10.1.0.0/AdsKit.xcframework.zip',
                     :type => :zip, :sha256 => 'f3c0f82f261af3bcb11319d40ae0fc7b70c6db51fc9207a0d253d0872c9da222' }
  s.platform     = :ios, '15.0'
  s.static_framework = true
  s.vendored_frameworks = 'AdsKit.xcframework'
end
