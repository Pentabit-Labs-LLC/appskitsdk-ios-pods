#if ADSKIT_IN_SHARED_FRAMEWORK
import Shared
#else
import AdsKit
#endif
import GoogleMobileAds
import UIKit

/// A simple native ad layout (icon, headline, body, media, call-to-action). Apps that want their own design subclass or replace it.
final class NativeAdTemplateView: NativeAdView {
    private let iconImage = UIImageView()
    private let headline = UILabel()
    private let body = UILabel()
    private let advertiser = UILabel()
    private let media = MediaView()
    private let cta = UIButton(type: .system)
    private let badge = UILabel()

    init(nativeAd: NativeAd) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        backgroundColor = .secondarySystemBackground
        layer.cornerRadius = 12
        clipsToBounds = true

        badge.text = "Ad"
        badge.font = .systemFont(ofSize: 10, weight: .bold)
        badge.textColor = .white
        badge.backgroundColor = .systemYellow
        badge.textAlignment = .center
        badge.layer.cornerRadius = 4
        badge.clipsToBounds = true

        iconImage.contentMode = .scaleAspectFill
        iconImage.layer.cornerRadius = 8
        iconImage.clipsToBounds = true
        headline.font = .systemFont(ofSize: 15, weight: .semibold)
        headline.numberOfLines = 2
        body.font = .systemFont(ofSize: 13)
        body.textColor = .secondaryLabel
        body.numberOfLines = 2
        advertiser.font = .systemFont(ofSize: 12)
        advertiser.textColor = .secondaryLabel
        media.contentMode = .scaleAspectFit
        cta.backgroundColor = .systemBlue
        cta.setTitleColor(.white, for: .normal)
        cta.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        cta.layer.cornerRadius = 8
        cta.isUserInteractionEnabled = false // the ad view handles the tap

        let texts = UIStackView(arrangedSubviews: [headline, advertiser, body])
        texts.axis = .vertical
        texts.spacing = 2
        let top = UIStackView(arrangedSubviews: [iconImage, texts, badge])
        top.axis = .horizontal
        top.spacing = 10
        top.alignment = .center
        let column = UIStackView(arrangedSubviews: [top, media, cta])
        column.axis = .vertical
        column.spacing = 8
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            column.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            column.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            column.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            iconImage.widthAnchor.constraint(equalToConstant: 44),
            iconImage.heightAnchor.constraint(equalToConstant: 44),
            badge.widthAnchor.constraint(equalToConstant: 22),
            media.heightAnchor.constraint(equalToConstant: 160),
            cta.heightAnchor.constraint(equalToConstant: 40),
        ])

        headlineView = headline
        bodyView = body
        iconView = iconImage
        advertiserView = advertiser
        mediaView = media
        callToActionView = cta

        headline.text = nativeAd.headline
        body.text = nativeAd.body
        body.isHidden = nativeAd.body == nil
        iconImage.image = nativeAd.icon?.image
        iconImage.isHidden = nativeAd.icon == nil
        advertiser.text = nativeAd.advertiser
        advertiser.isHidden = nativeAd.advertiser == nil
        cta.setTitle(nativeAd.callToAction, for: .normal)
        cta.isHidden = nativeAd.callToAction == nil
        media.mediaContent = nativeAd.mediaContent
        media.isHidden = !nativeAd.mediaContent.hasVideoContent && nativeAd.images?.isEmpty != false
        self.nativeAd = nativeAd // must be last
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
}
