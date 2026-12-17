// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "StayaKit",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "StayaCore", targets: ["StayaCore"]),
        .executable(name: "Staya", targets: ["StayaApp"])
    ],
    targets: [
        .target(name: "CLabCrypto", cSettings: [
            .headerSearchPath("../../.vendor/mldsa-native-2.1.0/mldsa")
        ]),
        .target(name: "StayaCore", dependencies: ["CLabCrypto"]),
        .executableTarget(name: "StayaApp", dependencies: ["StayaCore"]),
        .testTarget(name: "StayaCoreTests", dependencies: ["StayaCore"])
    ]
)
