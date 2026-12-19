#if ADSKIT_IN_SHARED_FRAMEWORK
import Shared
#else
import AdsKit
#endif
import GoogleMobileAds
import UIKit

// A native ad drawn from a server design (placement `type` "aks" + `native_id`): absolute x / y / w / h, colours, corners, borders, padding and
// stacking all come from the JSON (see NativeAdDesignSpec in the Kotlin core). The sizing rules are the shared ones (NativeDesignMath), the same
// as on Android: a match_parent design is scaled to the width it is given, a fixed design wider than its container is shrunk to fit, text sizes
// are points (not Dynamic Type) so they cannot overflow their boxes, media is never smaller than 120 pt, and positions mirror in right-to-left.

/// A label with inner insets (the design's `paddings`).
final class DesignLabel: UILabel {
    var insets: UIEdgeInsets = .zero

    override func drawText(in rect: CGRect) { super.drawText(in: rect.inset(by: insets)) }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let inner = super.sizeThatFits(CGSize(width: max(0, size.width - insets.left - insets.right), height: size.height))
        return CGSize(width: inner.width + insets.left + insets.right, height: inner.height + insets.top + insets.bottom)
    }
}

enum DesignSlot: Int, CaseIterable {
    // The raw value + 1 is the default stacking order (media on top), the same as on Android.
    case icon, title, advertiser, description, price, store, cta, sponsored, rating, media
    var defaultZ: Int { rawValue + 1 }
}

/// The views of one server design and their layout. A root view (a Google `NativeAdView` or a plain `UIView` for Pentabit) owns one and calls
/// [attach] once, then [layout] from its `layoutSubviews`.
final class ServerDesignViews {
    let design: NativeAdDesignSpec
    private(set) var views: [DesignSlot: UIView] = [:]

    var icon: UIImageView? { views[.icon] as? UIImageView }
    var title: DesignLabel? { views[.title] as? DesignLabel }
    var advertiser: DesignLabel? { views[.advertiser] as? DesignLabel }
    var descriptionLabel: DesignLabel? { views[.description] as? DesignLabel }
    var price: DesignLabel? { views[.price] as? DesignLabel }
    var store: DesignLabel? { views[.store] as? DesignLabel }
    var cta: DesignLabel? { views[.cta] as? DesignLabel }
    var sponsored: DesignLabel? { views[.sponsored] as? DesignLabel }
    var rating: DesignLabel? { views[.rating] as? DesignLabel }
    var media: UIView? { views[.media] }

    /// [withExtras] makes the advertiser, price, store and rating slots (AdMob has them, Pentabit does not). [drawSponsored] makes the design's "Ad"
    /// badge. [makeMedia] makes the media view (nil leaves the media slot out).
    init(design: NativeAdDesignSpec, withExtras: Bool, drawSponsored: Bool, makeMedia: (() -> UIView)?) {
        self.design = design
        for slot in DesignSlot.allCases {
            guard element(slot, in: design) != nil else { continue }
            switch slot {
            case .icon:
                let v = UIImageView(); v.contentMode = .scaleAspectFill; v.clipsToBounds = true; views[slot] = v
            case .media:
                if let makeMedia { views[slot] = makeMedia() }
            case .advertiser, .price, .store, .rating:
                if withExtras { views[slot] = makeLabel() }
            case .sponsored:
                if drawSponsored { views[slot] = makeLabel() }
            default:
                views[slot] = makeLabel()
            }
        }
    }

    private func makeLabel() -> DesignLabel {
        let l = DesignLabel()
        l.lineBreakMode = .byTruncatingTail
        l.isUserInteractionEnabled = false // the ad view handles the tap
        return l
    }

    private func element(_ slot: DesignSlot, in spec: NativeAdDesignSpec) -> NativeElementSpec? {
        switch slot {
        case .icon: return spec.icon
        case .title: return spec.title
        case .advertiser: return spec.adAdvertiser
        case .description: return spec.descriptionElement
        case .price: return spec.price
        case .store: return spec.store
        case .cta: return spec.cta
        case .sponsored: return spec.sponsoredLabel
        case .rating: return spec.ratingBar
        case .media: return spec.mediaView
        }
    }

    /// Adds the views to [root] in their stacking order (the design's zIndex, else the slot's default).
    func attach(to root: UIView) {
        let ordered = views.keys.sorted { a, b in
            let za = element(a, in: design)?.zIndex?.intValue ?? a.defaultZ
            let zb = element(b, in: design)?.zIndex?.intValue ?? b.defaultZ
            return za != zb ? za < zb : a.defaultZ < b.defaultZ
        }
        for slot in ordered { if let v = views[slot] { root.addSubview(v) } }
    }

    // MARK: layout

    struct Result { var frames: [DesignSlot: CGRect]; var width: CGFloat; var height: CGFloat; var spec: NativeAdDesignSpec }

    /// Where every element goes in a card [width] wide (0 = not known yet: the screen width), and how high the card is.
    func compute(width: CGFloat, rtl: Bool) -> Result {
        let scale = UIScreen.main.scale
        let container = width > 0 ? width : UIScreen.main.bounds.width
        let fit = NativeDesignMath.shared.fit(spec: design, containerWidthDp: Double(container), density: Double(scale))
        let spec = design.scaled(factor: fit.scale)
        let bg = spec.backgroundFrame
        func unit(_ e: NativeElementSpec) -> CGFloat { e.isPx ? 1 / scale : 1 }
        func pt(_ v: Double, _ e: NativeElementSpec) -> CGFloat { CGFloat(v) * unit(e) }

        let padL = bg.map { pt($0.innerPaddingLeft, $0) } ?? 0
        let padR = bg.map { pt($0.innerPaddingRight, $0) } ?? 0
        let padT = bg.map { pt($0.innerPaddingTop, $0) } ?? 0
        let padB = bg.map { pt($0.innerPaddingBottom, $0) } ?? 0

        let cardW: CGFloat
        if let forced = fit.forcedWidthDp { cardW = CGFloat(forced.doubleValue) }
        else if let b = bg, let fixed = b.w?.fixedValueOrNull { cardW = pt(fixed.doubleValue, b) }
        else { cardW = container }
        let contentW = cardW - padL - padR
        let fixedCardH: CGFloat? = bg.flatMap { b in b.h?.fixedValueOrNull.map { pt($0.doubleValue, b) } }

        var frames: [DesignSlot: CGRect] = [:]
        var bottom: CGFloat = 0
        for (slot, view) in views {
            guard let e = element(slot, in: spec) else { continue }
            let x = pt(e.x, e), y = pt(e.y, e)
            let mL = pt(e.marginLeft, e), mT = pt(e.marginTop, e), mR = pt(e.marginRight, e), mB = pt(e.marginBottom, e)
            let room = contentW - x - mL - mR

            var w: CGFloat? = nil // nil = wrap
            if let size = e.w {
                if let fixed = size.fixedValueOrNull { w = pt(fixed.doubleValue, e) }
                else if size.isMatchParent { w = max(0, room) }
            }
            var h: CGFloat? = nil
            if let size = e.h {
                if let fixed = size.fixedValueOrNull { h = pt(fixed.doubleValue, e) }
                else if size.isMatchParent, let ch = fixedCardH { h = max(0, ch - padT - padB - y - mT - mB) }
            }
            if slot == .media {
                let minimum = CGFloat(NativeDesignMath.shared.MIN_VIDEO_MEDIA_DP) // AdMob needs this size for video
                if let current = w { w = max(current, minimum) }
                if let current = h { h = max(current, minimum) }
            }
            // A fixed width is kept inside the card: a design whose own numbers overflow would otherwise draw outside the ad view.
            if let current = w, room > 0, current > room { w = room }

            var finalW: CGFloat
            var finalH: CGFloat
            if let label = view as? DesignLabel {
                style(label, e, slot: slot)
                let maxW = w ?? max(0, room)
                let natural = label.sizeThatFits(CGSize(width: maxW, height: .greatestFiniteMagnitude))
                finalW = w ?? min(natural.width, maxW)
                finalH = h ?? natural.height
            } else {
                style(view, e)
                finalW = w ?? 0
                finalH = h ?? finalW
            }
            var originX = padL + x + mL
            if rtl { originX = cardW - (originX + finalW) }
            let frame = CGRect(x: originX, y: padT + y + mT, width: finalW, height: finalH)
            frames[slot] = frame
            bottom = max(bottom, frame.maxY + mB)
        }
        let cardH = fixedCardH ?? (bottom + padB)
        return Result(frames: frames, width: cardW, height: cardH, spec: spec)
    }

    /// Applies [compute]'s frames and the card's own look to [root].
    func apply(_ result: Result, to root: UIView) {
        for (slot, frame) in result.frames { views[slot]?.frame = frame }
        if let bg = result.spec.backgroundFrame {
            let u: CGFloat = bg.isPx ? 1 / UIScreen.main.scale : 1
            root.backgroundColor = Self.color(bg.backgroundColor, fallback: .clear)
            root.layer.cornerRadius = CGFloat(bg.cornerRadius?.doubleValue ?? 0) * u
            root.layer.masksToBounds = root.layer.cornerRadius > 0
            let stroke = bg.effectiveStrokeWidth
            root.layer.borderWidth = CGFloat(stroke) * u
            root.layer.borderColor = Self.color(bg.strokeColor, fallback: .clear).cgColor
        }
    }

    // MARK: styling

    private func style(_ label: DesignLabel, _ e: NativeElementSpec, slot: DesignSlot) {
        let u: CGFloat = e.isPx ? 1 / UIScreen.main.scale : 1
        if let size = e.fontSize { label.font = .systemFont(ofSize: CGFloat(size.doubleValue) * u) } // points: no Dynamic Type, so the text stays inside its box
        label.textColor = Self.color(e.textColor, fallback: .black)
        label.numberOfLines = e.maxLines?.intValue ?? 0
        label.textAlignment = (slot == .cta || slot == .sponsored) ? .center : .natural
        label.insets = UIEdgeInsets(top: CGFloat(e.innerPaddingTop) * u, left: CGFloat(e.innerPaddingLeft) * u,
                                    bottom: CGFloat(e.innerPaddingBottom) * u, right: CGFloat(e.innerPaddingRight) * u)
        // The padding only applies with a background or border, as on Android.
        if e.backgroundColor == nil && e.cornerRadius == nil && e.effectiveStrokeWidth <= 0 { label.insets = .zero }
        decorate(label, e, u)
    }

    private func style(_ view: UIView, _ e: NativeElementSpec) {
        let u: CGFloat = e.isPx ? 1 / UIScreen.main.scale : 1
        view.clipsToBounds = true
        decorate(view, e, u)
    }

    private func decorate(_ view: UIView, _ e: NativeElementSpec, _ u: CGFloat) {
        if let bgColor = e.backgroundColor { view.backgroundColor = Self.color(bgColor, fallback: .clear) }
        let radius = CGFloat(e.cornerRadius?.doubleValue ?? 0) * u
        view.layer.cornerRadius = radius
        view.layer.masksToBounds = radius > 0 || view is UIImageView
        let stroke = e.effectiveStrokeWidth
        view.layer.borderWidth = CGFloat(stroke) * u // CALayer draws the border inside the bounds, so it never grows the view
        view.layer.borderColor = Self.color(e.strokeColor, fallback: .clear).cgColor
    }

    /// "#RRGGBB" or "#AARRGGBB" (alpha first), parsed by the shared parser; [fallback] when missing or invalid.
    static func color(_ raw: String?, fallback: UIColor) -> UIColor {
        guard let parsed = TemplateColorParser.shared.parseArgb(raw: raw) else { return fallback }
        let argb = parsed.int64Value
        return UIColor(red: CGFloat((argb >> 16) & 0xFF) / 255, green: CGFloat((argb >> 8) & 0xFF) / 255,
                       blue: CGFloat(argb & 0xFF) / 255, alpha: CGFloat((argb >> 24) & 0xFF) / 255)
    }
}

// MARK: - AdMob

/// An AdMob native ad in a server design. The root is a real `NativeAdView`, so impressions and taps are counted; the content is bound with the
/// same code as the app's own layouts (`AdsKitNativeLayouts.bind`), which also assigns the ad last, as AdMob requires.
final class ServerDesignAdMobView: NativeAdView {
    private let parts: ServerDesignViews
    private var laidOutWidth: CGFloat = -1

    init(design: NativeAdDesignSpec, ad: NativeAd) {
        parts = ServerDesignViews(design: design, withExtras: true, drawSponsored: true, makeMedia: { MediaView() })
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        parts.attach(to: self)
        headlineView = parts.title
        bodyView = parts.descriptionLabel
        callToActionView = parts.cta
        advertiserView = parts.advertiser
        priceView = parts.price
        storeView = parts.store
        iconView = parts.icon
        starRatingView = parts.rating
        mediaView = parts.media as? MediaView
        parts.sponsored?.text = parts.design.sponsoredLabel?.text ?? "AD"
        AdsKitNativeLayouts.bind(ad, to: self)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private var rtl: Bool { effectiveUserInterfaceLayoutDirection == .rightToLeft }

    override func layoutSubviews() {
        super.layoutSubviews()
        let result = parts.compute(width: bounds.width, rtl: rtl)
        parts.apply(result, to: self)
        if abs(bounds.width - laidOutWidth) > 0.5 { laidOutWidth = bounds.width; invalidateIntrinsicContentSize() }
    }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: parts.compute(width: bounds.width, rtl: rtl).height)
    }

    override func systemLayoutSizeFitting(_ targetSize: CGSize, withHorizontalFittingPriority horizontalFittingPriority: UILayoutPriority,
                                          verticalFittingPriority: UILayoutPriority) -> CGSize {
        let width = targetSize.width > 0 ? targetSize.width : UIScreen.main.bounds.width
        return CGSize(width: width, height: parts.compute(width: width, rtl: rtl).height)
    }
}

// MARK: - Pentabit

#if canImport(PentabitAds)
/// A Pentabit native ad in a server design. Pentabit assets are image files, so the media and icon are plain image views. The design's advertiser /
/// price / store / rating slots are left out. The "Ad" badge and the (i) privacy button Pentabit requires are drawn here (badge from the design,
/// button in the top-end corner), the impression is recorded when the card first reaches a window and a tap records the click.
final class ServerDesignPentabitView: UIView {
    private let parts: ServerDesignViews
    private let data: PentabitNativeData
    private let info = UIButton(type: .infoLight)
    private var impressionRecorded = false

    init(design: NativeAdDesignSpec, data: PentabitNativeData) {
        self.data = data
        parts = ServerDesignViews(design: design, withExtras: false, drawSponsored: true, makeMedia: { UIImageView() })
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        parts.attach(to: self)
        parts.title?.text = data.title
        parts.title?.isHidden = data.title.isEmpty
        parts.descriptionLabel?.text = data.body
        parts.descriptionLabel?.isHidden = data.body.isEmpty
        parts.cta?.text = data.callToAction.isEmpty ? "Open" : data.callToAction
        parts.sponsored?.text = data.sponsoredLabel.isEmpty ? (design.sponsoredLabel?.text ?? "Ad") : data.sponsoredLabel
        if let path = data.iconPath, let image = UIImage(contentsOfFile: path) { parts.icon?.image = image } else { parts.icon?.isHidden = true }
        if let media = parts.media as? UIImageView {
            media.contentMode = .scaleAspectFill
            if let path = data.imagePath, let image = UIImage(contentsOfFile: path) { media.image = image } else { media.isHidden = true }
        }
        info.addTarget(self, action: #selector(privacyTapped), for: .touchUpInside)
        addSubview(info) // on top of every design element
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private var rtl: Bool { effectiveUserInterfaceLayoutDirection == .rightToLeft }

    @objc private func tapped() { data.recordClick() }
    @objc private func privacyTapped() { data.openPrivacyPolicy() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let result = parts.compute(width: bounds.width, rtl: rtl)
        parts.apply(result, to: self)
        let side: CGFloat = 28
        info.frame = CGRect(x: rtl ? 4 : bounds.width - side - 4, y: 4, width: side, height: side)
        bringSubviewToFront(info)
    }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: parts.compute(width: bounds.width, rtl: rtl).height)
    }

    override func systemLayoutSizeFitting(_ targetSize: CGSize, withHorizontalFittingPriority horizontalFittingPriority: UILayoutPriority,
                                          verticalFittingPriority: UILayoutPriority) -> CGSize {
        let width = targetSize.width > 0 ? targetSize.width : UIScreen.main.bounds.width
        return CGSize(width: width, height: parts.compute(width: width, rtl: rtl).height)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil, !impressionRecorded else { return }
        impressionRecorded = true
        data.recordImpression()
    }
}
#endif
