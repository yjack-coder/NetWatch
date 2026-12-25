import Foundation
import Network

final class NetworkPathMonitor {
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "netwatch.network-path", qos: .utility)

    func start(onChange: @escaping @Sendable (Bool, String) -> Void) {
        monitor.pathUpdateHandler = { path in
            let available = path.status == .satisfied
            let interface: String
            if !available { interface = "No usable network path" }
            else if path.usesInterfaceType(.wiredEthernet) { interface = "Ethernet" }
            else if path.usesInterfaceType(.wifi) { interface = "Wi-Fi" }
            else if path.usesInterfaceType(.cellular) { interface = "Cellular" }
            else { interface = "Network" }
            onChange(available, interface)
        }
        monitor.start(queue: queue)
    }

    func stop() { monitor.cancel() }

    deinit { monitor.cancel() }
}
