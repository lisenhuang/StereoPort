import Foundation
import Network

public enum LocalCertificate {
    /// Return a password-protected server identity and a separate public trust anchor.
    /// Neither is installed. The issuer's private key never leaves the temporary workspace.
    @concurrent public static func create(
        address: String, password: String
    ) async throws -> (identity: Data, certificate: Data) {
        guard Connection.isPrivateIPv4(address), let ip = IPv4Address(address),
              ip.rawValue.map(String.init).joined(separator: ".") == address else {
            throw GenerationError.address
        }
        guard (12...255).contains(password.utf8.count),
              password.utf8.allSatisfy({ (32...126).contains($0) }) else {
            throw GenerationError.password
        }

        let manager = FileManager.default
        let id = UUID().uuidString
        let directory = manager.temporaryDirectory.appending(path: "StereoPort-\(id)")
        try manager.createDirectory(at: directory, withIntermediateDirectories: false,
                                    attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: directory) }

        let config = """
        [req]
        distinguished_name = dn
        [dn]
        [issuer]
        basicConstraints = critical, CA:TRUE, pathlen:0
        keyUsage = critical, keyCertSign
        subjectKeyIdentifier = hash
        [server]
        basicConstraints = critical, CA:FALSE
        keyUsage = critical, digitalSignature, keyEncipherment
        extendedKeyUsage = serverAuth
        subjectAltName = IP:\(address)
        authorityKeyIdentifier = keyid:always
        subjectKeyIdentifier = hash
        """
        try Data(config.utf8).write(to: directory.appending(path: "config"))

        func run(_ arguments: [String], passwords: [String] = []) throws {
            try Task.checkCancellation()
            let process = Process()
            process.executableURL = URL(filePath: "/usr/bin/openssl")
            process.currentDirectoryURL = directory
            process.arguments = arguments
            process.environment = ["HOME": directory.path, "OPENSSL_CONF": directory.appending(path: "config").path]
            let input = Pipe()
            process.standardInput = input
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            // The input is bounded to a few hundred bytes. No secrets in argv or environment.
            try input.fileHandleForWriting.write(contentsOf: Data(passwords.map { $0 + "\n" }.joined().utf8))
            try input.fileHandleForWriting.close()
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { throw GenerationError.issue }
        }

        // Both temporary keys are encrypted even if the app exits before cleanup.
        let temporaryPassword = UUID().uuidString
        let request = ["req", "-new", "-batch", "-newkey", "rsa:2048",
                       "-sha256", "-passout", "stdin"]
        try run(request + ["-x509", "-days", "90", "-extensions", "issuer",
                           "-subj", "/CN=StereoPort \(id.prefix(8))", "-keyout", "issuer.key", "-out", "issuer.pem"],
                passwords: [temporaryPassword])
        try run(request + ["-subj", "/CN=\(address)", "-keyout", "server.key", "-out", "server.csr"],
                passwords: [temporaryPassword])
        try run(["x509", "-req", "-in", "server.csr", "-CA", "issuer.pem", "-CAkey", "issuer.key",
                 "-passin", "stdin", "-days", "90", "-sha256", "-set_serial", "1",
                 "-extfile", "config", "-extensions", "server", "-out", "server.pem"],
                passwords: [temporaryPassword])
        try manager.removeItem(at: directory.appending(path: "issuer.key"))
        try run(["pkcs12", "-export", "-inkey", "server.key", "-in", "server.pem", "-out", "server.p12",
                 "-name", "StereoPort", "-descert", "-macalg", "SHA256",
                 "-passin", "stdin", "-passout", "stdin"], passwords: [temporaryPassword, password])
        try run(["x509", "-in", "issuer.pem", "-outform", "DER", "-out", "issuer.cer"])
        try Task.checkCancellation()
        return (try Data(contentsOf: directory.appending(path: "server.p12")),
                try Data(contentsOf: directory.appending(path: "issuer.cer")))
    }

    private enum GenerationError: LocalizedError {
        case address, password, issue

        var errorDescription: String? {
            switch self {
            case .address: "Select a private IPv4 address on your local network."
            case .password: "Use 12 to 255 printable ASCII characters for the password."
            case .issue: "The Mac couldn’t create a local HTTPS certificate."
            }
        }
    }
}
