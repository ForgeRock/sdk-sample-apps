// swift-tools-version: 5.9
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "ping_external_idp",
    platforms: [
        .iOS(.v16)
    ],
    products: [
        .library(name: "ping-external-idp", targets: ["ping_external_idp"])
    ],
    dependencies: [
        .package(name: "FlutterFramework", path: "../FlutterFramework"),
        .package(name: "ping_core", path: "../ping_core"),
        .package(url: "https://github.com/ForgeRock/ping-ios-sdk", exact: "2.2.0")
    ],
    targets: [
        .target(
            name: "ping_external_idp",
            dependencies: [
                .product(name: "FlutterFramework", package: "FlutterFramework"),
                .product(name: "ping-core", package: "ping_core"),
                .product(name: "PingExternalIdP", package: "ping-ios-sdk"),
                // The native Journey `IdpCallback` finds a provider's handler by class name at
                // runtime (`NSClassFromString("PingExternalIdPGoogle.GoogleHandler")`, ...), so a
                // provider only works when its product is linked. Linking all three here is what
                // makes Google, Facebook and Apple available to every app that uses this package.
                .product(name: "PingExternalIdPGoogle", package: "ping-ios-sdk"),
                .product(name: "PingExternalIdPFacebook", package: "ping-ios-sdk"),
                .product(name: "PingExternalIdPApple", package: "ping-ios-sdk"),
                .product(name: "PingJourneyPlugin", package: "ping-ios-sdk")
            ],
            resources: [
                .process("PrivacyInfo.xcprivacy")
            ]
        )
        // No .testTarget: a package test target can't link Flutter.framework, so the native tests
        // live in example/ios/RunnerTests, hosted by the example app.
    ]
)
