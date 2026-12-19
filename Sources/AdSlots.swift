#if ADSKIT_IN_SHARED_FRAMEWORK
import Shared
#else
import AdsKit
#endif
import SwiftUI
import UIKit

/// Icon ad size, chosen by the app: 64 / 96 / 128 pt tiles.
public enum IconAdSize { case small, medium, large
    var points: CGFloat { switch self { case .small: return 64; case .medium: return 96; case .large: return 128 } }
}

/// Attention animation of an icon ad, chosen by the app.
public enum IconAdAnimation { case none, shake, wiggle, bounce, rotate, pulse }

/// Implemented by the icon tile of a network so the slot can pass the app's size and animation to it.
protocol IconConfigurable: AnyObject { func configureIcon(size: IconAdSize, animation: IconAdAnimation) }

/// A UIKit container that loads a native or banner ad for a placement key and collapses to zero height when there is no ad.
///
///     let slot = AdSlotView(kind: .native, placementKey: "4_HOME")
///     stack.addArrangedSubview(slot)
public final class AdSlotView: UIView {
    public enum Kind { case native, banner, icon }

    private let kind: Kind
    private let placementKey: String
    private let shared: Bool
    private var handle: IosAdHandle?
    private var iconSize: IconAdSize = .small
    private var iconAnimation: IconAdAnimation = .none
    private var loadStarted = false
    private var hasAd = false
    /// Told once per load: the size of the ad view, or nil when there was no ad (used by the v9 compatibility layer's callbacks).
    var onResult: ((CGSize?) -> Void)?

    public init(kind: Kind, placementKey: String, shared: Bool = false) {
        self.kind = kind
        self.placementKey = placementKey
        self.shared = shared
        super.init(frame: .zero)
        clipsToBounds = true
        setContentHuggingPriority(.required, for: .vertical)
    }

    /// An icon ad slot (Pentabit only). The icon keeps its own square size and sits at the leading edge.
    public convenience init(iconPlacementKey: String, size: IconAdSize = .small, animation: IconAdAnimation = .none) {
        self.init(kind: .icon, placementKey: iconPlacementKey)
        iconSize = size
        iconAnimation = animation
    }

    public required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    public override var intrinsicContentSize: CGSize {
        guard hasAd, let ad = subviews.first else { return CGSize(width: UIView.noIntrinsicMetric, height: 0) }
        let fitted = ad.systemLayoutSizeFitting(CGSize(width: bounds.width > 0 ? bounds.width : UIScreen.main.bounds.width, height: 0),
                                                withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
        let height = fitted.height > 0 ? fitted.height : ad.bounds.height
        return CGSize(width: UIView.noIntrinsicMetric, height: height)
    }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { loadIfNeeded() } else { release() }
    }

    private func loadIfNeeded() {
        guard !loadStarted else { return }
        loadStarted = true
        let done: (IosAdHandle?) -> Void = { [weak self] handle in
            Presenter.onMain {
                guard let self else { handle.map { AdsKitIos.shared.releaseViewAd(handle: $0) }; return }
                guard let handle, let adView = (self.kind == .icon ? handle.view : AdsKitIos.shared.viewFor(handle: handle, placementKey: self.placementKey)) as? UIView, self.window != nil else {
                    handle.map { AdsKitIos.shared.releaseViewAd(handle: $0) }
                    self.loadStarted = false
                    self.onResult?(nil)
                    return
                }
                self.handle = handle
                self.hasAd = true
                adView.translatesAutoresizingMaskIntoConstraints = false
                self.addSubview(adView)
                if self.kind == .icon {
                    (adView as? IconConfigurable)?.configureIcon(size: self.iconSize, animation: self.iconAnimation)
                    NSLayoutConstraint.activate([
                        adView.topAnchor.constraint(equalTo: self.topAnchor),
                        adView.leadingAnchor.constraint(equalTo: self.leadingAnchor),
                        adView.bottomAnchor.constraint(equalTo: self.bottomAnchor),
                    ])
                } else if self.kind == .banner, adView.frame.width > 0, adView.frame.height > 0 {
                    adView.backgroundColor = .clear
                    // A banner keeps the size of its AdSize and sits in the middle; stretched, the system background around it shows as a white / black box.
                    NSLayoutConstraint.activate([
                        adView.topAnchor.constraint(equalTo: self.topAnchor),
                        adView.centerXAnchor.constraint(equalTo: self.centerXAnchor),
                        adView.widthAnchor.constraint(equalToConstant: adView.frame.width),
                        adView.heightAnchor.constraint(equalToConstant: adView.frame.height),
                    ])
                } else {
                    NSLayoutConstraint.activate([
                        adView.topAnchor.constraint(equalTo: self.topAnchor),
                        adView.leadingAnchor.constraint(equalTo: self.leadingAnchor),
                        adView.trailingAnchor.constraint(equalTo: self.trailingAnchor),
                        adView.bottomAnchor.constraint(equalTo: self.bottomAnchor),
                    ])
                }
                AdsKitIos.shared.markViewBound(handle: handle)
                self.invalidateIntrinsicContentSize()
                // The ad view has not been laid out yet, so its frame is still empty: measure a native ad at the slot width,
                // otherwise a host that sizes its container from this result (Compose) collapses it to 0 and no impression is counted.
                var size = adView.frame.size
                if self.kind == .native {
                    let width = self.bounds.width > 0 ? self.bounds.width : UIScreen.main.bounds.width
                    let fitted = adView.systemLayoutSizeFitting(CGSize(width: width, height: 0),
                                                                withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
                    size = CGSize(width: width, height: fitted.height > 0 ? fitted.height : adView.frame.height)
                }
                self.onResult?(size)
            }
        }
        switch kind {
        case .native: AdsKitIos.shared.loadNative(placementKey: placementKey, shared: shared, onResult: done)
        case .banner: AdsKitIos.shared.loadBanner(placementKey: placementKey, onResult: done)
        case .icon: AdsKitIos.shared.loadIcon(placementKey: placementKey, onResult: done)
        }
    }

    private func release() {
        guard let handle else { loadStarted = false; return }
        subviews.forEach { $0.removeFromSuperview() }
        AdsKitIos.shared.releaseViewAd(handle: handle)
        self.handle = nil
        hasAd = false
        loadStarted = false
        invalidateIntrinsicContentSize()
    }

    deinit {
        if let handle { AdsKitIos.shared.releaseViewAd(handle: handle) }
    }
}

/// SwiftUI wrappers.
///
///     NativeAdSlot("4_HOME")
///     BannerAdSlot("4_HOME")
public struct NativeAdSlot: UIViewRepresentable {
    private let key: String
    private let shared: Bool
    public init(_ placementKey: String, shared: Bool = false) { key = placementKey; self.shared = shared }
    public func makeUIView(context: Context) -> AdSlotView { AdSlotView(kind: .native, placementKey: key, shared: shared) }
    public func updateUIView(_ uiView: AdSlotView, context: Context) {}
}

public struct BannerAdSlot: UIViewRepresentable {
    private let key: String
    public init(_ placementKey: String) { key = placementKey }
    public func makeUIView(context: Context) -> AdSlotView { AdSlotView(kind: .banner, placementKey: key) }
    public func updateUIView(_ uiView: AdSlotView, context: Context) {}
}

/// Icon ad (Pentabit only): the app chooses the size and the animation.
///
///     IconAdSlot("1_HOME", size: .small, animation: .wiggle)
public struct IconAdSlot: UIViewRepresentable {
    private let key: String
    private let size: IconAdSize
    private let animation: IconAdAnimation
    public init(_ placementKey: String, size: IconAdSize = .small, animation: IconAdAnimation = .none) { key = placementKey; self.size = size; self.animation = animation }
    public func makeUIView(context: Context) -> AdSlotView { AdSlotView(iconPlacementKey: key, size: size, animation: animation) }
    public func updateUIView(_ uiView: AdSlotView, context: Context) {}
}
