// swift-tools-version: 5.9
// qvac_sdk_ios, the iOS side of qvac_sdk. It links QvacWorker: Bare Kit, QVAC's worker
// bundle and its native add-ons, which `dart run qvac:install_ios_runtime`
// (in package:qvac) builds once per Mac into ~/.qvac_sdk/ios/<version>.
// QVAC_IOS_WORKER points at another one. Without it the app still builds,
// and connectQvac says how to add it (RUNTIME_NOT_FOUND).

import Foundation
import PackageDescription

// Keep equal to supportedSdkVersion in packages/qvac/lib/src/io/runtime.dart
// (a test in packages/qvac_sdk_ios checks it).
let qvacSdkVersion = "0.26.0"

let home = Context.environment["HOME"] ?? NSHomeDirectory()
let worker = Context.environment["QVAC_IOS_WORKER"] ?? "\(home)/.qvac_sdk/ios/\(qvacSdkVersion)/QvacWorker"
let hasWorker = FileManager.default.fileExists(atPath: "\(worker)/Package.swift")

let package = Package(
    name: "qvac_sdk_ios",
    platforms: [
        .iOS("15.0")
    ],
    products: [
        .library(name: "qvac-sdk-ios", targets: ["qvac_sdk_ios"])
    ],
    dependencies: [
        .package(name: "FlutterFramework", path: "../FlutterFramework")
    ] + (hasWorker ? [.package(name: "QvacWorker", path: worker)] : []),
    targets: [
        .target(
            name: "qvac_sdk_ios",
            dependencies: [
                .product(name: "FlutterFramework", package: "FlutterFramework")
            ] + (hasWorker ? [.product(name: "QvacWorker", package: "QvacWorker")] : [])
        )
    ]
)
