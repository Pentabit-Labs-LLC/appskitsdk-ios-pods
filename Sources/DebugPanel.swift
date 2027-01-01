#if ADSKIT_IN_SHARED_FRAMEWORK
import Shared
#else
import AdsKit
#endif
import AppTrackingTransparency
import FirebaseCore
import UIKit

/// The SDK's developer panel (the iOS counterpart of the Android god mode): full-screen diagnostics built from plain UIKit, so the host app
/// needs no storyboard, theme or Info.plist entry.
///  - Overview: a health banner, what needs attention, the SDK state and the start-up timings.
///  - Issues: the last failure per placement and every warning or error.
///  - Log: everything the SDK did, filterable by level and area.
///  - Setup: what the host app is missing (Info.plist keys, Firebase, privacy manifest).
///  - Adapters: every AdMob and MAX adapter in the app with its version, and which SDKs (the `pentabit_analytics` list) the app has: the data a DEV build sends to the server.
///  - Config: the decrypted JSON (it contains real keys: development builds only).
///
/// Open it with `AdsKitSDK.showDebugPanel()` (Kotlin / Compose hosts: `AdsKitIos.shared.showDebugPanel()`).
public final class AdsKitDebugPanel: UIViewController {
    fileprivate enum Tab: Int, CaseIterable { case overview, issues, log, setup, adapters, config
        var title: String { ["Overview", "Issues", "Log", "Setup", "Adapters", "Config"][rawValue] }
    }
    fileprivate enum Tone { case ok, warn, bad, none }

    private static let ink = UIColor(red: 0.12, green: 0.16, blue: 0.22, alpha: 1)
    private static let dim = UIColor(red: 0.42, green: 0.45, blue: 0.50, alpha: 1)
    private static let page = UIColor(red: 0.95, green: 0.96, blue: 0.96, alpha: 1)
    private static let line = UIColor(red: 0.90, green: 0.91, blue: 0.92, alpha: 1)
    private static let okFg = UIColor(red: 0.08, green: 0.50, blue: 0.24, alpha: 1)
    private static let warnFg = UIColor(red: 0.71, green: 0.33, blue: 0.04, alpha: 1)
    private static let badFg = UIColor(red: 0.73, green: 0.11, blue: 0.11, alpha: 1)
    private static let okBg = UIColor(red: 0.86, green: 0.99, blue: 0.91, alpha: 1)
    private static let warnBg = UIColor(red: 1, green: 0.95, blue: 0.78, alpha: 1)
    private static let badBg = UIColor(red: 1, green: 0.89, blue: 0.89, alpha: 1)

    private var currentTab: Tab = .overview
    private var levelFilter = 0          // 0 all, 1 warnings and errors, 2 errors only
    private var areaFilter: String?      // e.g. "AKS_ADS"
    private let banner = UILabel()
    private let bannerBox = UIView()
    private let scroll = UIScrollView()
    private let content = UIStackView()
    private let segments = UISegmentedControl(items: Tab.allCases.map { $0.title })

    /// Presents the panel from the top-most view controller. Main thread.
    public static func show() {
        Presenter.onMain {
            guard let top = Presenter.topViewController(), !(top is AdsKitDebugPanel) else { return }
            let panel = AdsKitDebugPanel()
            panel.modalPresentationStyle = .fullScreen
            top.present(panel, animated: true)
        }
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Self.page

        let title = label("SDK diagnostics", 18, .bold, .white)
        let version = label("", 11.5, .regular, UIColor(white: 0.65, alpha: 1))
        let info = AdsKitIos.shared.debugInfo().overview.first ?? ""
        version.text = "\(info.replacingOccurrences(of: "SDK version: ", with: "v"))  ·  \(Bundle.main.bundleIdentifier ?? "")"
        let titles = UIStackView(arrangedSubviews: [title, version]); titles.axis = .vertical
        let close = UIButton(type: .system)
        close.setTitle("✕", for: .normal); close.titleLabel?.font = .systemFont(ofSize: 20); close.tintColor = .white
        close.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        close.widthAnchor.constraint(equalToConstant: 44).isActive = true
        let header = UIStackView(arrangedSubviews: [titles, close]); header.alignment = .center
        let headerBox = UIView(); headerBox.backgroundColor = Self.ink
        header.translatesAutoresizingMaskIntoConstraints = false
        headerBox.addSubview(header)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: headerBox.safeAreaLayoutGuide.topAnchor, constant: 10),
            header.bottomAnchor.constraint(equalTo: headerBox.bottomAnchor, constant: -12),
            header.leadingAnchor.constraint(equalTo: headerBox.leadingAnchor, constant: 16),
            header.trailingAnchor.constraint(equalTo: headerBox.trailingAnchor, constant: -8),
        ])

        banner.numberOfLines = 0; banner.font = .systemFont(ofSize: 14, weight: .bold)
        pin(banner, in: bannerBox, top: 10, bottom: 10, leading: 16, trailing: 16)

        segments.selectedSegmentIndex = 0
        segments.addTarget(self, action: #selector(tabChanged), for: .valueChanged)
        let segBox = UIView(); segBox.backgroundColor = .white
        pin(segments, in: segBox, top: 8, bottom: 8, leading: 12, trailing: 12)

        content.axis = .vertical; content.spacing = 12
        pin(content, in: scroll, top: 12, bottom: 24, leading: 12, trailing: 12, matchWidth: scroll.frameLayoutGuide)

        let footer = UIStackView(arrangedSubviews: [
            button("Copy report", primary: true, #selector(copyReport)),
            button("Refresh", primary: false, #selector(refreshTapped)),
            button("Clear log", primary: false, #selector(clearTapped)),
        ])
        footer.spacing = 8; footer.distribution = .fillEqually
        let footerBox = UIView(); footerBox.backgroundColor = .white
        pin(footer, in: footerBox, top: 8, bottom: 8, leading: 12, trailing: 12)

        let root = UIStackView(arrangedSubviews: [headerBox, bannerBox, segBox, scroll, footerBox])
        root.axis = .vertical
        root.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(root)
        let g = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: view.topAnchor), root.bottomAnchor.constraint(equalTo: g.bottomAnchor),
            root.leadingAnchor.constraint(equalTo: view.leadingAnchor), root.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        render()
    }

    public override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    @objc private func closeTapped() { dismiss(animated: true) }
    @objc private func tabChanged() { currentTab = Tab(rawValue: segments.selectedSegmentIndex) ?? .overview; render() }
    @objc private func refreshTapped() { render() }
    @objc private func clearTapped() { AdsKitIos.shared.clearLog(); render() }
    @objc private func copyReport() {
        UIPasteboard.general.string = fullReport()
        let a = UIAlertController(title: nil, message: "Report copied (no keys, no config)", preferredStyle: .alert)
        present(a, animated: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { a.dismiss(animated: true) }
    }

    // MARK: data

    private func logLines() -> [String] { AdsKitIos.shared.logLinesSnapshot() }
    private func isProblem(_ l: String) -> Bool { l.contains("/W:") || l.contains("/E:") }

    private static let failedAt = try! NSRegularExpression(pattern: #"^(.+?) ad failed to load at (\S+?): (.*)$"#)
    private static let unavailableAt = try! NSRegularExpression(pattern: #"^(.+?) ad unavailable at (\S+?)\. (.*)$"#)

    private func message(of line: String) -> String {
        guard let r = line.range(of: ": ") else { return line }
        return String(line[r.upperBound...])
    }

    private func match(_ re: NSRegularExpression, _ s: String) -> [String]? {
        let ns = s as NSString
        guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (1..<m.numberOfRanges).map { ns.substring(with: m.range(at: $0)) }
    }

    // MARK: render

    private func render() {
        let info = AdsKitIos.shared.debugInfo()
        let problems = logLines().filter(isProblem)
        let missing = setupChecks().filter { !$0.ok && $0.required }.count
        let tone: Tone = (missing > 0 || info.overview.contains { $0.hasPrefix("Subscription") && $0.contains("NOT subscribed") }) ? .bad
            : (!info.hints.isEmpty ? .warn : .ok)
        bannerBox.backgroundColor = bg(tone)
        banner.textColor = fg(tone)
        banner.text = tone == .ok ? "Healthy: nothing is blocking ads"
            : tone == .warn ? "\(info.hints.count) thing(s) to look at" : "Ads are blocked or the app setup is incomplete"
        segments.setTitle(problems.isEmpty ? "Issues" : "Issues (\(problems.count))", forSegmentAt: Tab.issues.rawValue)

        content.arrangedSubviews.forEach { $0.removeFromSuperview() }
        switch currentTab {
        case .overview: overview(info)
        case .issues: issues(problems)
        case .log: log()
        case .setup: setup()
        case .adapters: adapters()
        case .config: config()
        }
        scroll.setContentOffset(.zero, animated: false)
    }

    private func overview(_ info: AdsKitIos.DebugInfo) {
        if !info.hints.isEmpty { content.addArrangedSubview(card("Needs attention") { c in info.hints.forEach { c.addArrangedSubview(self.note($0, .warn)) } }) }
        content.addArrangedSubview(card("State") { c in
            info.overview.forEach { line in
                if let r = line.range(of: ": ") {
                    let key = String(line[..<r.lowerBound]), value = String(line[r.upperBound...])
                    c.addArrangedSubview(self.row(key, value, self.toneOf(key, value)))
                } else { c.addArrangedSubview(self.row("Info", line, .none)) }
            }
        })
        if !info.timings.isEmpty {
            content.addArrangedSubview(card("Start-up timings") { c in
                info.timings.forEach { c.addArrangedSubview(self.note($0, ($0.lowercased().contains("failed") || $0.lowercased().contains("timed out")) ? .bad : .none)) }
            })
        }
    }

    private func issues(_ problems: [String]) {
        var last: [String: (String, String)] = [:]
        var order: [String] = []
        for line in problems {
            let m = message(of: line)
            var hit: (String, String, String)?
            if let g = match(Self.failedAt, m) { hit = (g[1], g[0], "\(g[0]) ad: the network said \(g[2])") }
            else if let g = match(Self.unavailableAt, m) { hit = (g[1], g[0], "\(g[0]) ad: \(g[2])") }
            if let (placement, format, why) = hit {
                let key = placement + "|" + format
                if last[key] == nil { order.append(key) }
                last[key] = (placement, why)
            }
        }
        content.addArrangedSubview(card("Last failure per placement") { c in
            if order.isEmpty { c.addArrangedSubview(self.note("No ad failures recorded.", .ok)) }
            order.forEach { if let v = last[$0] { c.addArrangedSubview(self.row(v.0, v.1, .bad)) } }
        })
        content.addArrangedSubview(card("Warnings and errors, newest first") { c in
            if problems.isEmpty { c.addArrangedSubview(self.note("None recorded this run.", .ok)) }
            problems.reversed().forEach { c.addArrangedSubview(self.note($0, $0.contains("/E:") ? .bad : .warn)) }
        })
    }

    private func log() {
        content.addArrangedSubview(chips(["All", "Warnings+", "Errors"], selected: levelFilter) { self.levelFilter = $0; self.render() })
        let all = logLines()
        let tags = Array(Set(all.compactMap { $0.components(separatedBy: "/").first }.filter { $0.hasPrefix("AKS_") })).sorted()
        let labels = ["All areas"] + tags.map { String($0.dropFirst(4)).capitalized }
        let selected = areaFilter.flatMap { tags.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
        content.addArrangedSubview(chips(labels, selected: selected) { i in self.areaFilter = i == 0 ? nil : tags[i - 1]; self.render() })
        let rows = all.filter { l in
            (areaFilter == nil || l.hasPrefix(areaFilter! + "/")) && {
                switch levelFilter { case 1: return l.contains("/W:") || l.contains("/E:"); case 2: return l.contains("/E:"); default: return true }
            }()
        }
        content.addArrangedSubview(card("\(rows.count) line(s), oldest first") { c in
            if rows.isEmpty { c.addArrangedSubview(self.note("Nothing matches.", .none)); return }
            let text = NSMutableAttributedString()
            for l in rows {
                let color: UIColor = l.contains("/E:") ? Self.badFg : l.contains("/W:") ? Self.warnFg : l.contains("/D:") ? Self.dim : Self.ink
                text.append(NSAttributedString(string: l + "\n", attributes: [.foregroundColor: color, .font: UIFont.monospacedSystemFont(ofSize: 11, weight: .regular)]))
            }
            let tv = UITextView(); tv.isEditable = false; tv.isScrollEnabled = false; tv.backgroundColor = .clear
            tv.textContainerInset = .zero; tv.textContainer.lineFragmentPadding = 0
            tv.attributedText = text
            c.addArrangedSubview(tv)
        })
    }

    private func setup() {
        let info = AdsKitIos.shared.debugInfo()
        let checks = setupChecks(info)
        let missing = checks.filter { !$0.ok && $0.required }
        content.addArrangedSubview(card(missing.isEmpty ? "Host app setup looks complete" : "\(missing.count) required item(s) missing") { c in
            CheckGroup.allCases.forEach { g in
                let n = checks.filter { $0.group == g }.count
                let m = missing.filter { $0.group == g }.count
                if n > 0 { c.addArrangedSubview(self.row(g.title, m == 0 ? "OK" : "\(m) missing", m == 0 ? .ok : .bad)) }
            }
        })
        CheckGroup.allCases.forEach { g in
            let items = checks.filter { $0.group == g }
            if items.isEmpty { return }
            content.addArrangedSubview(card(g.title) { c in
                items.forEach { chk in
                    let tone: Tone = chk.ok ? .ok : (chk.required ? .bad : .warn)
                    c.addArrangedSubview(self.row(chk.name, chk.ok ? "OK" : (chk.required ? "Missing" : "Optional"), tone))
                    if !chk.ok { c.addArrangedSubview(self.note(chk.detail, chk.required ? .bad : .none)) }
                }
            })
        }
    }

    private static var adapterReport: AdapterReport?
    private static var adapterScanning = false

    /// No fixed list: the report is what `IosAdapterScanner` found in the app, the same one a DEV build sends to the server. Built once, off the main thread.
    private func adapters() {
        guard let report = Self.adapterReport else {
            content.addArrangedSubview(card("Mediation adapters") { c in c.addArrangedSubview(self.note("Scanning the app for adapters and SDKs...", .none)) })
            if !Self.adapterScanning {
                Self.adapterScanning = true
                DispatchQueue.global(qos: .utility).async {
                    let result = IosAdapterScanner.report()
                    DispatchQueue.main.async {
                        Self.adapterReport = result
                        Self.adapterScanning = false
                        if self.currentTab == .adapters { self.render() }
                    }
                }
            }
            return
        }
        content.addArrangedSubview(card("About this tab") { c in
            c.addArrangedSubview(self.note("The adapters and SDKs below are exactly what a DEV build reports to the server: nothing is matched against a fixed list. A version of \"unknown\" means the adapter did not tell it. It does not prove an adapter works with the ad SDK version in use: use the MAX Mediation Debugger and the AdMob Ad Inspector for that.", .none))
        })
        func layer(_ title: String, _ entries: [AdapterEntry]) {
            content.addArrangedSubview(card(title) { c in
                c.addArrangedSubview(self.row("Adapters found", "\(entries.count)", .none))
                entries.forEach { e in c.addArrangedSubview(self.row(e.network, e.version, e.version == IosAdapterScanner.unknownVersion ? .warn : .ok)) }
            })
        }
        layer("AppLovin MAX adapters", report.max)
        layer("AdMob adapters", report.admob)
        content.addArrangedSubview(card("SDKs (sent as pentabit_analytics)") { c in
            report.sdks.forEach { c.addArrangedSubview(self.row($0.name, $0.added ? "Added (\($0.version))" : "Not added", $0.added ? .ok : .none)) }
        })
    }

    private func config() {
        content.addArrangedSubview(card("Decrypted config") { c in
            c.addArrangedSubview(self.note("Contains real keys and the token. Development builds only; never share a screenshot of this tab.", .warn))
            let tv = UITextView(); tv.isEditable = false; tv.isScrollEnabled = false; tv.backgroundColor = .clear
            tv.textContainerInset = .zero; tv.textContainer.lineFragmentPadding = 0
            tv.font = .monospacedSystemFont(ofSize: 11, weight: .regular); tv.textColor = Self.ink
            tv.text = AdsKitIos.shared.decryptedConfigJson() ?? "No config saved yet."
            c.addArrangedSubview(self.row("Remote Config key", AdsKitIos.shared.configSourceKey ?? "the saved copy / none yet", .none))
            c.addArrangedSubview(tv)
        })
        content.addArrangedSubview(card("Decrypted paywall config") { c in
            c.addArrangedSubview(self.note("Contains the token. Development builds only; never share a screenshot of this tab.", .warn))
            c.addArrangedSubview(self.row("Remote Config key", AdsKitIos.shared.paywallRcKey, .none))
            c.addArrangedSubview(self.row("Loaded from", AdsKitIos.shared.paywallConfigSourceKey ?? "the saved copy / none yet", .none))
            let tv = UITextView(); tv.isEditable = false; tv.isScrollEnabled = false; tv.backgroundColor = .clear
            tv.textContainerInset = .zero; tv.textContainer.lineFragmentPadding = 0
            tv.font = .monospacedSystemFont(ofSize: 11, weight: .regular); tv.textColor = Self.ink
            tv.text = AdsKitIos.shared.decryptedPaywallConfigJson() ?? "No paywall config saved yet."
            c.addArrangedSubview(tv)
        })
    }

    // MARK: host app checks

    fileprivate enum CheckGroup: CaseIterable {
        case plist, mediation, firebase, reporting, privacy, core
        var title: String {
            switch self {
            case .plist: return "Info.plist and app files"
            case .mediation: return "Ad networks and consent"
            case .firebase: return "Firebase (config and events)"
            case .reporting: return "Reporting and attribution"
            case .privacy: return "Privacy and tracking"
            case .core: return "SDK core"
            }
        }
    }
    fileprivate struct Check { let group: CheckGroup; let name: String; let ok: Bool; let required: Bool; let detail: String }

    private func classExists(_ names: String...) -> Bool { names.contains { NSClassFromString($0) != nil } }

    private func setupChecks(_ debug: AdsKitIos.DebugInfo? = nil) -> [Check] {
        let dbg = debug ?? AdsKitIos.shared.debugInfo()
        let info = Bundle.main.infoDictionary ?? [:]
        var out: [Check] = []
        func add(_ g: CheckGroup, _ name: String, _ ok: Bool, required: Bool, _ fix: String) { out.append(Check(group: g, name: name, ok: ok, required: required, detail: fix)) }

        // ---- Info.plist and app files ----
        let admobId = (info["GADApplicationIdentifier"] as? String) ?? ""
        add(.plist, "GADApplicationIdentifier", admobId.contains("~"), required: true,
            "Add GADApplicationIdentifier (your AdMob iOS app id, ca-app-pub-…~…) to Info.plist. The AdMob SDK crashes at start without it\(admobId.isEmpty ? "" : " (found \"\(admobId)\", which is not an app id)").")
        let skan = (info["SKAdNetworkItems"] as? [[String: Any]])?.compactMap { $0["SKAdNetworkIdentifier"] as? String } ?? []
        add(.plist, "SKAdNetworkItems: Google", skan.contains("cstr6suwn9.skadnetwork"), required: false,
            "Add Google's SKAdNetworkIdentifier entries (cstr6suwn9.skadnetwork and the rest of Google's list) to Info.plist so ad installs can be attributed.")
        add(.plist, "SKAdNetworkItems: AppLovin", !dbg.maxExpected || skan.contains("ludvb6z3bs.skadnetwork"), required: false,
            "MAX is enabled: add AppLovin's SKAdNetworkIdentifier list (ludvb6z3bs.skadnetwork and the rest) to Info.plist.")
        let plistPath = Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist")
        let plist = plistPath.flatMap { NSDictionary(contentsOfFile: $0) }
        add(.plist, "GoogleService-Info.plist", plistPath != nil, required: true,
            "Add GoogleService-Info.plist from the Firebase console to the app target (tick the target). Remote Config and Analytics cannot work without it.")
        let thisBundle = Bundle.main.bundleIdentifier ?? ""
        let plistBundle = (plist?["BUNDLE_ID"] as? String) ?? ""
        add(.plist, "GoogleService-Info bundle id", plist == nil || plistBundle == thisBundle, required: true,
            "The plist is for \"\(plistBundle)\" but the app is \"\(thisBundle)\". Download the plist for this bundle id (the ads JSON is also encrypted per bundle id).")
        add(.plist, "Remote config defaults (optional)", Bundle.main.path(forResource: "remote_config_defaults", ofType: "plist") != nil, required: false,
            "Add remote_config_defaults.plist with the default AKS_V2_IOS_* values so the first offline launch has a config.")

        // ---- Ad networks and consent ----
        add(.mediation, "Google Mobile Ads (AdMob) SDK", classExists("GADMobileAds", "GoogleMobileAds.MobileAds"), required: true,
            "Add Google-Mobile-Ads-SDK (pod 'Google-Mobile-Ads-SDK', '~> 12.0' or the Swift package). Without it no ad loads.")
        add(.mediation, "Google UMP (consent) SDK", classExists("UMPConsentInformation"), required: true,
            "Add GoogleUserMessagingPlatform (pod 'GoogleUserMessagingPlatform', '~> 3.0'). Consent, and so every ad request, depends on it.")
        add(.mediation, "AppLovin MAX SDK", classExists("ALSdk"), required: dbg.maxExpected,
            dbg.maxExpected ? "MAX is enabled in the config but its SDK is not in the app: add pod 'AppLovinSDK', '~> 13.0'. MAX fallback ads will never load."
                            : "Not needed while MAX is disabled in the config. To use it add pod 'AppLovinSDK', '~> 13.0'.")

        // ---- Firebase ----
        add(.firebase, "Firebase core", classExists("FIRApp"), required: true, "Add pod 'FirebaseCore'.")
        add(.firebase, "Firebase Remote Config", classExists("FIRRemoteConfig"), required: true, "Add pod 'FirebaseRemoteConfig'. The ads JSON is fetched with it.")
        add(.firebase, "Firebase Analytics", classExists("FIRAnalytics"), required: true,
            "Add pod 'FirebaseAnalytics'. SDK events (screens, clicks) and the MAX ad_impression event go through it.")
        add(.firebase, "Firebase configured", FirebaseApp.app() != nil, required: true, "Call FirebaseApp.configure() before AdsKitSDK.start.")

        // ---- Reporting and attribution ----
        func partner(_ key: String, _ label: String, library: Bool, pod: String) {
            let needed = dbg.mmpRequired.contains(key)
            add(.reporting, "\(label) library", library, required: needed,
                needed ? "The JSON switches \(label) on but its library is not in the app: add \(pod). Its revenue events are dropped until then."
                       : "Not used while the JSON has it off. To use it add \(pod).")
            // The library can be in the app while this build of the SDK bridge was compiled without it (package mode): the sink is then missing.
            add(.reporting, "\(label) integration compiled in", !library || BuiltInRevenueSinks.compiledPartners.contains(key), required: needed,
                "\(label) is in the app but the SDK's Swift bridge was built without it, so no \(label) events are sent. Add the \(label) product to the AdsKitIosBridge package dependencies, or use the bridge sources directly in the app target.")
        }
        partner("SOLAR_ENGINE", "Solar Engine", library: classExists("SolarEngineSDK"), pod: "pod 'SolarEngineSDKiOSInter'")
        partner("APPSFLYER", "AppsFlyer", library: classExists("AppsFlyerLib"), pod: "pod 'AppsFlyerFramework'")
        partner("ADJUST", "Adjust", library: classExists("Adjust", "ADJConfig"), pod: "pod 'Adjust', '~> 5.0'")

        // ---- Privacy and tracking ----
        add(.privacy, "NSUserTrackingUsageDescription", info["NSUserTrackingUsageDescription"] != nil, required: true,
            "Add the App Tracking text to Info.plist. Without it the tracking prompt cannot be shown (and the App Store rejects the app if it tracks).")
        add(.privacy, "Privacy manifest (PrivacyInfo.xcprivacy)", Bundle.main.path(forResource: "PrivacyInfo", ofType: "xcprivacy") != nil, required: false,
            "Add PrivacyInfo.xcprivacy to the app target: declare tracking, the ad domains and the data you collect. App Store review expects it.")
        #if canImport(AppTrackingTransparency)
        let att = ATTrackingManager.trackingAuthorizationStatus
        add(.privacy, "Tracking permission (ATT)", att == .authorized, required: false,
            att == .notDetermined ? "Not asked yet: the prompt shows once the app is active. Until then ads are non-personalized."
                : "The user did not allow tracking, so ads are non-personalized (they still show).")
        #endif

        // ---- SDK core ----
        add(.core, "SDK started", AdsKitIos.shared.enabled, required: true, "Call AdsKitSDK.start(host:) once at launch (after FirebaseApp.configure()).")
        return out
    }

    // MARK: report

    private func fullReport() -> String {
        let info = AdsKitIos.shared.debugInfo()
        var s = "SDK report  \(Bundle.main.bundleIdentifier ?? "")\n\n-- Why ads may not work --\n"
        s += info.hints.isEmpty ? "nothing blocking\n" : info.hints.map { "! \($0)\n" }.joined()
        s += "\n-- State --\n" + info.overview.joined(separator: "\n")
        s += "\n\n-- Start-up timings --\n" + info.timings.joined(separator: "\n")
        s += "\n\n-- Host setup --\n" + setupChecks().map { ($0.ok ? "  OK   " : ($0.required ? "  MISS " : "  WARN ")) + $0.name + ($0.ok ? "" : " : \($0.detail)") }.joined(separator: "\n")
        s += "\n\n-- Log --\n" + logLines().joined(separator: "\n")
        return s // the config JSON is deliberately not included
    }

    // MARK: view helpers

    private func toneOf(_ key: String, _ value: String) -> Tone {
        let v = value.lowercased()
        if key.hasPrefix("SDK version") || key.hasPrefix("Config") || key.hasPrefix("Session") || key.hasPrefix("Ad mode") { return .none }
        if v.contains("not subscribed") || v.contains("failed") { return .bad }
        if v.contains("not ready") || v.contains("no answer") || v.contains("disabled") || v.hasPrefix("false") || v.contains("no_internet") || v.contains("ad_blocker") { return .warn }
        if v.hasPrefix("ready") || v.hasPrefix("subscribed") || v.hasPrefix("true") || v.hasPrefix("ads can run") { return .ok }
        return .none
    }
    private func fg(_ t: Tone) -> UIColor { switch t { case .ok: return Self.okFg; case .warn: return Self.warnFg; case .bad: return Self.badFg; case .none: return Self.dim } }
    private func bg(_ t: Tone) -> UIColor { switch t { case .ok: return Self.okBg; case .warn: return Self.warnBg; case .bad: return Self.badBg; case .none: return Self.line } }

    private func label(_ text: String, _ size: CGFloat, _ weight: UIFont.Weight, _ color: UIColor) -> UILabel {
        let l = UILabel(); l.text = text; l.font = .systemFont(ofSize: size, weight: weight); l.textColor = color; l.numberOfLines = 0
        return l
    }

    private func pin(_ v: UIView, in box: UIView, top: CGFloat, bottom: CGFloat, leading: CGFloat, trailing: CGFloat, matchWidth: UILayoutGuide? = nil) {
        v.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(v)
        let guide = (box as? UIScrollView)?.contentLayoutGuide
        NSLayoutConstraint.activate([
            v.topAnchor.constraint(equalTo: guide?.topAnchor ?? box.topAnchor, constant: top),
            v.bottomAnchor.constraint(equalTo: guide?.bottomAnchor ?? box.bottomAnchor, constant: -bottom),
            v.leadingAnchor.constraint(equalTo: guide?.leadingAnchor ?? box.leadingAnchor, constant: leading),
            v.trailingAnchor.constraint(equalTo: guide?.trailingAnchor ?? box.trailingAnchor, constant: -trailing),
        ])
        if let w = matchWidth { v.widthAnchor.constraint(equalTo: w.widthAnchor, constant: -(leading + trailing)).isActive = true }
    }

    private func button(_ title: String, primary: Bool, _ action: Selector) -> UIButton {
        let b = UIButton(type: .system)
        b.setTitle(title, for: .normal); b.titleLabel?.font = .systemFont(ofSize: 13, weight: .bold)
        b.setTitleColor(primary ? .white : Self.ink, for: .normal)
        b.backgroundColor = primary ? UIColor(red: 0.15, green: 0.39, blue: 0.92, alpha: 1) : .white
        b.layer.cornerRadius = 10; b.layer.borderWidth = 1; b.layer.borderColor = (primary ? UIColor.clear : Self.line).cgColor
        b.heightAnchor.constraint(equalToConstant: 42).isActive = true
        b.addTarget(self, action: action, for: .touchUpInside)
        return b
    }

    private func card(_ title: String, _ fill: (UIStackView) -> Void) -> UIView {
        let stack = UIStackView(); stack.axis = .vertical; stack.spacing = 6
        stack.addArrangedSubview(label(title, 13, .bold, Self.dim))
        fill(stack)
        let box = UIView(); box.backgroundColor = .white
        box.layer.cornerRadius = 14; box.layer.borderWidth = 1; box.layer.borderColor = Self.line.cgColor
        pin(stack, in: box, top: 12, bottom: 12, leading: 14, trailing: 14)
        return box
    }

    private func row(_ key: String, _ value: String, _ tone: Tone) -> UIView {
        let k = label(key, 12.5, .regular, Self.dim)
        let v = label(value, 13, .regular, tone == .none ? Self.ink : fg(tone))
        k.widthAnchor.constraint(equalToConstant: 112).isActive = true
        k.setContentCompressionResistancePriority(.required, for: .horizontal)
        let h = UIStackView(arrangedSubviews: [k, v]); h.spacing = 8; h.alignment = .top
        return h
    }

    private func note(_ text: String, _ tone: Tone) -> UIView {
        let l = label(text, 12.5, .regular, tone == .none ? Self.ink : fg(tone))
        let box = UIView(); box.backgroundColor = tone == .none ? Self.page : bg(tone); box.layer.cornerRadius = 8
        pin(l, in: box, top: 8, bottom: 8, leading: 10, trailing: 10)
        return box
    }

    private func chips(_ labels: [String], selected: Int, _ pick: @escaping (Int) -> Void) -> UIView {
        let stack = UIStackView(); stack.spacing = 6
        for (i, text) in labels.enumerated() {
            let b = UIButton(type: .system)
            b.setTitle(text, for: .normal); b.titleLabel?.font = .systemFont(ofSize: 12.5, weight: i == selected ? .bold : .regular)
            b.setTitleColor(i == selected ? .white : Self.ink, for: .normal)
            b.backgroundColor = i == selected ? UIColor(red: 0.15, green: 0.39, blue: 0.92, alpha: 1) : .white
            b.layer.cornerRadius = 16; b.layer.borderWidth = 1; b.layer.borderColor = Self.line.cgColor
            b.contentEdgeInsets = UIEdgeInsets(top: 6, left: 12, bottom: 6, right: 12)
            b.addAction(UIAction { _ in pick(i) }, for: .touchUpInside)
            stack.addArrangedSubview(b)
        }
        let sv = UIScrollView(); sv.showsHorizontalScrollIndicator = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        sv.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: sv.contentLayoutGuide.topAnchor), stack.bottomAnchor.constraint(equalTo: sv.contentLayoutGuide.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: sv.contentLayoutGuide.leadingAnchor), stack.trailingAnchor.constraint(equalTo: sv.contentLayoutGuide.trailingAnchor),
            sv.heightAnchor.constraint(equalToConstant: 34),
        ])
        return sv
    }
}
