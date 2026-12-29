// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "token-tariff-swift",
    platforms: [.macOS(.v13), .iOS(.v16), .tvOS(.v16), .watchOS(.v9), .visionOS(.v1)],
    products: [
        .library(name: "TokenTariff", targets: ["TokenTariff"]),
    ],
    targets: [
        .target(name: "TokenTariff"),
        .testTarget(name: "TokenTariffTests", dependencies: ["TokenTariff"]),
    ],
    swiftLanguageModes: [.v6]
)
