import CertificateImport
import CryptoKit
import Foundation
import Security
import Darwin
import SystemConfiguration

public enum Connection {
    /// An en* name alone can also be Ethernet or a virtual adapter.
    public static func addresses() -> [String] {
        let interfaces = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] ?? []
        let wifi = Set(interfaces.compactMap { device -> String? in
            guard let type = SCNetworkInterfaceGetInterfaceType(device),
                  type as String == kSCNetworkInterfaceTypeIEEE80211 as String else { return nil }
            return SCNetworkInterfaceGetBSDName(device) as String?
        })
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return [] }
        defer { freeifaddrs(list) }
        var result: Set<String> = []
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let entry = pointer.pointee
            guard let addr = entry.ifa_addr, addr.pointee.sa_family == AF_INET,
                  entry.ifa_flags & UInt32(IFF_UP | IFF_RUNNING) == UInt32(IFF_UP | IFF_RUNNING),
                  wifi.contains(String(cString: entry.ifa_name)) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count),
                              nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let address = String(decoding: host.prefix(while: { $0 != 0 }).map(UInt8.init(bitPattern:)), as: UTF8.self)
            if isPrivateIPv4(address) { result.insert(address) }
        }
        return result.sorted()
    }

    /// Browsers display the site (leaf) certificate, not the profile's root.
    public static func serverFingerprint(_ local: sec_identity_t) throws -> String {
        guard let identity = sec_identity_copy_ref(local)?.takeRetainedValue() else { throw ImportError() }
        var leaf: SecCertificate?
        guard SecIdentityCopyCertificate(identity, &leaf) == errSecSuccess, let leaf else { throw ImportError() }
        return SHA256.hash(data: SecCertificateCopyData(leaf) as Data)
            .map { String(format: "%02X", $0) }.joined(separator: ":")
    }

    static func isPrivateIPv4(_ address: String) -> Bool {
        let parts = address.split(separator: ".", omittingEmptySubsequences: false)
        let octets = parts.compactMap { UInt8($0) }
        guard parts.count == 4, octets.count == 4 else { return false }
        return octets[0] == 10 || (octets[0] == 172 && (16...31).contains(octets[1]))
            || (octets[0] == 192 && octets[1] == 168)
    }

    public static func identity(from data: Data, password: String) throws -> sec_identity_t {
        let options: [String: Any] = [
            kSecImportExportPassphrase as String: password,
            kSecImportToMemoryOnly as String: true
        ]
        var result: CFArray?
        let status = SPImportPKCS12(data as CFData, options as CFDictionary, &result)
        guard status == errSecSuccess, let entries = result as? [[String: Any]], let entry = entries.first,
              let raw = entry[kSecImportItemIdentity as String],
              CFGetTypeID(raw as CFTypeRef) == SecIdentityGetTypeID() else {
            throw ImportError()
        }
        // The import includes the leaf, which Network.framework already sends
        // with the identity. Supply the remaining chain without Keychain writes.
        let identity = raw as! SecIdentity
        var leaf: SecCertificate?
        guard SecIdentityCopyCertificate(identity, &leaf) == errSecSuccess, let leaf else { throw ImportError() }
        let chain = entry[kSecImportItemCertChain as String] as? [SecCertificate] ?? []
        let issuers = chain.filter { !CFEqual($0, leaf) }
        let local = issuers.isEmpty ? sec_identity_create(identity)
            : sec_identity_create_with_certificates(identity, issuers as CFArray)
        guard let local else { throw ImportError() }
        return local
    }

    struct ImportError: LocalizedError {
        var errorDescription: String? { "Couldn’t load the identity. Check the PKCS#12 file and password." }
    }
}
