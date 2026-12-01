import Darwin
import Foundation
import SystemConfiguration

/// Local-interface facts only. This deliberately does not enumerate remote endpoints or map traffic to processes.
struct NetworkInterfaceDetails: Equatable {
    let name: String
    let ipv4Address: String?
    let isUp: Bool
    let supportsMulticast: Bool

    var displayName: String {
        if name.hasPrefix("en") { return "Wi‑Fi or Ethernet (\(name))" }
        if name.hasPrefix("pdp_ip") { return "Cellular (\(name))" }
        return name
    }

    var statusDescription: String { isUp ? "Connected" : "Not connected" }
}

func primaryNetworkDetails() -> NetworkInterfaceDetails? {
    guard let name = primaryNetworkInterface() else { return nil }
    var addresses: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&addresses) == 0, let first = addresses else { return nil }
    defer { freeifaddrs(addresses) }

    var cursor: UnsafeMutablePointer<ifaddrs>? = first
    while let item = cursor {
        let interface = item.pointee
        guard String(cString: interface.ifa_name) == name else { cursor = interface.ifa_next; continue }
        let flags = Int32(interface.ifa_flags)
        let address = ipv4Address(from: interface.ifa_addr)
        return NetworkInterfaceDetails(
            name: name,
            ipv4Address: address,
            isUp: flags & IFF_UP != 0,
            supportsMulticast: flags & IFF_MULTICAST != 0
        )
    }
    return NetworkInterfaceDetails(name: name, ipv4Address: nil, isUp: false, supportsMulticast: false)
}

func ipv4Address(from address: UnsafeMutablePointer<sockaddr>?) -> String? {
    guard let address, address.pointee.sa_family == UInt8(AF_INET) else { return nil }
    var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
    let result = getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
    return result == 0 ? String(cString: host) : nil
}
