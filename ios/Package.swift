// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "AgentTeams",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "ATCore", targets: ["ATCore"]),
        .library(name: "ATUI", targets: ["ATUI"]),
    ],
    dependencies: [
        .package(url: "https://github.com/weichsel/ZIPFoundation.git", exact: "0.9.21"),
    ],
    targets: [
        .target(name: "ATCore"),
        .target(name: "ATUI", dependencies: ["ATCore", "ZIPFoundation"], resources: [.process("Avatars"), .process("Brand")]),
        .testTarget(name: "ATCoreTests", dependencies: ["ATCore"]),
        .testTarget(name: "ATUITests", dependencies: ["ATUI", "ZIPFoundation"]),
    ]
)
