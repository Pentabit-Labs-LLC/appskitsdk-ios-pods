#if ADSKIT_IN_SHARED_FRAMEWORK
import Shared
#else
import AdsKit
#endif
import UIKit

/// The blocking "loading ad" indicator shown while a full-screen ad loads.
public final class LoadingOverlay: NSObject, LoadingIndicator {
    private let message: String
    private var overlay: UIView?

    public init(message: String = "Loading ad…") {
        self.message = message
        super.init()
    }

    /// Same look as the Android dialog (AdLoadingDialog): a dark rounded card (90 % opaque, 20 pt corners, 28 / 24 pt padding) with a 40 pt
    /// spinner and the message in white, 15 pt, on a dimmed screen. It covers the whole window, so touches do not reach the app underneath.
    public func show() {
        Presenter.onMain { [self] in
            overlay?.removeFromSuperview()
            overlay = nil
            guard let host = Presenter.topViewController()?.view.window else { return }

            let dim = UIView(frame: host.bounds)
            dim.backgroundColor = UIColor.black.withAlphaComponent(0.6)   // Android's default dialog dim
            dim.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            dim.isUserInteractionEnabled = true

            let card = UIView()
            card.backgroundColor = UIColor(red: 0x20 / 255.0, green: 0x20 / 255.0, blue: 0x20 / 255.0, alpha: 0xE6 / 255.0)
            card.layer.cornerRadius = 20
            card.translatesAutoresizingMaskIntoConstraints = false

            let spinner = UIActivityIndicatorView(style: .large)
            spinner.color = .white
            spinner.transform = CGAffineTransform(scaleX: 40.0 / 37.0, y: 40.0 / 37.0)   // the large style is 37 pt, Android's is 40 dp
            spinner.startAnimating()
            spinner.translatesAutoresizingMaskIntoConstraints = false

            let label = UILabel()
            label.text = message
            label.textColor = .white
            label.font = .systemFont(ofSize: 15)
            label.textAlignment = .center
            label.numberOfLines = 0
            label.translatesAutoresizingMaskIntoConstraints = false

            card.addSubview(spinner)
            card.addSubview(label)
            dim.addSubview(card)
            NSLayoutConstraint.activate([
                card.centerXAnchor.constraint(equalTo: dim.centerXAnchor),
                card.centerYAnchor.constraint(equalTo: dim.centerYAnchor),
                spinner.topAnchor.constraint(equalTo: card.topAnchor, constant: 24),
                spinner.centerXAnchor.constraint(equalTo: card.centerXAnchor),
                spinner.widthAnchor.constraint(equalToConstant: 40),
                spinner.heightAnchor.constraint(equalToConstant: 40),
                label.topAnchor.constraint(equalTo: spinner.bottomAnchor, constant: 14),
                label.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 28),
                label.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -28),
                label.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -24),
            ])
            host.addSubview(dim)
            overlay = dim
        }
    }

    public func hide() {
        Presenter.onMain { [self] in
            overlay?.removeFromSuperview()
            overlay = nil
        }
    }
}
