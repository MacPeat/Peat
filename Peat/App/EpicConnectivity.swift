import Foundation
import Network
import Synchronization

/// A known missing network path skips Epic's preflight. Until the first path arrives,
/// the bounded check still runs; reachability alone cannot say whether Epic will answer.
final class EpicConnectivity: Sendable {
    private let monitor = NWPathMonitor()
    private let offline = Mutex(false)

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            offline.withLock { $0 = path.status == .unsatisfied }
        }
        monitor.start(queue: DispatchQueue(label: "de.himbeles.Peat.epic-connectivity"))
    }

    var isOffline: Bool { offline.withLock { $0 } }
    deinit { monitor.cancel() }
}
