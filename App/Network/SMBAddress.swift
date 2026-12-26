import Foundation
import dnssd

/// A temporary endpoint for one connection. Leave address caching and network
/// changes to Bonjour, and keep the host name in the saved server.
enum SMBAddress {
    static func endpoint(for host: String, lookup: (String) -> String? = firstAddress) -> String? {
        let parts = host.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        let name = String(parts[0])
        let suffix = name.lowercased()
        guard suffix.hasSuffix(".local") || suffix.hasSuffix(".local."),
              parts.count == 1 || UInt16(parts[1]) != nil,
              let address = lookup(name) else { return nil }
        let literal = address.contains(":") ? "[\(address)]" : address
        return parts.count == 1 ? literal : "\(literal):\(parts[1])"
    }

    /// Darwin's getaddrinfo can wait five seconds for a missing AAAA record
    /// even when A is cached. Ask for both but use the first positive reply.
    private static func firstAddress(_ name: String) -> String? {
        var result: String?
        return withUnsafeMutablePointer(to: &result) { output in
            var reference: DNSServiceRef?
            let families = DNSServiceProtocol(kDNSServiceProtocol_IPv4 | kDNSServiceProtocol_IPv6)
            let status = DNSServiceGetAddrInfo(
                &reference, 0, 0, families, name,
                { _, flags, _, error, _, address, _, context in
                    guard error == kDNSServiceErr_NoError, flags & DNSServiceFlags(kDNSServiceFlagsAdd) != 0,
                          let address, let context else { return }
                    let output = context.assumingMemoryBound(to: String?.self)
                    guard output.pointee == nil else { return }
                    var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    guard getnameinfo(address, socklen_t(address.pointee.sa_len), &buffer, socklen_t(buffer.count),
                                      nil, 0, NI_NUMERICHOST) == 0 else { return }
                    output.pointee = buffer.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
                },
                output
            )
            guard status == kDNSServiceErr_NoError, let reference else { return nil }
            defer { DNSServiceRefDeallocate(reference) }

            // Process callbacks only on this connection's worker, while output is valid.
            let fd = DNSServiceRefSockFD(reference)
            guard fd >= 0 else { return nil }
            var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let deadline = DispatchTime.now() + .milliseconds(500)
            while output.pointee == nil {
                let now = DispatchTime.now()
                guard now < deadline else { break }
                let remaining = Int32((deadline.uptimeNanoseconds - now.uptimeNanoseconds) / 1_000_000)
                guard poll(&descriptor, 1, remaining) > 0, descriptor.revents & Int16(POLLIN) != 0,
                      DNSServiceProcessResult(reference) == kDNSServiceErr_NoError else { break }
            }
            return output.pointee
        }
    }
}
