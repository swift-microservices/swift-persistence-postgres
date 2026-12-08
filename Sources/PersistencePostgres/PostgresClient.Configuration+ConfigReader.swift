// Copyright (c) 2026 Zaid Rahhawi
// SPDX-License-Identifier: MIT
// See LICENSE for license information.

#if Configuration
public import Configuration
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
    ///     names `host`, with TLS 1.2 or later. A server that does not offer TLS fails the
    ///     connection.
    ///   - `disable`: Connect without TLS. Use it only where the network between the service
    ///     and the server is private.
    /// - `tls.trustRootsPath` (string, optional, default: the system's trust roots): The path to
    ///   a PEM file of the certificate authorities that sign the server's certificate, such as a
    ///   cloud provider's CA bundle. It replaces the system's trust roots, and is read when the
    ///   configuration is created. Only valid when `tls.mode` is `require`.
    ///
    /// Pool size, timeouts, and the rest of `options` keep PostgresNIO's defaults; set them on the
    /// returned value.
    ///
    /// - Parameter config: The reader to read the keys from, already scoped by the caller.
    /// - Throws: An error naming the key when a required key is missing, `port` is out of
    ///   range, `tls.mode` is not one of the values above, `tls.trustRootsPath` is set with TLS
    ///   disabled, or the file it names holds no readable certificate.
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
        let trustRootsPath = config.string(forKey: "tls.trustRootsPath")

        switch mode {
        case "disable":
            guard trustRootsPath == nil else {
                throw PostgresConfigurationError(
                    key: "tls.trustRootsPath",
                    reason: "is set, but tls.mode is disable; remove it or set tls.mode to require"
                )
            }
            return .disable

        case "require":
            var tlsConfiguration = TLSConfiguration.makeClientConfiguration()
            tlsConfiguration.minimumTLSVersion = .tlsv12
            if let trustRootsPath {
                tlsConfiguration.trustRoots = .certificates(try Self.certificates(atPath: trustRootsPath))
            }
            return .require(tlsConfiguration)

        default:
            throw PostgresConfigurationError(key: "tls.mode", reason: "must be require or disable, got \"\(mode)\"")
        }
    }

    private static func certificates(atPath path: String) throws -> [NIOSSLCertificate] {
        let certificates: [NIOSSLCertificate]
        do {
            certificates = try NIOSSLCertificate.fromPEMFile(path)
        } catch {
            throw PostgresConfigurationError(key: "tls.trustRootsPath", reason: "could not be read as PEM from \(path): \(error)")
        }
        guard !certificates.isEmpty else {
            throw PostgresConfigurationError(key: "tls.trustRootsPath", reason: "names \(path), which holds no PEM certificate")
        }
        return certificates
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
