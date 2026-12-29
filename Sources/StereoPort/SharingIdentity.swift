import Foundation
import Security
import StereoCore

/// A generated identity lasts across restarts of sharing on this Wi-Fi address.
/// Only the optional, explicitly saved .p12 survives an app restart.
final class SharingIdentity {
    let tls: sec_identity_t
    let fingerprint: String
    let profile: (url: URL, fingerprint: String)?
    let automatic: Bool

    init(data: Data, password: String, certificate: Data? = nil, automatic: Bool = false) throws {
        tls = try Connection.identity(from: data, password: password)
        fingerprint = try Connection.serverFingerprint(tls)
        self.automatic = automatic
        if let certificate {
            let publicProfile = try HeadsetProfile(certificate: certificate)
            let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                   attributes: [.posixPermissions: 0o700])
            let url = directory.appending(path: "StereoPort.mobileconfig")
            try publicProfile.data.write(to: url, options: .atomic)
            profile = (url, publicProfile.fingerprint)
        } else {
            profile = nil
        }
    }

    deinit {
        if let url = profile?.url {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
        }
    }
}
