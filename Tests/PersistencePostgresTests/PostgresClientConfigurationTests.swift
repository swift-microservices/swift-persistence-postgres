// Copyright (c) 2026 Zaid Rahhawi
// SPDX-License-Identifier: MIT
// See LICENSE for license information.

#if Configuration
import Configuration
import Foundation
import NIOSSL
import PersistencePostgres
import PostgresNIO
import Testing

/// Building a configuration reads keys and opens no connection, so these run without a Postgres.
@Suite
struct PostgresClientConfigurationTests {
    /// The required keys, unscoped.
    static let required: [AbsoluteConfigKey: ConfigValue] = [
        "host": "db.internal",
        "database": "posts",
        "user": "posts_service",
        "password": "secret",
    ]

    /// A self-signed certificate, for the client certificate keys.
    static let certificatePEM = """
        -----BEGIN CERTIFICATE-----
        MIIBazCCARKgAwIBAgIUBnKyrXBCfWOw7xsW80niGLxCmi4wCgYIKoZIzj0EAwIw
        GzEZMBcGA1UEAwwQVGVzdCBQb3N0Z3JlcyBDQTAgFw0yNjEyMDgxMzI4MzlaGA8y
        MTI2MTExNDEzMjgzOVowGzEZMBcGA1UEAwwQVGVzdCBQb3N0Z3JlcyBDQTBZMBMG
        ByqGSM49AgEGCCqGSM49AwEHA0IABMe0rsvp2K9FwAnY/hU9pSSTvRtiNRgr/y4w
        5pvI48FxFgyFh7oFTVJPkl9E3nZlmRV2tF/3ytQr/Ebv430cyr2jMjAwMB0GA1Ud
        DgQWBBSCfuFOcE4EEN0KEgmj1z0bGQYZljAPBgNVHRMBAf8EBTADAQH/MAoGCCqG
        SM49BAMCA0cAMEQCIA25YOx+rdOQD4Hcua0oumdX2i7ggwzrq93BOc23codsAiB6
        8DgIIUSGHz7L2rB9WbBxkOv67U2H8eyxdM/7M2KScw==
        -----END CERTIFICATE-----
        """

    /// The private key of `certificatePEM`, generated for these tests only.
    static let privateKeyPEM = """
        -----BEGIN PRIVATE KEY-----
        MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQQgOUrT92mj79M2HaTz
        mgP2CBRNStkX3XlAaTxS6sifWF+hRANCAATHtK7L6divRcAJ2P4VPaUkk70bYjUY
        K/8uMOabyOPBcRYMhYe6BU1ST5JfRN52ZZkVdrRf98rUK/xG7+N9HMq9
        -----END PRIVATE KEY-----
        """

    /// Writes `contents` to a new temporary file, runs `body` with its path, and removes it.
    static func withTemporaryFile<T>(_ contents: String, _ body: (String) throws -> T) throws -> T {
        let path = FileManager.default.temporaryDirectory
            .appendingPathComponent("persistence-postgres-\(UUID().uuidString).pem").path
        try contents.write(toFile: path, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(atPath: path) }
        return try body(path)
    }

    static func configuration(_ values: [AbsoluteConfigKey: ConfigValue]) throws -> PostgresClient.Configuration {
        let merged = required.merging(values) { _, override in override }
        return try PostgresClient.Configuration(config: ConfigReader(provider: InMemoryProvider(values: merged)))
    }

    @Test("Required keys and the default port and TLS mode build the configuration")
    func requiredKeysAndDefaults() throws {
        let configuration = try Self.configuration([:])

        #expect(configuration.host == "db.internal")
        #expect(configuration.port == 5432)
        #expect(configuration.database == "posts")
        #expect(configuration.username == "posts_service")
        #expect(configuration.password == "secret")

        let tls = try #require(TLSChoice(configuration.tls))
        #expect(tls.mode == "require")
        let tlsConfiguration = try #require(tls.configuration)
        #expect(tlsConfiguration.certificateVerification == .fullVerification)
        #expect(tlsConfiguration.trustRoots == .default)
        #expect(tlsConfiguration.certificateChain.isEmpty)
        #expect(tlsConfiguration.privateKey == nil)
    }

    @Test("Keys are read from the reader the caller scoped, one per role")
    func scopedReaderPerRole() throws {
        let provider = InMemoryProvider(values: [
            "postgres.app.host": "db.internal",
            "postgres.app.port": 6432,
            "postgres.app.database": "posts",
            "postgres.app.user": "posts_service",
            "postgres.app.password": "app-secret",
            "postgres.migrator.host": "db.internal",
            "postgres.migrator.database": "posts",
            "postgres.migrator.user": "posts_migrator",
            "postgres.migrator.password": "migrator-secret",
            "postgres.migrator.tls.mode": "disable",
        ])
        let config = ConfigReader(provider: provider)

        let app = try PostgresClient.Configuration(config: config.scoped(to: "postgres.app"))
        let migrator = try PostgresClient.Configuration(config: config.scoped(to: "postgres.migrator"))

        #expect(app.port == 6432)
        #expect(app.username == "posts_service")
        #expect(app.password == "app-secret")
        #expect(TLSChoice(app.tls)?.mode == "require")
        #expect(migrator.port == 5432)
        #expect(migrator.username == "posts_migrator")
        #expect(migrator.password == "migrator-secret")
        #expect(TLSChoice(migrator.tls)?.mode == "disable")
    }

    @Test("tls.mode disable connects without TLS")
    func tlsDisabled() throws {
        let configuration = try Self.configuration(["tls.mode": "disable"])

        let tls = try #require(TLSChoice(configuration.tls))
        #expect(tls.mode == "disable")
        #expect(tls.configuration == nil)
    }

    @Test("tls.trustRootsPath replaces the system's trust roots and keeps full verification")
    func trustRootsPath() throws {
        let configuration = try Self.configuration(["tls.trustRootsPath": "/etc/ssl/postgres-ca.pem"])

        let tls = try #require(TLSChoice(configuration.tls))
        #expect(tls.mode == "require")
        let tlsConfiguration = try #require(tls.configuration)
        #expect(tlsConfiguration.trustRoots == .file("/etc/ssl/postgres-ca.pem"))
        #expect(tlsConfiguration.certificateVerification == .fullVerification)
    }

    @Test("tls.certificatePath and tls.privateKeyPath set the client certificate")
    func clientCertificate() throws {
        try Self.withTemporaryFile(Self.certificatePEM) { certificatePath in
            try Self.withTemporaryFile(Self.privateKeyPEM) { privateKeyPath in
                let configuration = try Self.configuration([
                    "tls.certificatePath": .init(stringLiteral: certificatePath),
                    "tls.privateKeyPath": .init(stringLiteral: privateKeyPath),
                ])

                let tlsConfiguration = try #require(TLSChoice(configuration.tls)?.configuration)
                let certificates = try NIOSSLCertificate.fromPEMBytes(Array(Self.certificatePEM.utf8))
                let privateKey = try NIOSSLPrivateKey(bytes: Array(Self.privateKeyPEM.utf8), format: .pem)
                #expect(tlsConfiguration.certificateChain == certificates.map { .certificate($0) })
                #expect(tlsConfiguration.privateKey == .privateKey(privateKey))
                #expect(tlsConfiguration.certificateVerification == .fullVerification)
            }
        }
    }

    @Test("With tls.mode disable, the other tls keys are ignored")
    func tlsKeysIgnoredWhenDisabled() throws {
        let configuration = try Self.configuration([
            "tls.mode": "disable",
            "tls.trustRootsPath": "/nonexistent/ca.pem",
            "tls.certificatePath": "/nonexistent/client.pem",
        ])

        #expect(TLSChoice(configuration.tls)?.mode == "disable")
    }

    @Test("A missing required key fails, naming the key", arguments: ["host", "database", "user", "password"])
    func missingRequiredKey(key: String) throws {
        var values = Self.required
        values[AbsoluteConfigKey(stringLiteral: key)] = nil

        let error = #expect(throws: (any Error).self) {
            try PostgresClient.Configuration(config: ConfigReader(provider: InMemoryProvider(values: values)))
        }
        #expect(String(describing: try #require(error)).contains(key))
    }

    @Test("An unknown tls.mode fails, naming the key", arguments: ["prefer", "verify-full", "REQUIRE", ""])
    func invalidTLSMode(mode: String) throws {
        let error = #expect(throws: (any Error).self) {
            try Self.configuration(["tls.mode": .init(stringLiteral: mode)])
        }
        #expect(String(describing: try #require(error)).contains("tls.mode"))
    }

    @Test("A port outside 1–65535 fails, naming the key", arguments: [0, -1, 65536])
    func invalidPort(port: Int) throws {
        let error = #expect(throws: (any Error).self) {
            try Self.configuration(["port": .init(integerLiteral: port)])
        }
        #expect(String(describing: try #require(error)).contains("port"))
    }

    @Test(
        "Half a client certificate pair fails, naming the missing key",
        arguments: [
            ("tls.certificatePath", "tls.privateKeyPath"),
            ("tls.privateKeyPath", "tls.certificatePath"),
        ]
    )
    func halfClientCertificatePair(present: String, missing: String) throws {
        let error = #expect(throws: (any Error).self) {
            try Self.configuration([AbsoluteConfigKey(stringLiteral: present): "/etc/ssl/client.pem"])
        }
        #expect(String(describing: try #require(error)).contains(missing))
    }

    @Test("A client certificate path naming no readable PEM file fails when the configuration is built")
    func unreadableClientCertificate() throws {
        try Self.withTemporaryFile(Self.privateKeyPEM) { (privateKeyPath: String) throws in
            let error = #expect(throws: (any Error).self) {
                try Self.configuration([
                    "tls.certificatePath": "/nonexistent/client.pem",
                    "tls.privateKeyPath": .init(stringLiteral: privateKeyPath),
                ])
            }
            #expect(String(describing: try #require(error)).contains("tls.certificatePath"))
        }
    }
}

/// The TLS choice inside PostgresNIO's `TLS`, whose cases are not public.
struct TLSChoice {
    /// `disable`, `prefer`, or `require`.
    let mode: String

    /// The TLS configuration for `prefer` and `require`.
    let configuration: TLSConfiguration?

    init?(_ tls: PostgresClient.Configuration.TLS) {
        guard let base = Mirror(reflecting: tls).descendant("base") else { return nil }
        if let payload = Mirror(reflecting: base).children.first {
            guard let mode = payload.label, let configuration = payload.value as? TLSConfiguration else { return nil }
            self.mode = mode
            self.configuration = configuration
        } else {
            self.mode = String(describing: base)
            self.configuration = nil
        }
    }
}
#endif
