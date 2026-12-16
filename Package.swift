// swift-tools-version: 5.9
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
        .executableTarget(
            name: "IPKillSwitch",
            path: "Sources/IPKillSwitch",
            linkerSettings: [
                .linkedFramework("CoreWLAN"),
                .linkedFramework("SystemConfiguration"),
                .linkedFramework("Network"),
                .linkedFramework("AppKit"),
                .linkedFramework("UserNotifications"),
                .linkedFramework("LocalAuthentication")
            ]
        ),
        .testTarget(
            name: "IPKillSwitchTests",
            dependencies: ["IPKillSwitch"],
            path: "Tests/IPKillSwitchTests"
        )
    ]
)
