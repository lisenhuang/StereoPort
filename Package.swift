// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "StereoPort",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "CertificateImport"),
        .target(name: "StereoCore", dependencies: ["CertificateImport"]),
        .executableTarget(name: "StereoPort", dependencies: ["StereoCore"], resources: [.copy("Web")]),
        .testTarget(name: "StereoCoreTests", dependencies: ["StereoCore"])
    ],
    swiftLanguageModes: [.v6]
)
