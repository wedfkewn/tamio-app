// swift-tools-version: 6.0
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "TamioNative",
    platforms: [
        .macOS(.v14),
        .iOS(.v17),
    ],
    products: [
        .library(
            name: "TamioNative",
            type: .static,
            targets: ["TamioNative"]
        ),
    ],
    targets: [
        .target(name: "TamioNative"),
        .testTarget(
            name: "TamioNativeTests",
            dependencies: ["TamioNative"]
        ),
    ]
)
