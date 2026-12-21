// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "IPKillSwitch",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "IPKillSwitch", targets: ["IPKillSwitch"])
    ],
    targets: [
        // Pure, I/O-free logic: trigger rules, IP consensus, firewall plans,
        // parsers and persistence. Everything here is unit-tested.
        .target(
            name: "IPKillSwitchCore",
            path: "Sources/IPKillSwitchCore"
        ),
        // The macOS app: SwiftUI views, system inspection and the privileged helper client.
        .executableTarget(
            name: "IPKillSwitch",
            dependencies: ["IPKillSwitchCore"],
            path: "Sources/IPKillSwitch",
            linkerSettings: [
                .linkedFramework("CoreWLAN"),
                .linkedFramework("SystemConfiguration"),
                .linkedFramework("Network"),
                .linkedFramework("AppKit"),
                .linkedFramework("UserNotifications")
            ]
        ),
        .testTarget(
            name: "IPKillSwitchCoreTests",
            dependencies: ["IPKillSwitchCore"],
            path: "Tests/IPKillSwitchCoreTests"
        )
    ],
    swiftLanguageModes: [.v5]
)
