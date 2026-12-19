#if ADSKIT_IN_SHARED_FRAMEWORK
import Shared
#else
import AdsKit
#endif
import UIKit
import UserMessagingPlatform

/// Google UMP consent (GDPR / US states), the iOS counterpart of the Android consent manager.
/// Call App Tracking Transparency first if your app uses it (see `AdsKitBridge.requestTrackingAuthorization`), then `AdsKitIos.shared.gatherConsent()`.
public final class UmpConsent: NSObject, IosConsentSource {
    public override init() { super.init() }

    public func canRequestAdsAtLaunch() -> Bool {
        ConsentInformation.shared.canRequestAds
    }

    public func gather(isChildDirected: Bool, onDone: @escaping (KotlinBoolean) -> Void) {
        Presenter.onMain { self.attempt(isChildDirected: isChildDirected, retriesLeft: 4, onDone: onDone) }
    }

    /// Asks UMP for the consent state. When the update fails (typically no network yet right after the first launch, before iOS has let the app
    /// online) it tries again a few seconds later instead of giving up for the whole session.
    private func attempt(isChildDirected: Bool, retriesLeft: Int, onDone: @escaping (KotlinBoolean) -> Void) {
        let parameters = RequestParameters()
        parameters.isTaggedForUnderAgeOfConsent = isChildDirected
        ConsentInformation.shared.requestConsentInfoUpdate(with: parameters) { error in
            if error != nil, !ConsentInformation.shared.canRequestAds, retriesLeft > 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                    self.attempt(isChildDirected: isChildDirected, retriesLeft: retriesLeft - 1, onDone: onDone)
                }
                return
            }
            self.reportState(error: error)
            // A failed update is not fatal: stored consent (or a non-regulated region) may still allow requests.
            guard let vc = Presenter.topViewController() else {
                onDone(.of(ConsentInformation.shared.canRequestAds))
                return
            }
            ConsentForm.loadAndPresentIfRequired(from: vc) { _ in
                onDone(.of(ConsentInformation.shared.canRequestAds))
            }
        }
    }

    /// Logs what UMP found; warns when no consent message is published for the app in the AdMob dashboard (Privacy & messaging).
    private func reportState(error: Error?) {
        let info = ConsentInformation.shared
        let status: String
        switch info.consentStatus {
        case .notRequired: status = "NOT_REQUIRED"
        case .required: status = "REQUIRED"
        case .obtained: status = "OBTAINED"
        default: status = "UNKNOWN"
        }
        let region: String?
        if #available(iOS 16, *) { region = Locale.current.region?.identifier } else { region = Locale.current.regionCode }
        AdsKitIos.shared.reportConsentState(status: status, formAvailable: info.formStatus == .available, canRequestAds: info.canRequestAds,
                                            regionCode: region, error: error?.localizedDescription)
    }

    public func privacyOptionsRequired() -> Bool {
        ConsentInformation.shared.privacyOptionsRequirementStatus == .required
    }

    public func showPrivacyOptions() {
        Presenter.onMain {
            guard let vc = Presenter.topViewController() else { return }
            ConsentForm.presentPrivacyOptionsForm(from: vc) { _ in }
        }
    }
}
