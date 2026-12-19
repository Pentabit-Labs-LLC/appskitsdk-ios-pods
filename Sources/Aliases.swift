#if ADSKIT_IN_SHARED_FRAMEWORK
import Shared
public typealias AdFormat = Shared.AdFormat
#else
import AdsKit
public typealias AdFormat = AdsKit.AdFormat
#endif

// Google Mobile Ads 12 also declares a type named `AdFormat`. Without this alias, every bare `AdFormat` in the bridge files is "ambiguous";
// a declaration in the module itself wins over the imported ones, so the Kotlin type is the one used.
