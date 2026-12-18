// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ModelReleaseGate",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "ModelReleaseGate", targets: ["ModelReleaseGate"]),
        .library(name: "ModelReleaseGateSamples", targets: ["ModelReleaseGateSamples"])
    ],
    targets: [
        .target(name: "ModelReleaseGate"),
        .target(name: "ModelReleaseGateSamples", dependencies: ["ModelReleaseGate"]),
        .testTarget(name: "ModelReleaseGateTests", dependencies: ["ModelReleaseGate", "ModelReleaseGateSamples"])
    ]
)
