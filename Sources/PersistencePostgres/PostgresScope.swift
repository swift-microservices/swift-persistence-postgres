// Copyright (c) 2026 Zaid Rahhawi
// SPDX-License-Identifier: MIT
// See LICENSE for license information.

public import Logging
public import PostgresNIO

/// A scope a ``PostgresDatabase`` can build on a transaction's connection.
///
/// The application declares its scope as a struct holding its repositories, each constructed on
/// the connection it is given, so every operation inside the transaction shares that connection:
///
/// ```swift
/// struct PostgresPostsScope: PostgresScope, CreatePostUseCaseScope {
///     let postRepository: any PostRepository
///
///     init(connection: PostgresConnection) {
///         self.postRepository = PostgresPostRepository(connection: connection)
///     }
/// }
/// ```
///
/// Repositories pass the task-local `Logger.current` to PostgresNIO's `query` and `execute`.
///
/// Implement exactly one of the two initializers. Each has a default that calls the other, so a
/// scope that implements neither recurses until the stack overflows.
public protocol PostgresScope: Sendable {
    /// Builds the scope on the connection of the transaction that is about to run.
    ///
    /// The default calls ``init(connection:logger:)`` with `Logger.current`.
    ///
    /// - Parameter connection: The transaction's connection. Valid only for the length of the
    ///   transaction.
    init(connection: PostgresConnection)

    /// Builds the scope on the connection of the transaction that is about to run, with a logger
    /// for its queries.
    ///
    /// The default calls ``init(connection:)`` and ignores `logger`.
    ///
    /// - Parameters:
    ///   - connection: The transaction's connection. Valid only for the length of the
    ///     transaction.
    ///   - logger: `Logger.current` as the scope is built.
    @available(*, deprecated, message: "Implement init(connection:) and pass Logger.current to each query.")
    init(connection: PostgresConnection, logger: Logger)
}

extension PostgresScope {
    /// Calls ``init(connection:logger:)`` with `Logger.current`.
    ///
    /// - Parameter connection: The transaction's connection.
    @available(*, deprecated, message: "Implement init(connection:) and pass Logger.current to each query.")
    public init(connection: PostgresConnection) {
        self.init(connection: connection, logger: Logger.current)
    }

    /// Calls ``init(connection:)`` and ignores `logger`.
    ///
    /// - Parameters:
    ///   - connection: The transaction's connection.
    ///   - logger: Ignored.
    @available(*, deprecated, message: "Implement init(connection:) and pass Logger.current to each query.")
    public init(connection: PostgresConnection, logger: Logger) {
        self.init(connection: connection)
    }
}
