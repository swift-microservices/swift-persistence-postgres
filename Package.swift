// swift-tools-version: 6.3
// Copyright (c) 2026 Zaid Rahhawi
// SPDX-License-Identifier: MIT
// See LICENSE for license information.

import PackageDescription

let swiftSettings: [SwiftSetting] = [
    // https://github.com/apple/swift-evolution/blob/main/proposals/0335-existential-any.md
    .enableUpcomingFeature("ExistentialAny"),

    // https://github.com/swiftlang/swift-evolution/blob/main/proposals/0444-member-import-visibility.md
    .enableUpcomingFeature("MemberImportVisibility"),

    // https://github.com/swiftlang/swift-evolution/blob/main/proposals/0409-access-level-on-imports.md
    .enableUpcomingFeature("InternalImportsByDefault"),

    // https://github.com/swiftlang/swift-evolution/blob/main/proposals/0461-async-function-isolation.md
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
]

let package = Package(
    name: "swift-persistence-postgres",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .library(
            name: "PersistencePostgres",
            targets: ["PersistencePostgres"]
        )
    ],
    traits: [
        .trait(
            name: "Configuration",
            description: "Builds a PostgresClient configuration from a swift-configuration ConfigReader."
        ),
        .default(enabledTraits: ["Configuration"]),
    ],
    dependencies: [
        .package(url: "https://github.com/swift-microservices/swift-persistence.git", from: "1.0.0"),
        .package(url: "https://github.com/apple/swift-log.git", from: "1.15.0"),
        .package(url: "https://github.com/swift-microservices/swift-operation-context.git", from: "1.0.0"),
        .package(url: "https://github.com/vapor/postgres-nio.git", from: "1.33.1"),
        .package(url: "https://github.com/apple/swift-nio-ssl.git", from: "2.25.0"),
        .package(url: "https://github.com/apple/swift-configuration.git", from: "1.6.0", traits: []),
    ],
    targets: [
        .target(
            name: "PersistencePostgres",
            dependencies: [
                .product(name: "Persistence", package: "swift-persistence"),
                .product(name: "Logging", package: "swift-log"),
                .product(name: "OperationContext", package: "swift-operation-context"),
                .product(name: "PostgresNIO", package: "postgres-nio"),
                .product(name: "NIOSSL", package: "swift-nio-ssl", condition: .when(traits: ["Configuration"])),
                .product(name: "Configuration", package: "swift-configuration", condition: .when(traits: ["Configuration"])),
            ],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "PersistencePostgresTests",
            dependencies: [
                .target(name: "PersistencePostgres"),
                .product(name: "Persistence", package: "swift-persistence"),
                .product(name: "Logging", package: "swift-log"),
                .product(name: "OperationContext", package: "swift-operation-context"),
                .product(name: "PostgresNIO", package: "postgres-nio"),
                .product(name: "NIOSSL", package: "swift-nio-ssl", condition: .when(traits: ["Configuration"])),
                .product(name: "Configuration", package: "swift-configuration", condition: .when(traits: ["Configuration"])),
            ],
            swiftSettings: swiftSettings
        ),
    ],
    swiftLanguageModes: [.v6]
)
