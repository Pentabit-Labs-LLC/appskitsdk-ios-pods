#if ADSKIT_IN_SHARED_FRAMEWORK
import Shared
#else
import AdsKit
#endif
import UIKit

/// The view controller ads and consent forms are presented from: the top-most one of the key window.
enum Presenter {
    static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap { $0.windows }.first(where: { $0.isKeyWindow }) ?? scenes.flatMap { $0.windows }.first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }

    static func onMain(_ work: @escaping () -> Void) {
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }
}

/// Kotlin function types with primitive arguments arrive boxed (KotlinBoolean, KotlinDouble); these keep the call sites readable.
extension KotlinBoolean {
    static func of(_ value: Bool) -> KotlinBoolean { KotlinBoolean(bool: value) }
}
