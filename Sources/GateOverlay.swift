#if ADSKIT_IN_SHARED_FRAMEWORK
import Shared
#else
import AdsKit
#endif
import UIKit

/// Texts of the SDK's block banner. Replace them (for example with localized strings) before or after `AdsKitSDK.start`.
public struct AdsKitGateTexts {
    public var noInternetTitle = "That's all until you're online"
    public var noInternetMessage = "Check your internet connection and try again."
    public var adBlockedTitle = "Ad blocker detected"
    public var adBlockedMessage = "Turn off your ad blocker or private DNS filter to continue."
    public init() {}
}

/// The SDK's own "no internet / ad blocker" screen, so a host app (SwiftUI, UIKit or Compose) needs no gate UI of its own.
///
/// While the remote config asks for the internet check and the device is offline (or the ad-blocker check finds a blocker), a red banner
/// shows at the top and every touch on the screen is swallowed, so nothing underneath (buttons, lists, native or banner ads) can be used.
/// It sits in its own window above the app, which is what makes it cover UIKit ad views too. There is no retry button: the gate re-checks
/// every 5 s while blocking, when the connection returns and when the app comes to the foreground, and the banner disappears the moment
/// the check passes. Turn it off with `AdsKitSDK.gateOverlayEnabled = false` if the app draws its own.
final class GateOverlay {
    static let shared = GateOverlay()
    var texts = AdsKitGateTexts()
    var enabled = true { didSet { if !enabled { hide() } } }

    private var window: UIWindow?
    private var titleLabel = UILabel()
    private var messageLabel = UILabel()
    private var timer: Timer?
    private var ticks = 0
    private var started = false

    func start() {
        guard !started else { return }
        started = true
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            AdsKitIos.shared.recheckGate()
        }
    }

    private func tick() {
        guard enabled else { return }
        let reason = AdsKitIos.shared.gateBlockReason()
        switch reason {
        case "no_internet": show(title: texts.noInternetTitle, message: texts.noInternetMessage)
        case "ad_blocker": show(title: texts.adBlockedTitle, message: texts.adBlockedMessage)
        default: hide()
        }
        if reason != nil {
            ticks += 1
            if ticks % 5 == 0 { AdsKitIos.shared.recheckGate() }
        } else { ticks = 0 }
    }

    private func show(title: String, message: String) {
        if window == nil { window = makeWindow() }
        titleLabel.text = title
        messageLabel.text = message
        window?.isHidden = false
    }

    private func hide() { window?.isHidden = true }

    private func makeWindow() -> UIWindow? {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }) ?? UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first
        else { return nil }
        let w = UIWindow(windowScene: scene)
        w.windowLevel = UIWindow.Level.alert + 1
        w.backgroundColor = .clear
        let root = GateViewController()
        root.build(title: titleLabel, message: messageLabel)
        w.rootViewController = root
        return w
    }
}

/// Full-screen clear view (takes every touch) with the red banner at the top.
private final class GateViewController: UIViewController {
    override func loadView() { view = UIView() }

    func build(title: UILabel, message: UILabel) {
        loadViewIfNeeded()
        view.backgroundColor = UIColor.black.withAlphaComponent(0.001) // a touch-absorbing view must not be fully clear
        title.font = .systemFont(ofSize: 18, weight: .semibold); title.textColor = .white; title.numberOfLines = 0
        message.font = .systemFont(ofSize: 15); message.textColor = .white; message.numberOfLines = 0

        let mark = UILabel()
        mark.text = "!"; mark.font = .systemFont(ofSize: 22, weight: .bold)
        mark.textColor = UIColor(red: 0.94, green: 0.42, blue: 0.40, alpha: 1)
        mark.textAlignment = .center; mark.backgroundColor = .white
        mark.layer.cornerRadius = 18; mark.clipsToBounds = true
        mark.translatesAutoresizingMaskIntoConstraints = false
        mark.widthAnchor.constraint(equalToConstant: 36).isActive = true
        mark.heightAnchor.constraint(equalToConstant: 36).isActive = true

        let texts = UIStackView(arrangedSubviews: [title, message]); texts.axis = .vertical; texts.spacing = 2
        let row = UIStackView(arrangedSubviews: [mark, texts]); row.spacing = 14; row.alignment = .center

        let banner = UIView()
        banner.backgroundColor = UIColor(red: 0.94, green: 0.42, blue: 0.40, alpha: 1)
        banner.layer.cornerRadius = 6
        row.translatesAutoresizingMaskIntoConstraints = false
        banner.addSubview(row)
        banner.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(banner)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: banner.topAnchor, constant: 14), row.bottomAnchor.constraint(equalTo: banner.bottomAnchor, constant: -14),
            row.leadingAnchor.constraint(equalTo: banner.leadingAnchor, constant: 16), row.trailingAnchor.constraint(equalTo: banner.trailingAnchor, constant: -16),
            banner.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            banner.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12), banner.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
        ])
    }
}
