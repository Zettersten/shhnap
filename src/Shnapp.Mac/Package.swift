// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "ShnappMac",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "Shnapp", targets: ["ShnappMac"]),
    ],
    targets: [
        .target(
            name: "CShnappCore",
            path: "Sources/CShnappCore"
        ),
        .executableTarget(
            name: "ShnappMac",
            dependencies: ["CShnappCore"],
            path: "Sources/ShnappMac",
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .linkedLibrary("ShnappCoreBridge"),
                .linkedFramework("Carbon"),
            ]
        ),
    ]
)
