import CryptoKit
import Foundation

/// This profile carries only the public certificate. It must be installed and
/// trusted manually on the intended headset. No server identity is included.
public struct HeadsetProfile: Sendable {
    public let fingerprint: String
    public let data: Data

    public init(certificate: Data) throws {
        let fingerprint = SHA256.hash(data: certificate).map { String(format: "%02X", $0) }.joined(separator: ":")
        self.fingerprint = fingerprint
        let name = "StereoPort " + fingerprint.prefix(11)
        let id = UUID().uuidString
        let identifier = "com.stereoport.mac.https." + id
        let payload: [String: Any] = [
            "PayloadType": "com.apple.security.root",
            "PayloadVersion": 1,
            "PayloadIdentifier": identifier + ".root",
            "PayloadUUID": UUID().uuidString,
            "PayloadDisplayName": name,
            "PayloadCertificateFileName": "StereoPort.cer",
            "PayloadContent": certificate
        ]
        let profile: [String: Any] = [
            "PayloadType": "Configuration",
            "PayloadVersion": 1,
            "PayloadUUID": id,
            "PayloadIdentifier": identifier,
            "PayloadDisplayName": name,
            "PayloadDescription": "One local root certificate for StereoPort. Verify its SHA-256 fingerprint on the Mac before trust.",
            "PayloadContent": [payload]
        ]
        data = try PropertyListSerialization.data(fromPropertyList: profile, format: .xml, options: 0)
    }
}
