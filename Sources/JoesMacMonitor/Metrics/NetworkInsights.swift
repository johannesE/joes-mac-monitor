import Darwin
import Foundation
import SystemConfiguration

/// Local-interface facts only. This deliberately does not enumerate remote endpoints or map traffic to processes.
struct NetworkInterfaceDetails: Equatable, Sendable {
    let name: String
    let ipv4Address: String?
    let isUp: Bool
    let supportsMulticast: Bool

    var displayName: String {
        if name.hasPrefix("en") { return "Wi‑Fi or Ethernet (\(name))" }
        if name.hasPrefix("pdp_ip") { return "Cellular (\(name))" }
        if name.hasPrefix("utun") || name.hasPrefix("ipsec") { return "VPN tunnel (\(name))" }
        return name
    }

    var statusDescription: String { isUp ? "Connected" : "Not connected" }

    /// getifaddrs returns one record per address family (link, IPv4, IPv6) for each interface.
    /// Combine every record for `name` rather than trusting whichever comes first.
    static func make(name: String, records: [InterfaceAddressRecord]) -> NetworkInterfaceDetails {
        let matching = records.filter { $0.name == name }
        let flags = matching.reduce(Int32(0)) { $0 | $1.flags }
        return NetworkInterfaceDetails(
            name: name,
            ipv4Address: matching.lazy.compactMap(\.ipv4Address).first,
            isUp: flags & IFF_UP != 0,
            supportsMulticast: flags & IFF_MULTICAST != 0
        )
    }
}

struct InterfaceAddressRecord: Equatable, Sendable {
    let name: String
    let flags: Int32
    let ipv4Address: String?
}

func interfaceAddressRecords() -> [InterfaceAddressRecord] {
    var addresses: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&addresses) == 0, let first = addresses else { return [] }
    defer { freeifaddrs(addresses) }
    var records: [InterfaceAddressRecord] = []
    var cursor: UnsafeMutablePointer<ifaddrs>? = first
    while let item = cursor {
        let interface = item.pointee
        records.append(InterfaceAddressRecord(
            name: String(cString: interface.ifa_name),
            flags: Int32(interface.ifa_flags),
            ipv4Address: ipv4Address(from: interface.ifa_addr)
        ))
        cursor = interface.ifa_next
    }
    return records
}

func primaryNetworkDetails(name: String?) -> NetworkInterfaceDetails? {
    guard let name else { return nil }
    return NetworkInterfaceDetails.make(name: name, records: interfaceAddressRecords())
}

func ipv4Address(from address: UnsafeMutablePointer<sockaddr>?) -> String? {
    guard let address, address.pointee.sa_family == UInt8(AF_INET) else { return nil }
    var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
    let result = getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
    return result == 0 ? string(fromCBuffer: host) : nil
}

// One store for the app's lifetime; creating a session per call is wasteful. Only used on the main actor.
nonisolated(unsafe) private let dynamicStore = SCDynamicStoreCreate(nil, "Joe's Mac Monitor" as CFString, nil, nil)

func primaryNetworkInterface() -> String? {
    guard let dynamicStore,
          let values = SCDynamicStoreCopyValue(dynamicStore, "State:/Network/Global/IPv4" as CFString) as? [String: Any] else { return nil }
    return values[kSCDynamicStorePropNetPrimaryInterface as String] as? String
}
