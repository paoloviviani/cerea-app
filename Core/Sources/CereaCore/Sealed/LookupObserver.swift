#if os(macOS) || os(Linux)
import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Sees multicast DNS queries. A name ending in `.local` is looked up by multicast, which any
/// program may listen to beside the system's resolver (both set SO_REUSEPORT), without root. A
/// unique name in a query then shows that a page made the computer look it up. Ordinary DNS goes to
/// the DNS server and is not seen here. Whether it works on a given Mac is decided by the control.
public final class LookupObserver: @unchecked Sendable {
    private let lock = NSLock()
    private var packets: [[UInt8]] = []
    private var stopping = false
    private var fd: Int32 = -1
    private let done = DispatchGroup()
    public private(set) var port = 0

    /// `port` 0 and no `group` are for tests: any free port, unicast only.
    public init(port wanted: Int = 5353, group: String? = "224.0.0.251") throws {
        #if canImport(Darwin)
        fd = socket(AF_INET, SOCK_DGRAM, 0)
        #else
        fd = socket(AF_INET, Int32(SOCK_DGRAM.rawValue), 0)
        #endif
        guard fd >= 0 else { throw LeakListener.Unavailable(description: "no socket") }
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, SOL_SOCKET, SO_REUSEPORT, &one, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        #if canImport(Darwin)
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        #endif
        address.sin_port = UInt16(wanted).bigEndian
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let descriptor = fd
        let bound = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { raw -> Bool in
                bind(descriptor, raw, length) == 0 && getsockname(descriptor, raw, &length) == 0
            }
        }
        guard bound else { close(fd); throw LeakListener.Unavailable(description: "cannot listen on the multicast DNS port") }
        port = Int(UInt16(bigEndian: address.sin_port))
        if let group { try join(group) }
        done.enter()
        let finished = done
        Thread { [self] in
            var buffer = [UInt8](repeating: 0, count: 4096)
            while !locked({ stopping }) {
                var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                guard poll(&p, 1, 100) > 0 else { continue }
                let n = recv(fd, &buffer, buffer.count, 0)
                if n > 0 { locked { if packets.count < 20_000 { packets.append(Array(buffer[0..<n])) } } }
            }
            close(fd)
            finished.leave()
        }.start()
    }

    /// On the default interface and on every one with an IPv4 address: a query goes out on each.
    private func join(_ group: String) throws {
        var joined = false
        var interfaces = [in_addr()]
        var list: UnsafeMutablePointer<ifaddrs>?
        if getifaddrs(&list) == 0 {
            var next = list
            while let item = next?.pointee {
                next = item.ifa_next
                guard let a = item.ifa_addr, a.pointee.sa_family == sa_family_t(AF_INET) else { continue }
                interfaces.append(a.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr })
            }
            freeifaddrs(list)
        }
        for interface in interfaces {
            var request = ip_mreq()
            guard inet_pton(AF_INET, group, &request.imr_multiaddr) == 1 else { break }
            request.imr_interface = interface
            if setsockopt(fd, Int32(IPPROTO_IP), IP_ADD_MEMBERSHIP, &request, socklen_t(MemoryLayout<ip_mreq>.size)) == 0 { joined = true }
        }
        if !joined { close(fd); throw LeakListener.Unavailable(description: "cannot join the multicast DNS group") }
    }

    private func locked<T>(_ body: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return body() }

    /// Packets that name `label`, one DNS label (the random part of a name), whatever its case.
    public func count(label: String) -> Int {
        let wanted = [UInt8](label.lowercased().utf8)
        return locked {
            packets.filter { packet in
                let lower = packet.map { $0 >= 65 && $0 <= 90 ? $0 + 32 : $0 }
                guard !wanted.isEmpty, lower.count >= wanted.count else { return false }
                return (0...(lower.count - wanted.count)).contains { lower[$0..<($0 + wanted.count)].elementsEqual(wanted) }
            }.count
        }
    }

    /// Does not wait; the socket is closed within a tenth of a second.
    public func stop() { locked { stopping = true } }
}
#endif
