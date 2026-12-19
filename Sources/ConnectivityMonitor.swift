#if ADSKIT_IN_SHARED_FRAMEWORK
import Shared
#else
import AdsKit
#endif
import Network

/// Internet reachability for the ads gate (NWPathMonitor).
public final class ConnectivityMonitor: NSObject, IosConnectivitySource {
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "adskit.connectivity")
    private var online = true
    private var onChange: (() -> Void)?

    public override init() {
        super.init()
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            let now = path.status == .satisfied
            let changed = now != self.online
            self.online = now
            if changed { DispatchQueue.main.async { self.onChange?() } }
        }
        monitor.start(queue: queue)
    }

    public func isOnline() -> Bool { online }

    public func setOnChange(onChange: @escaping () -> Void) { self.onChange = onChange }
}
