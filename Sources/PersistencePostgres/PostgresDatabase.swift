// Copyright (c) 2026 Zaid Rahhawi
// SPDX-License-Identifier: MIT
// See LICENSE for license information.

public import Logging
import OperationContext
public import Persistence
public import PostgresNIO

/// A `Database` over a `PostgresClient` connection pool.
///
/// Each unit of work borrows a connection, begins a transaction, applies the
/// ``PostgresSettings`` for the call, builds the `Scope` on that connection, and hands it to the
/// work. Returning commits; throwing rolls back and rethrows the same error.
///
/// The transaction and its `set_config` queries log to the task-local `Logger.current` of the
/// task that calls ``withTransaction(_:)``, so the caller's `withLogger` scope applies.
///
/// ```swift
/// let database = PostgresDatabase<PostgresPostsScope>(
///     client: client,
///     settings: ["application_name": "posts"]
/// )
/// ```
public struct PostgresDatabase<Scope: PostgresScope>: Database {
    private let client: PostgresClient
    private let settings: PostgresSettings
    private let logger: Logger?

    /// A database that runs each unit of work in a transaction on a connection from `client`.
    ///
    /// - Parameters:
    ///   - client: The connection pool to borrow from.
    ///   - settings: Parameters applied to every transaction. Settings bound in the task's
    ///     `OperationContext` are applied over these.
    public init(
        client: PostgresClient,
        settings: PostgresSettings = [:]
    ) {
        self.client = client
        self.settings = settings
        self.logger = nil
    }

    /// A database that runs each unit of work in a transaction on a connection from `client`,
    /// with `logger` bound as `Logger.current` for every transaction.
    ///
    /// - Parameters:
    ///   - client: The connection pool to borrow from.
    ///   - settings: Parameters applied to every transaction. Settings bound in the task's
    ///     `OperationContext` are applied over these.
    ///   - logger: Bound as `Logger.current` while each transaction runs, in place of the
    ///     caller's.
    @available(*, deprecated, message: "Use init(client:settings:) and bind the logger with withLogger where the task begins.")
    public init(
        client: PostgresClient,
        settings: PostgresSettings = [:],
        logger: Logger
    ) {
        self.client = client
        self.settings = settings
        self.logger = logger
    }

    /// Runs `operation` in a transaction configured for the current call.
    ///
    /// The operation preserves the caller's actor isolation, including across suspension.
    /// Other work on that actor may run while the operation is suspended. Database rollback
    /// does not undo mutations to captured Swift state.
    /// Finish all work using the scope before returning or throwing; its transaction-bound
    /// repositories must not be retained for later use.
    ///
    /// The logger is the task-local `Logger.current`, read as the transaction begins, or the
    /// logger this database was built with.
    ///
    /// The settings are read from the `OperationContext` as the transaction begins, because the
    /// caller differs from one call to the next while the database is built once at startup.
    ///
    /// `PostgresTransactionError` is unwrapped to the error that caused the rollback, so a use
    /// case catches the error its repository threw rather than a wrapper around it.
    public func withTransaction<T: Sendable>(
        _ operation: (Scope) async throws -> T
    ) async throws -> T {
        guard let logger else {
            return try await transaction(operation)
        }
        return try await withLogger(logger) { _ in
            try await transaction(operation)
        }
    }

    private func transaction<T: Sendable>(
        _ operation: (Scope) async throws -> T
    ) async throws -> T {
        let settings = settings.merging(OperationContext.current.postgresSettings ?? [:])
        let logger = Logger.current

        do {
            return try await client.withTransaction(logger: logger, isolation: #isolation) { connection in
                for (name, value) in settings.sorted {
                    try await connection.query(
                        "SELECT set_config(\(name), \(value), true)",
                        logger: logger
                    )
                }

                return try await operation(Scope(connection: connection))
            }
        } catch let error as PostgresTransactionError {
            throw error.closureError ?? error.beginError ?? error.commitError ?? error.rollbackError ?? error
        }
    }
}
