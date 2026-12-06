import Darwin
import Foundation

struct NetworkCounter: Equatable, Sendable { let received: UInt64; let sent: UInt64 }
struct NetworkRates: Equatable, Sendable { let received: Int64; let sent: Int64 }

struct InterfaceCounterRecord: Equatable, Sendable {
    let name: String
    let flags: Int32
    let counter: NetworkCounter
}

/// 64-bit per-interface byte counters from the routing sysctl. getifaddrs' `if_data`
/// counters are 32-bit and wrap every 4 GiB, which silently drops samples on fast links.
func interfaceCounterRecords() -> [InterfaceCounterRecord] {
    var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
    var length = 0
    guard sysctl(&mib, u_int(mib.count), nil, &length, nil, 0) == 0, length > 0 else { return [] }
    var buffer = [UInt8](repeating: 0, count: length)
    guard sysctl(&mib, u_int(mib.count), &buffer, &length, nil, 0) == 0 else { return [] }

    var records: [InterfaceCounterRecord] = []
    buffer.withUnsafeBytes { raw in
        var offset = 0
        while offset + MemoryLayout<if_msghdr>.size <= length {
            let header = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
            let messageLength = Int(header.ifm_msglen)
            guard messageLength > 0 else { break }
            if Int32(header.ifm_type) == RTM_IFINFO2, offset + MemoryLayout<if_msghdr2>.size <= length {
                let message = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                var nameBuffer = [CChar](repeating: 0, count: Int(IF_NAMESIZE) + 1)
                if if_indextoname(UInt32(message.ifm_index), &nameBuffer) != nil {
                    records.append(InterfaceCounterRecord(
                        name: string(fromCBuffer: nameBuffer),
                        flags: message.ifm_flags,
                        counter: NetworkCounter(received: message.ifm_data.ifi_ibytes, sent: message.ifm_data.ifi_obytes)
                    ))
                }
            }
            offset += messageLength
        }
    }
    return records
}

/// Counts only the primary interface when macOS reports one; otherwise physical-looking links.
func selectCounters(_ records: [InterfaceCounterRecord], primary: String?) -> [String: NetworkCounter] {
    var result: [String: NetworkCounter] = [:]
    for record in records where record.flags & IFF_LOOPBACK == 0 && record.flags & IFF_UP != 0 {
        let isFallbackPhysical = record.name.hasPrefix("en") || record.name.hasPrefix("eth") || record.name.hasPrefix("pdp_ip")
        if let primary { guard record.name == primary else { continue } } else { guard isFallbackPhysical else { continue } }
        result[record.name] = record.counter
    }
    return result
}

func networkRates(current: [String: NetworkCounter], previous: [String: NetworkCounter], elapsed: TimeInterval) -> NetworkRates {
    var received: UInt64 = 0, sent: UInt64 = 0
    for (name, counter) in current {
        guard let old = previous[name], counter.received >= old.received, counter.sent >= old.sent else { continue }
        received += counter.received - old.received
        sent += counter.sent - old.sent
    }
    let seconds = max(elapsed, 0.1)
    return NetworkRates(received: Int64(Double(received) / seconds), sent: Int64(Double(sent) / seconds))
}

/// Holds the previous counters so the first read yields nil instead of a lifetime total or a zero.
struct NetworkSampler {
    private var previous: [String: NetworkCounter]?
    private var previousDate: Date?

    mutating func sample(primary: String?, at date: Date) -> NetworkRates? {
        let current = selectCounters(interfaceCounterRecords(), primary: primary)
        defer { previous = current; previousDate = date }
        guard let previous, let previousDate else { return nil }
        return networkRates(current: current, previous: previous, elapsed: date.timeIntervalSince(previousDate))
    }
}
