// Copyright (c) 2026 Zaid Rahhawi
// SPDX-License-Identifier: MIT
// See LICENSE for license information.

#if Configuration
public import Configuration
import NIOSSL
public import PostgresNIO

extension PostgresClient.Configuration {
    /// Creates a client configuration from the values in a configuration reader.
    ///
    /// The keys are read from `config` as given. To configure several pools from one source, such
    /// as one per database role, scope the reader for each before passing it in:
    ///
    /// ```swift
    /// let config = ConfigReader(provider: EnvironmentVariablesProvider())
    /// let app = try PostgresClient.Configuration(config: config.scoped(to: "postgres.app"))
    /// let migrator = try PostgresClient.Configuration(config: config.scoped(to: "postgres.migrator"))
    /// ```
    ///
    /// With `EnvironmentVariablesProvider`, the first reads `POSTGRES_APP_HOST`,
    /// `POSTGRES_APP_PASSWORD`, `POSTGRES_APP_TLS_MODE`, and so on.
    ///
    /// ## Configuration keys
    ///
    /// - `host` (string, required): The server's host name or IP address.
    /// - `port` (int, optional, default: `5432`, range: 1–65535): The server's port.
    /// - `database` (string, required): The database to connect to.
    /// - `user` (string, required): The role to connect as.
    /// - `password` (string, required, secret): The role's password.
    /// - `tls.mode` (string, optional, default: `require`): Whether to connect over TLS. One of:
    ///   - `require`: Connect only over TLS, verifying the server's certificate chain and that it
    ///     names `host`. A server that does not offer TLS fails the connection.
    ///   - `disable`: Connect without TLS. Use it only where the network between the service
    ///     and the server is private. The other `tls` keys are ignored.
    /// - `tls.trustRootsPath` (string, optional, default: the system's trust roots): The path to
    ///   a PEM file of the certificate authorities that sign the server's certificate, such as a
    ///   cloud provider's CA bundle. It replaces the system's trust roots; verification of the
    ///   chain and of `host` stays on either way.
    /// - `tls.certificatePath` (string, optional): The path to a PEM file holding a client
    ///   certificate chain, for a server that authenticates roles by certificate. Set together
    ///   with `tls.privateKeyPath`, or not at all.
    /// - `tls.privateKeyPath` (string, optional, secret): The path to the PEM private key of the
    ///   client certificate. Set together with `tls.certificatePath`, or not at all.
    ///
    /// The client certificate and key are read once, when the configuration is created, and the
    /// client keeps using them until it is recreated. A caller that rotates them without a restart
    /// builds its own `TLSConfiguration`, for example with NIOCertificateReloading, and passes it
    /// to PostgresNIO directly.
    ///
    /// Pool size, timeouts, and the rest of `options` keep PostgresNIO's defaults; set them on the
    /// returned value.
    ///
    /// - Parameter config: The reader to read the keys from, already scoped by the caller.
    /// - Throws: An error naming the key when a required key is missing, `port` is out of
    ///   range, `tls.mode` is not one of the values above, only one of `tls.certificatePath` and
    ///   `tls.privateKeyPath` is set, or either file cannot be read as PEM.
    public init(config: ConfigReader) throws {
        let host = try config.requiredString(forKey: "host")
        let port = config.int(forKey: "port", default: 5432)
        guard (1...65535).contains(port) else {
            throw PostgresConfigurationError(key: "port", reason: "must be between 1 and 65535, got \(port)")
        }
        let database = try config.requiredString(forKey: "database")
        let user = try config.requiredString(forKey: "user")
        let password = try config.requiredString(forKey: "password", isSecret: true)

        self.init(
            host: host,
            port: port,
            username: user,
            password: password,
            database: database,
            tls: try Self.tls(config: config)
        )
    }

    private static func tls(config: ConfigReader) throws -> TLS {
        let mode = config.string(forKey: "tls.mode", default: "require")
        switch mode {
        case "disable":
            return .disable

        case "require":
            var tlsConfiguration = TLSConfiguration.makeClientConfiguration()
            if let trustRootsPath = config.string(forKey: "tls.trustRootsPath") {
                tlsConfiguration.trustRoots = .file(trustRootsPath)
            }

            let certificatePath = config.string(forKey: "tls.certificatePath")
            let privateKeyPath = config.string(forKey: "tls.privateKeyPath", isSecret: true)
            switch (certificatePath, privateKeyPath) {
            case (nil, nil):
                break
            case (let certificatePath?, let privateKeyPath?):
                tlsConfiguration.certificateChain = try Self.certificateChain(atPath: certificatePath)
                tlsConfiguration.privateKey = .privateKey(try Self.privateKey(atPath: privateKeyPath))
            case (nil, _?):
                throw PostgresConfigurationError(key: "tls.certificatePath", reason: "is required when tls.privateKeyPath is set")
            case (_?, nil):
                throw PostgresConfigurationError(key: "tls.privateKeyPath", reason: "is required when tls.certificatePath is set")
            }
            return .require(tlsConfiguration)

        default:
            throw PostgresConfigurationError(key: "tls.mode", reason: "must be require or disable, got \"\(mode)\"")
        }
    }

    private static func certificateChain(atPath path: String) throws -> [NIOSSLCertificateSource] {
        let certificates: [NIOSSLCertificate]
        do {
            certificates = try NIOSSLCertificate.fromPEMFile(path)
        } catch {
            throw PostgresConfigurationError(key: "tls.certificatePath", reason: "could not be read as PEM from \(path): \(error)")
        }
        guard !certificates.isEmpty else {
            throw PostgresConfigurationError(key: "tls.certificatePath", reason: "names \(path), which holds no PEM certificate")
        }
        return certificates.map { .certificate($0) }
    }

    private static func privateKey(atPath path: String) throws -> NIOSSLPrivateKey {
        do {
            return try NIOSSLPrivateKey(file: path, format: .pem)
        } catch {
            throw PostgresConfigurationError(key: "tls.privateKeyPath", reason: "could not be read as a PEM private key from \(path): \(error)")
        }
    }
}

/// A configuration value that is present but cannot be used.
struct PostgresConfigurationError: Error, CustomStringConvertible {
    /// The key, relative to the reader the configuration was created from.
    let key: String

    /// Why the value cannot be used.
    let reason: String

    var description: String {
        "Invalid Postgres configuration: \(key) \(reason)"
    }
}
#endif
