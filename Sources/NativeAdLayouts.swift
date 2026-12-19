#if ADSKIT_IN_SHARED_FRAMEWORK
import Shared
#else
import AdsKit
#endif
import GoogleMobileAds
import UIKit

/// Lets the app use its own native ad designs instead of the SDK's template, chosen by the JSON `type` and `local_id` of the placement.
/// The portal assigns an ID to each design; the design itself stays in the app. The JSON then sends:
///   - `type` "local" (or missing) with `local_id` "23": the view registered under ID 23 with `register(id:)`.
///   - `type` "aks", an empty `local_id`, or one nothing is registered under: the view set with `registerDefault`, or the SDK's own template when the app set none.
/// A missing view never leaves the slot empty: the default, then the SDK template is used, and the log says why.
///
/// Register a factory that returns an (empty) `NativeAdView` whose subviews are connected to the standard asset outlets, once at start-up:
///
///     AdsKitNativeLayouts.registerDefault { MyNativeCardView() }                // every native placement without a registered local design
///     AdsKitNativeLayouts.register(id: 23) { MyBigNativeView() }                // local_id "23" (type local) in the JSON
///
/// The view can be written in code or loaded from a nib (`Bundle.main.loadNibNamed("MyNative", owner: nil)?.first as! NativeAdView`).
/// In the view, set whichever of these you have: `headlineView` (UILabel), `bodyView` (UILabel), `callToActionView` (UIButton or UILabel),
/// `iconView` (UIImageView), `mediaView` (MediaView), `advertiserView`, `storeView`, `priceView` (UILabel), `starRatingView` (UILabel).
/// The SDK fills them and then assigns the ad. Missing assets are hidden. Google's native ad rules are yours to keep in the design:
/// MediaView at least 120 x 120 pt, an icon of at least 32 pt, the "Ad" badge visible, nothing covering the AdChoices corner,
/// and no cropping or stretching of the media.
///
/// Used for AdMob native ads. A native ad that comes from AppLovin MAX keeps the SDK's template.
public enum AdsKitNativeLayouts {
    private static var byId: [String: () -> NativeAdView] = [:]
    /// A layout the host passed for one placement in the call itself (the v9 compatibility `showNative(res:)`): it wins over the JSON.
    private static var explicit: [String: () -> NativeAdView] = [:]
    private static var fallback: (() -> NativeAdView)?

    /// Assigns your view to the portal's template [id] (the JSON sends it as `local_id`). A second call for the same ID replaces it.
    public static func register(id: String, factory: @escaping () -> NativeAdView) { byId[id.trimmingCharacters(in: .whitespaces)] = factory }
    public static func register(id: Int, factory: @escaping () -> NativeAdView) { register(id: String(id), factory: factory) }

    /// The view for every native placement without a registered local design (type aks, no `local_id`, or an unregistered one).
    public static func registerDefault(factory: @escaping () -> NativeAdView) { fallback = factory }

    @available(*, unavailable, renamed: "register(id:factory:)", message: "Layouts are now chosen by the JSON native_id, not by screen key: register them under the portal's template ID.")
    public static func register(placementKey: String, factory: @escaping () -> NativeAdView) {}

    static func registerExplicit(placementKey: String, factory: @escaping () -> NativeAdView) { explicit[placementKey] = factory }

    /// A bound view of the app's layout for the placement, or nil when the SDK's own template is to be used.
    /// [templateId] is the placement's `local_id` and [local] is true when its `type` is local.
    static func makeView(for placementKey: String, templateId: String?, local: Bool, ad: NativeAd) -> NativeAdView? {
        let factory: (() -> NativeAdView)?
        if let own = explicit[placementKey] {
            factory = own
        } else if local, let id = templateId, let registered = byId[id] {
            factory = registered
        } else {
            if local { AdsKitIos.shared.nativeTemplateMissing(placementKey: placementKey, templateId: templateId, usedDefault: fallback != nil) }
            factory = fallback
        }
        guard let factory else { return nil }
        let view = factory()
        bind(ad, to: view)
        return view
    }

    /// Fills the asset views of the app's layout and gives the ad to the `NativeAdView` (last, as AdMob requires).
    static func bind(_ ad: NativeAd, to view: NativeAdView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        fill(view.headlineView, text: ad.headline)
        fill(view.bodyView, text: ad.body)
        fill(view.advertiserView, text: ad.advertiser)
        fill(view.storeView, text: ad.store)
        fill(view.priceView, text: ad.price)
        fill(view.callToActionView, text: ad.callToAction)
        view.callToActionView?.isUserInteractionEnabled = false // the ad view handles the tap

        if let icon = view.iconView as? UIImageView {
            icon.image = ad.icon?.image
            icon.isHidden = ad.icon == nil
        }
        if let stars = view.starRatingView {
            if let rating = ad.starRating, let label = stars as? UILabel {
                label.text = String(format: "%.1f ★", rating.doubleValue)
                label.isHidden = false
            } else {
                stars.isHidden = true
            }
        }
        if let media = view.mediaView {
            media.mediaContent = ad.mediaContent
            media.isHidden = !ad.mediaContent.hasVideoContent && ad.images?.isEmpty != false
        }
        view.nativeAd = ad // must be last
    }

    private static func fill(_ asset: UIView?, text: String?) {
        guard let asset else { return }
        if let label = asset as? UILabel { label.text = text }
        else if let button = asset as? UIButton { button.setTitle(text, for: .normal) }
        asset.isHidden = text == nil
    }
}
