#if ADSKIT_IN_SHARED_FRAMEWORK
import Shared
#else
import AdsKit
#endif
import Foundation
import UIKit

/// The app-facing calls for Pentabit Analytics (the actions only the app knows). Installs and retention are reported by the Pentabit library
/// itself. Purchases need no call from the app: `AdsKitSDK.reportPurchase` and the paywall `subscribed` event already reach Pentabit Analytics.
/// Without the PentabitAds pod every call is a no-op, so the same code builds with or without it.
public enum PentabitActions {
    public static func trackRegistration(method: String? = nil) {
        #if canImport(PentabitAds)
        PentabitBackend.trackRegistration(method: method)
        #endif
    }
    public static func trackTutorialComplete() {
        #if canImport(PentabitAds)
        PentabitBackend.trackTutorialComplete()
        #endif
    }
    public static func trackLevelReached(_ level: Int) {
        #if canImport(PentabitAds)
        PentabitBackend.trackLevelReached(level)
        #endif
    }
}

#if canImport(PentabitAds)

/// Pentabit ads as an `IosAdNetwork`, used exactly like AdMob and MAX: the JSON entry `ad_network: "pentabitads"` puts it in the chain and
/// the engine loads, caches, preloads and shows it the same way. Full-screen (interstitial, rewarded, app open), banner and native are
/// supported; native is drawn with the SDK's own card (`PentabitNativeCardView`), because Pentabit assets are image files and the app's
/// AdMob layouts cannot show them. The app key comes from `MEDIATION_CONFIGURATIONS.PENTABIT_APP_KEY`; a non-empty test list from the engine
/// means "not live", which starts Pentabit in debug (test ads).
public final class PentabitNetwork: NSObject, IosAdNetwork, IosCrossPromotionAware {
    public let network = "pentabitads"
    public private(set) var isReady = false
    private var started = false
    private var childDirected = false
    private var consentAllowsRequests = false
    fileprivate var paid: ((AdFormat, String, String?, KotlinDouble, String, String?) -> Void)?
    private var live: [ObjectIdentifier: AnyObject] = [:]

    public override init() { super.init() }

    public func setPaidListener(listener: @escaping (AdFormat, String, String?, KotlinDouble, String, String?) -> Void) { paid = listener }

    public func setCrossPromotionListener(listener: @escaping (AdFormat, String) -> Void) { PentabitCrossPromotion.listener = listener }

    public func start(idOrKey: String, childDirected: Bool, testDeviceIds: [String], onStarted: @escaping () -> Void, onFailed: @escaping (String) -> Void) {
        Presenter.onMain { [self] in
            if started { onStarted(); return }
            guard !idOrKey.isEmpty else { onFailed("The Pentabit app key is empty"); return }
            started = true
            self.childDirected = childDirected
            // The engine passes a marker in the test list when the SDK is not in live mode (see PENTABIT_DEBUG_MARKER).
            PentabitBackend.start(appKey: idOrKey, childDirected: childDirected, debug: !testDeviceIds.isEmpty)
            isReady = true
            applyConsent()
            onStarted()
        }
    }

    public func setConsentAllowsRequests(allowed: Bool) {
        consentAllowsRequests = allowed
        Presenter.onMain { [self] in applyConsent() }
    }

    /// Gives Pentabit what UMP stored (`IABTCF_*` in UserDefaults), mapped by the shared rules.
    private func applyConsent() {
        guard isReady else { return }
        let defaults = UserDefaults.standard
        let gdprFlag: KotlinInt? = defaults.object(forKey: "IABTCF_gdprApplies") != nil ? KotlinInt(int: Int32(defaults.integer(forKey: "IABTCF_gdprApplies"))) : nil
        let state = PentabitConsent.shared.signals(allowed: consentAllowsRequests, gdprAppliesFlag: gdprFlag,
                                                   tcfString: defaults.string(forKey: "IABTCF_TCString"), isSubjectToGdpr: false, childDirected: childDirected)
        func code(_ t: Tri) -> Int { t == Tri.true_ ? 1 : (t == Tri.false_ ? 0 : 2) }
        PentabitBackend.setConsent(personalized: code(state.personalizedAdsAllowed), gdprApplies: code(state.gdprApplies), tcf: state.tcfString,
                                   usOptOut: state.usPrivacyOptOut, underAge: code(state.isUnderAgeOfConsent))
    }

    public func requestUnitId(request: AdRequest, useTestUnit: Bool) -> String { request.adId } // Pentabit has no demo ids: debug mode serves test ads

    public func load(request: AdRequest, useTestUnit: Bool, onLoaded: @escaping (IosAdHandle) -> Void, onFailed: @escaping (String, String?, String?) -> Void) {
        Presenter.onMain { [self] in
            guard isReady && consentAllowsRequests else {
                onFailed("Ad requests are not allowed yet (consent)", "NOT_READY", nil)
                return
            }
            let fail: (PentabitIssue) -> Void = { issue in
                onFailed(PentabitErrors.shared.reason(code: issue.code), issue.code, issue.message)
            }
            switch request.format {
            case .interstitial, .rewarded, .appOpen:
                let kind = request.format == .rewarded ? 1 : (request.format == .appOpen ? 2 : 0)
                PentabitBackend.loadFullScreen(kind: kind, placementId: request.adId, onLoaded: { [self] ad in
                    onLoaded(PentabitFullHandle(format: request.format, adId: request.adId, ad: ad, paid: paid))
                }, onFailed: fail)
            case .banner:
                let size: Int
                switch request.bannerType {
                case .some(.largeBanner): size = 1
                case .some(.mediumRectangularBanner): size = 2
                default: size = 0
                }
                let handle = PentabitBannerHandle(adId: request.adId, paid: paid)
                handle.load(size: size, onLoaded: { onLoaded(handle) }, onFailed: fail)
            case .native:
                PentabitBackend.loadNative(icon: false, placementId: request.adId, onLoaded: { [self] data in
                    onLoaded(PentabitNativeHandle(adId: request.adId, data: data, paid: paid))
                }, onFailed: fail)
            case .icon:
                PentabitBackend.loadNative(icon: true, placementId: request.adId, onLoaded: { [self] data in
                    onLoaded(PentabitIconHandle(adId: request.adId, data: data, paid: paid))
                }, onFailed: fail)
            default:
                onFailed("Unsupported ad format", "UNSUPPORTED", nil)
            }
        }
    }

    public func abandonLoad(request: AdRequest) {}
}

// MARK: - shared

/// The one place the SDK learns an ad was cross promotion (there is a single Pentabit network per app).
private enum PentabitCrossPromotion { static var listener: ((AdFormat, String) -> Void)? }

private func reportPentabitPaid(_ paid: ((AdFormat, String, String?, KotlinDouble, String, String?) -> Void)?, format: AdFormat, adId: String, micros: Int64, currency: String, crossPromotion: Bool) {
    if crossPromotion { PentabitCrossPromotion.listener?(format, adId) }
    // 0 USD is what Pentabit reports while only cross-promotion is served: not revenue, so it never reaches the attribution partners.
    guard let event = PentabitRevenue.shared.event(format: format, adId: adId, valueMicros: micros, currencyCode: currency) else { return }
    paid?(format, adId, "pentabit", KotlinDouble(double: event.value), event.currencyCode, nil)
}

// MARK: - full-screen

private final class PentabitFullHandle: NSObject, IosAdHandle {
    let adId: String
    let sourceName: String? = "pentabit"
    let view: Any? = nil
    private let format: AdFormat
    private let ad: PentabitFullAd
    private let paid: ((AdFormat, String, String?, KotlinDouble, String, String?) -> Void)?
    private var impression: (() -> Void)?
    private var click: (() -> Void)?
    private var rewardEarned = false

    init(format: AdFormat, adId: String, ad: PentabitFullAd, paid: ((AdFormat, String, String?, KotlinDouble, String, String?) -> Void)?) {
        self.format = format; self.adId = adId; self.ad = ad; self.paid = paid
    }

    func setListeners(onImpression: @escaping () -> Void, onClick: @escaping () -> Void) { impression = onImpression; click = onClick }

    func show(onDone: @escaping (KotlinBoolean, KotlinBoolean, KotlinBoolean) -> Void) {
        Presenter.onMain { [self] in
            guard ad.isReady, let host = Presenter.topViewController() else { onDone(.of(false), .of(false), .of(true)); return }
            let events = PentabitViewEvents()
            events.impression = { [weak self] in self?.impression?() }
            events.clicked = { [weak self] in self?.click?() }
            events.paid = { [self] micros, currency, cross in reportPentabitPaid(paid, format: format, adId: adId, micros: micros, currency: currency, crossPromotion: cross) }
            ad.show(host: host, events: events, onReward: { [weak self] in self?.rewardEarned = true }, onClosed: { [self] issue in
                if issue != nil { onDone(.of(false), .of(false), .of(true)); return }
                // The reward can arrive slightly after the ad closed: give it a moment before the result is final.
                if format == .rewarded && !rewardEarned {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { onDone(.of(true), .of(self.rewardEarned), .of(false)) }
                } else {
                    onDone(.of(true), .of(rewardEarned), .of(false))
                }
            })
        }
    }

    func destroy() {}
}

// MARK: - banner

private final class PentabitBannerHandle: NSObject, IosAdHandle {
    let adId: String
    let sourceName: String? = "pentabit"
    private(set) var view: Any?
    private let paid: ((AdFormat, String, String?, KotlinDouble, String, String?) -> Void)?
    private let events = PentabitViewEvents()
    private var impression: (() -> Void)?
    private var click: (() -> Void)?

    init(adId: String, paid: ((AdFormat, String, String?, KotlinDouble, String, String?) -> Void)?) { self.adId = adId; self.paid = paid; super.init() }

    func load(size: Int, onLoaded: @escaping () -> Void, onFailed: @escaping (PentabitIssue) -> Void) {
        events.impression = { [weak self] in self?.impression?() }
        events.clicked = { [weak self] in self?.click?() }
        events.paid = { [self] micros, currency, cross in reportPentabitPaid(paid, format: .banner, adId: adId, micros: micros, currency: currency, crossPromotion: cross) }
        view = PentabitBackend.makeBanner(size: size, placementId: adId, events: events, onLoaded: onLoaded, onFailed: onFailed)
    }

    func setListeners(onImpression: @escaping () -> Void, onClick: @escaping () -> Void) { impression = onImpression; click = onClick }
    func show(onDone: @escaping (KotlinBoolean, KotlinBoolean, KotlinBoolean) -> Void) { onDone(.of(false), .of(false), .of(false)) }
    func destroy() {
        if let v = view as? UIView { PentabitBackend.destroyBanner(v); v.removeFromSuperview() }
    }
}

// MARK: - native

final class PentabitNativeHandle: NSObject, IosAdHandle {
    let adId: String
    let sourceName: String? = "pentabit"
    private let data: PentabitNativeData
    private let events = PentabitViewEvents()
    private let card: PentabitNativeCardView
    /// The ad drawn in a server design (placement `type` "aks"), when the core asked for it; it replaces the SDK's card.
    private var designView: UIView?
    private var impression: (() -> Void)?
    private var click: (() -> Void)?
    var view: Any? { designView ?? card }

    func useDesign(_ design: NativeAdDesignSpec) -> UIView {
        if let existing = designView { return existing }
        let created = ServerDesignPentabitView(design: design, data: data)
        designView = created
        return created
    }

    init(adId: String, data: PentabitNativeData, paid: ((AdFormat, String, String?, KotlinDouble, String, String?) -> Void)?) {
        self.adId = adId; self.data = data
        card = PentabitNativeCardView(data: data)
        super.init()
        events.impression = { [weak self] in self?.impression?() }
        events.clicked = { [weak self] in self?.click?() }
        events.paid = { micros, currency, cross in reportPentabitPaid(paid, format: .native, adId: adId, micros: micros, currency: currency, crossPromotion: cross) }
        data.setEvents(events) // before recordImpression, which the card calls when it first reaches the screen
    }

    func setListeners(onImpression: @escaping () -> Void, onClick: @escaping () -> Void) { impression = onImpression; click = onClick }
    func show(onDone: @escaping (KotlinBoolean, KotlinBoolean, KotlinBoolean) -> Void) { onDone(.of(false), .of(false), .of(false)) }
    func destroy() { card.removeFromSuperview(); designView?.removeFromSuperview(); data.destroy() }
}

// MARK: - icon

private final class PentabitIconHandle: NSObject, IosAdHandle {
    let adId: String
    let sourceName: String? = "pentabit"
    private let data: PentabitNativeData
    private let events = PentabitViewEvents()
    private let tile: PentabitIconView
    private var impression: (() -> Void)?
    private var click: (() -> Void)?
    var view: Any? { tile }

    init(adId: String, data: PentabitNativeData, paid: ((AdFormat, String, String?, KotlinDouble, String, String?) -> Void)?) {
        self.adId = adId; self.data = data
        tile = PentabitIconView(data: data)
        super.init()
        events.impression = { [weak self] in self?.impression?() }
        events.clicked = { [weak self] in self?.click?() }
        events.paid = { micros, currency, cross in reportPentabitPaid(paid, format: .icon, adId: adId, micros: micros, currency: currency, crossPromotion: cross) }
        data.setEvents(events) // before recordImpression, which the tile calls when it first reaches the screen
    }

    func setListeners(onImpression: @escaping () -> Void, onClick: @escaping () -> Void) { impression = onImpression; click = onClick }
    func show(onDone: @escaping (KotlinBoolean, KotlinBoolean, KotlinBoolean) -> Void) { onDone(.of(false), .of(false), .of(false)) }
    func destroy() { tile.removeFromSuperview(); data.destroy() }
}

/// The SDK's tile for a Pentabit icon ad: the icon image in a square of the size the app chose (64 / 96 / 128 pt), the "Ad" label, the (i)
/// privacy button Pentabit requires and an optional attention animation. Records the impression once, when it first reaches a window, and a
/// click on a tap. Size and animation come from the app through [IconConfigurable].
final class PentabitIconView: UIView, IconConfigurable {
    private let data: PentabitNativeData
    private let imageView = UIImageView()
    private var sizeConstraints: [NSLayoutConstraint] = []
    private var animation: IconAdAnimation = .none
    private var impressionRecorded = false

    init(data: PentabitNativeData) {
        self.data = data
        super.init(frame: .zero)
        build()
        configureIcon(size: .small, animation: .none)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func build() {
        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.layer.cornerRadius = 14
        if let path = data.iconPath, let image = UIImage(contentsOfFile: path) { imageView.image = image }
        addSubview(imageView)

        let adLabel = UILabel()
        adLabel.text = data.sponsoredLabel.isEmpty ? "Ad" : data.sponsoredLabel
        adLabel.font = .systemFont(ofSize: 9, weight: .bold)
        adLabel.textColor = .white
        adLabel.backgroundColor = .systemOrange
        adLabel.textAlignment = .center
        adLabel.layer.cornerRadius = 3
        adLabel.layer.masksToBounds = true
        adLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(adLabel)

        let info = UIButton(type: .infoLight)
        info.translatesAutoresizingMaskIntoConstraints = false
        info.addTarget(self, action: #selector(privacyTapped), for: .touchUpInside)
        addSubview(info)

        NSLayoutConstraint.activate([
            imageView.topAnchor.constraint(equalTo: topAnchor),
            imageView.leadingAnchor.constraint(equalTo: leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: trailingAnchor),
            imageView.bottomAnchor.constraint(equalTo: bottomAnchor),
            adLabel.topAnchor.constraint(equalTo: topAnchor, constant: 3),
            adLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 3),
            adLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 20),
            info.topAnchor.constraint(equalTo: topAnchor, constant: -2),
            info.trailingAnchor.constraint(equalTo: trailingAnchor, constant: 2),
        ])
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
    }

    func configureIcon(size: IconAdSize, animation: IconAdAnimation) {
        NSLayoutConstraint.deactivate(sizeConstraints)
        let side = size.points
        sizeConstraints = [widthAnchor.constraint(equalToConstant: side), heightAnchor.constraint(equalToConstant: side)]
        NSLayoutConstraint.activate(sizeConstraints)
        self.animation = animation
        if window != nil { startAnimation() }
    }

    private func startAnimation() {
        layer.removeAllAnimations()
        func basic(_ key: String, from: Any?, to: Any?, duration: CFTimeInterval, autoreverses: Bool = true) -> CABasicAnimation {
            let a = CABasicAnimation(keyPath: key)
            a.fromValue = from; a.toValue = to; a.duration = duration; a.autoreverses = autoreverses
            a.repeatCount = .infinity
            return a
        }
        switch animation {
        case .none: break
        case .shake: layer.add(basic("transform.translation.x", -4, 4, duration: 0.08), forKey: "icon")
        case .wiggle: layer.add(basic("transform.rotation.z", -0.08, 0.08, duration: 0.12), forKey: "icon")
        case .bounce: layer.add(basic("transform.translation.y", 0, -8, duration: 0.35), forKey: "icon")
        case .rotate: layer.add(basic("transform.rotation.z", 0, Double.pi * 2, duration: 2.0, autoreverses: false), forKey: "icon")
        case .pulse: layer.add(basic("transform.scale", 1.0, 1.08, duration: 0.6), forKey: "icon")
        }
    }

    @objc private func tapped() { data.recordClick() }
    @objc private func privacyTapped() { data.openPrivacyPolicy() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { layer.removeAllAnimations(); return }
        startAnimation()
        guard !impressionRecorded else { return }
        impressionRecorded = true
        data.recordImpression()
    }
}

/// The SDK's own card for a Pentabit native ad: optional image, icon, title, body, call-to-action, the "Ad" label and the (i) privacy button
/// Pentabit requires. Records the impression once, when the card first reaches a window, and a click on any tap.
final class PentabitNativeCardView: UIView {
    private let data: PentabitNativeData
    private var impressionRecorded = false

    init(data: PentabitNativeData) {
        self.data = data
        super.init(frame: .zero)
        build()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func build() {
        backgroundColor = .secondarySystemBackground
        layer.cornerRadius = 12
        layer.masksToBounds = true

        let adLabel = UILabel()
        adLabel.text = data.sponsoredLabel.isEmpty ? "Ad" : data.sponsoredLabel
        adLabel.font = .systemFont(ofSize: 10, weight: .bold)
        adLabel.textColor = .white
        adLabel.backgroundColor = .systemOrange
        adLabel.textAlignment = .center
        adLabel.layer.cornerRadius = 3
        adLabel.layer.masksToBounds = true
        adLabel.setContentHuggingPriority(.required, for: .horizontal)
        let info = UIButton(type: .infoLight)
        info.addTarget(self, action: #selector(privacyTapped), for: .touchUpInside)
        let spacer = UIView()
        let header = UIStackView(arrangedSubviews: [PaddedLabel(adLabel), spacer, info])
        header.axis = .horizontal
        header.alignment = .center

        var rows: [UIView] = [header]
        if let path = data.imagePath, let image = UIImage(contentsOfFile: path) {
            let media = UIImageView(image: image)
            media.contentMode = .scaleAspectFill
            media.clipsToBounds = true
            media.layer.cornerRadius = 8
            media.translatesAutoresizingMaskIntoConstraints = false
            let ratio = image.size.width > 0 ? max(0.4, min(1.0, image.size.height / image.size.width)) : 0.5625
            media.heightAnchor.constraint(equalTo: media.widthAnchor, multiplier: ratio).isActive = true
            rows.append(media)
        }

        let icon = UIImageView()
        if let path = data.iconPath, let image = UIImage(contentsOfFile: path) { icon.image = image }
        icon.contentMode = .scaleAspectFill
        icon.clipsToBounds = true
        icon.layer.cornerRadius = 10
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.widthAnchor.constraint(equalToConstant: 48).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 48).isActive = true
        let title = UILabel()
        title.text = data.title
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        title.textColor = .label
        title.numberOfLines = 2
        let body = UILabel()
        body.text = data.body
        body.font = .systemFont(ofSize: 13)
        body.textColor = .secondaryLabel
        body.numberOfLines = 2
        let texts = UIStackView(arrangedSubviews: [title, body])
        texts.axis = .vertical
        texts.spacing = 2
        let line = UIStackView(arrangedSubviews: data.iconPath == nil ? [texts] : [icon, texts])
        line.axis = .horizontal
        line.spacing = 10
        line.alignment = .center
        rows.append(line)

        let cta = UIButton(type: .system)
        cta.setTitle(data.callToAction.isEmpty ? "Open" : data.callToAction, for: .normal)
        cta.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        cta.setTitleColor(.white, for: .normal)
        cta.backgroundColor = .systemBlue
        cta.layer.cornerRadius = 8
        cta.contentEdgeInsets = UIEdgeInsets(top: 10, left: 12, bottom: 10, right: 12)
        cta.addTarget(self, action: #selector(tapped), for: .touchUpInside)
        rows.append(cta)

        let stack = UIStackView(arrangedSubviews: rows)
        stack.axis = .vertical
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
        ])
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
    }

    @objc private func tapped() { data.recordClick() }
    @objc private func privacyTapped() { data.openPrivacyPolicy() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil, !impressionRecorded else { return }
        impressionRecorded = true
        data.recordImpression()
    }
}

/// Gives a label a little inner padding inside a stack.
private final class PaddedLabel: UIView {
    init(_ label: UILabel) {
        super.init(frame: .zero)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor), label.bottomAnchor.constraint(equalTo: bottomAnchor),
            label.leadingAnchor.constraint(equalTo: leadingAnchor), label.trailingAnchor.constraint(equalTo: trailingAnchor),
            label.widthAnchor.constraint(greaterThanOrEqualToConstant: 24),
        ])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
}

// MARK: - analytics sink

/// Pentabit Analytics for purchases: advertisers are billed on these actions, so every app using the network reports them. Not switched by the
/// JSON (`UnconditionalRevenueSink`): the router gives it each purchase once. Test purchases and zero-value ones are skipped
/// (`PentabitActionRules`). Ad revenue is not an analytics action, so `onAdRevenue` does nothing.
final class PentabitActionSink: NSObject, RevenueSink, UnconditionalRevenueSink {
    let mmp = "PENTABITADS"
    func hasCredentials(settings: MmpSettings) -> Bool { true }
    func configure(settings: MmpSettings) {}
    func onAdRevenue(event: AdRevenueEvent) {}

    func onIapRevenue(event: IapRevenueEvent, settings: MmpSettings) {
        guard PentabitActionRules.shared.shouldReport(event: event) else { return }
        if event.isSubscription {
            PentabitBackend.trackSubscribe(revenue: event.value, currency: event.currencyCode, productId: event.productId)
        } else {
            PentabitBackend.trackPurchase(revenue: event.value, currency: event.currencyCode, productId: event.productId)
        }
    }
}
#endif
