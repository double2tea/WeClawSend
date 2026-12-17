// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "WeClawSend",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "WeClawSend", targets: ["WeClawSend"]),
        .executable(name: "weclaw", targets: ["WeClawCLI"])
    ],
    targets: [
        .systemLibrary(name: "CCommonCrypto"),
        // main.swift plus @main fails on toolchains that compile main.swift as top-level code.
        .executableTarget(
            name: "WeClawCLI",
            swiftSettings: [.unsafeFlags(["-parse-as-library"])]
        ),
        .executableTarget(
            name: "WeClawSend",
            dependencies: ["CCommonCrypto"]
        )
    ]
)
