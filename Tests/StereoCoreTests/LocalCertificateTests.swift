import CryptoKit
import Foundation
import Security
import Testing
@testable import StereoCore

@Test func localCertificateInputValidation() async {
    for invalid in ["127.0.0.1", "0.0.0.0", "203.0.113.2", "10.0.0.1\n", "10.0.0.01", "192.168.1.1,DNS:example.org"] {
        await #expect(throws: (any Error).self) {
            try await LocalCertificate.create(address: invalid, password: UUID().uuidString)
        }
    }
    for invalid in ["", "too short", "newline\npassword", "null\0password", "non-ascii-äü", String(repeating: "x", count: 256)] {
        await #expect(throws: (any Error).self) {
            try await LocalCertificate.create(address: "192.168.1.2", password: invalid)
        }
    }
}

@Test func localCertificateTrust() async throws {
    let address = "192.168.41.17"
    let password = "Test $ " + UUID().uuidString
    let pair = try await LocalCertificate.create(address: address, password: password)
    let root = try #require(SecCertificateCreateWithData(nil, pair.certificate as CFData))
    #expect(throws: Connection.ImportError.self) {
        try Connection.identity(from: pair.identity, password: "wrong password")
    }
    let imported = try Connection.identity(from: pair.identity, password: password)
    let identity = try #require(sec_identity_copy_ref(imported)?.takeRetainedValue())
    var certificate: SecCertificate?
    try #require(SecIdentityCopyCertificate(identity, &certificate) == errSecSuccess)
    let leaf = try #require(certificate)
    let fingerprint = try Connection.serverFingerprint(imported)
    let expected = SHA256.hash(data: SecCertificateCopyData(leaf) as Data)
        .map { String(format: "%02X", $0) }.joined(separator: ":")
    #expect(fingerprint == expected)
    let profile = try HeadsetProfile(certificate: pair.certificate)
    #expect(fingerprint != profile.fingerprint)

    // These anchors are local to this SecTrust object. Never update system trust.
    func trusted(_ host: String, days: Int, anchor: SecCertificate) throws -> Bool {
        let policy = SecPolicyCreateSSL(true, host as CFString)
        var evaluation: SecTrust?
        try #require(SecTrustCreateWithCertificates(leaf, policy, &evaluation) == errSecSuccess)
        let trust = try #require(evaluation)
        try #require(SecTrustSetNetworkFetchAllowed(trust, false) == errSecSuccess)
        try #require(SecTrustSetAnchorCertificates(trust, [anchor] as CFArray) == errSecSuccess)
        try #require(SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess)
        let date = Date().addingTimeInterval(Double(days) * 86_400)
        try #require(SecTrustSetVerifyDate(trust, date as CFDate) == errSecSuccess)
        return SecTrustEvaluateWithError(trust, nil)
    }

    #expect(try trusted(address, days: 0, anchor: root))
    #expect(try trusted(address, days: 89, anchor: root))
    #expect(try !trusted(address, days: 91, anchor: root))
    #expect(try !trusted("192.168.41.18", days: 0, anchor: root))
    let another = try await LocalCertificate.create(address: address, password: password)
    let unrelated = try #require(SecCertificateCreateWithData(nil, another.certificate as CFData))
    #expect(try !trusted(address, days: 0, anchor: unrelated))
}

// Some Security.framework versions raise NSInvalidArgumentException on this
// export. Accept either a normal Swift error or a successful import.
@Test func systemECExportReturnsToSwift() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                            attributes: [.posixPermissions: 0o700])
    defer { try? FileManager.default.removeItem(at: directory) }
    func run(_ args: [String]) throws {
        let tool = Process()
        tool.executableURL = URL(filePath: "/usr/bin/openssl")
        tool.arguments = args
        tool.currentDirectoryURL = directory
        tool.standardError = FileHandle.nullDevice
        try tool.run()
        tool.waitUntilExit()
        try #require(tool.terminationStatus == 0)
    }
    try run(["req", "-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:prime256v1",
             "-nodes", "-x509", "-days", "1", "-subj", "/CN=fixture",
             "-keyout", "test.key", "-out", "test.crt"])
    try run(["pkcs12", "-export", "-inkey", "test.key", "-in", "test.crt",
             "-passout", "pass:fixture", "-out", "test.p12"])
    let data = try Data(contentsOf: directory.appending(path: "test.p12"))
    do {
        _ = try Connection.identity(from: data, password: "fixture")
    } catch is Connection.ImportError {
        return
    }
}
