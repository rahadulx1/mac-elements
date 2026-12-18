import Darwin

/// Cumulative byte counters per interface, via the routing-socket interface list (64-bit counters).
/// nil when the sysctl fails.
public func readInterfaceCounters() -> [String: NetCounters]? {
    var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
    var length = 0
    guard sysctl(&mib, UInt32(mib.count), nil, &length, nil, 0) == 0, length > 0 else { return nil }
    var buffer = [UInt8](repeating: 0, count: length)
    guard sysctl(&mib, UInt32(mib.count), &buffer, &length, nil, 0) == 0 else { return nil }

    var result: [String: NetCounters] = [:]
    buffer.withUnsafeBytes { raw in
        var offset = 0
        while offset + MemoryLayout<if_msghdr>.size <= length {
            let hdr = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
            let msgLen = Int(hdr.ifm_msglen)
            if msgLen <= 0 || offset + msgLen > length { break }
            if Int32(hdr.ifm_type) == RTM_IFINFO2, msgLen >= MemoryLayout<if_msghdr2>.size {
                let info = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                var nameBuf = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                if if_indextoname(UInt32(info.ifm_index), &nameBuf) != nil {
                    let name = String(cString: nameBuf)
                    let flags = Int32(info.ifm_flags)
                    if includeInterface(name, isUp: flags & IFF_UP != 0, isLoopback: flags & IFF_LOOPBACK != 0) {
                        result[name] = NetCounters(rx: info.ifm_data.ifi_ibytes, tx: info.ifm_data.ifi_obytes)
                    }
                }
            }
            offset += msgLen
        }
    }
    return result
}
