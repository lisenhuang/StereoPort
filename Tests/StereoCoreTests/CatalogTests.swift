import Foundation
import Testing
@testable import StereoCore

@Test func onlyLAN() {
    for valid in ["10.12.1.2", "172.16.3.7", "172.31.1.11", "192.168.44.15"] {
        #expect(Connection.isPrivateIPv4(valid))
    }
    for invalid in ["169.254.0.1", "172.15.3.2", "172.32.8.5", "100.64.0.1", "8.8.8.8", "192.168.1.999", "10.0.0"] {
        #expect(!Connection.isPrivateIPv4(invalid))
    }
}

@Test func publicCatalogIsRelativeAndUsesOverrides() throws {
    let folder = SharedFolder(url: URL(filePath: "/private/secret/Trips"))
    let item = MediaItem(id: "abc", url: folder.url.appending(path: "x.mp4"), folder: folder,
                         title: "Sunset", kind: .video, width: 100, height: 100, duration: .nan,
                         modified: Date(), format: .init(), mimeType: "video/mp4", preview: folder.url)
    let data = try Catalog.encode([item], overrides: ["abc": .init(projection: .vr180, layout: .sbs)])
    let string = String(decoding: data, as: UTF8.self)
    #expect(!string.contains("secret"))
    #expect(!string.contains("x.mp4"))
    #expect(string.contains("Trips"))
    #expect(string.contains("preview/abc"))
    #expect(string.contains("media/abc"))
    #expect(string.contains("vr180"))
    #expect(string.contains("sbs"))
}

@Test func rejectsMalformedIdentity() {
    #expect(throws: Connection.ImportError.self) {
        _ = try Connection.identity(from: Data([1, 2]), password: "")
    }
}

@Test func profileOnlyCarriesThePublicRoot() throws {
    let certificate = Data("fixture".utf8)
    let profile = try HeadsetProfile(certificate: certificate)
    let config = try #require(PropertyListSerialization.propertyList(from: profile.data, format: nil) as? [String: Any])
    let payloads = try #require(config["PayloadContent"] as? [[String: Any]])
    #expect(payloads.count == 1)
    #expect(payloads.first?["PayloadType"] as? String == "com.apple.security.root")
    #expect(payloads.first?["PayloadContent"] as? Data == certificate)
    #expect(profile.fingerprint.split(separator: ":").count == 32)
}
