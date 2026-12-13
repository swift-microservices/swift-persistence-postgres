// Copyright (c) 2026 Zaid Rahhawi
// SPDX-License-Identifier: MIT
// See LICENSE for license information.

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
public protocol PostgresScope: Sendable {
    /// Builds the scope on the connection of the transaction that is about to run.
    ///
    /// - Parameter connection: The transaction's connection. Valid only for the length of the
    ///   transaction.
    init(connection: PostgresConnection)
}
