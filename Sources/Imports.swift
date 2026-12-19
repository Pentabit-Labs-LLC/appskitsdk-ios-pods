// Every file in this package starts with the same conditional import:
//
//   #if ADSKIT_IN_SHARED_FRAMEWORK
//   import Shared          // Compose Multiplatform / KMM app: the Kotlin code lives in the app's own framework (rename "Shared" to its name)
//   #else
//   import AdsKit          // native iOS app: the standalone AdsKit.xcframework
//   #endif
//
// For a Compose Multiplatform app copy these Swift files into the iOS target (instead of adding the package), add ADSKIT_IN_SHARED_FRAMEWORK to
// "Active Compilation Conditions" and change the module name in the import line of each file.
