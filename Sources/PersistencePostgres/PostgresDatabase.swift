// Copyright (c) 2026 Zaid Rahhawi
// SPDX-License-Identifier: MIT
// See LICENSE for license information.

import Logging
public import Persistence
public import PostgresNIO

/// A `Database` over a `PostgresClient` connection pool.
///
/// Each unit of work borrows a connection, begins a transaction, applies the transaction's
/// ``PostgresSettings``, builds the `Scope` on that connection, and hands it to the work.
/// Returning commits; throwing rolls back and rethrows the same error.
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
///
/// A transaction's settings are the ones bound for the task, which ``PostgresSettings/current``
/// reads, and the ones the database was built with. Where both name a parameter, the database's
/// own value wins.
public struct PostgresDatabase<Scope: PostgresScope>: Database {
    private let client: PostgresClient
    private let settings: PostgresSettings

    /// A database that runs each unit of work in a transaction on a connection from `client`.
    ///
    /// - Parameters:
    ///   - client: The connection pool to borrow from.
    ///   - settings: Parameters applied to every transaction this database begins. They win
    ///     over a parameter of the same name in ``PostgresSettings/current``.
    public init(
        client: PostgresClient,
        settings: PostgresSettings = [:]
    ) {
        self.client = client
        self.settings = settings
    }

    /// Runs `operation` in a transaction configured with the task's settings and the database's
    /// own.
    ///
    /// The operation preserves the caller's actor isolation, including across suspension.
    /// Other work on that actor may run while the operation is suspended. Database rollback
    /// does not undo mutations to captured Swift state.
    /// Finish all work using the scope before returning or throwing; its transaction-bound
    /// repositories must not be retained for later use.
    ///
    /// The logger is the task-local `Logger.current`, and the task's settings are
    /// ``PostgresSettings/current``, both read as the transaction begins.
    ///
    /// - Parameter operation: The unit of work. Receives the scope built on the transaction's
    ///   connection.
    /// - Returns: The value `operation` returned, once the transaction has committed.
    /// - Throws: The error `operation` threw, once the transaction has rolled back. Otherwise the
    ///   server's error when the transaction cannot begin, a setting is refused, or the commit
    ///   fails.
    public func withTransaction<T: Sendable>(
        _ operation: (Scope) async throws -> T
    ) async throws -> T {
        let logger = Logger.current
        let settings = PostgresSettings.current.values.merging(settings.values) { _, own in own }

        do {
            return try await client.withTransaction(logger: logger, isolation: #isolation) { connection in
                // Name order, so the settings are applied in the same order on every run.
                for (name, value) in settings.sorted(by: { $0.key < $1.key }) {
                    // Reading the rows to the end surfaces the server's refusal of a setting, which
                    // arrives after `query` has returned.
                    let rows = try await connection.query(
                        "SELECT set_config(\(name), \(value), true)",
                        logger: logger
                    )
                    for try await _ in rows {}
                }

                return try await operation(Scope(connection: connection))
            }
        } catch let error as PostgresTransactionError {
            throw error.closureError ?? error.beginError ?? error.commitError ?? error.rollbackError ?? error
        }
    }
}
