// swift-tools-version: 5.9
// qvac_sdk's macOS side: the file picker a sandboxed app needs to open a
// model from anywhere the user chooses, and to open it again on a later
// launch (security-scoped bookmarks). The QVAC worker itself needs no native
// code on macOS: Dart starts it in a Bare process.

import PackageDescription

let package = Package(
    name: "qvac_sdk",
    platforms: [
        .macOS("12.0")
    ],
    products: [
        .library(name: "qvac-sdk", targets: ["qvac_sdk"])
    ],
    dependencies: [
        .package(name: "FlutterFramework", path: "../FlutterFramework")
    ],
    targets: [
        .target(
            name: "qvac_sdk",
            dependencies: [
                .product(name: "FlutterFramework", package: "FlutterFramework")
            ]
        )
    ]
)
