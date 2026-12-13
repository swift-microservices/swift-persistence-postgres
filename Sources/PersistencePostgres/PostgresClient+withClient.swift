// Copyright (c) 2026 Zaid Rahhawi
// SPDX-License-Identifier: MIT
// See LICENSE for license information.

import Logging
public import PostgresNIO

extension PostgresClient {
    /// Runs `operation` with a client that lives exactly that long: started in a task group and
    /// cancelled when the operation returns or throws.
    ///
    /// Queries lease connections from the pool and wait for one, so nothing warms up before the
    /// first query.
    /// The operation preserves its actor isolation, so a closure formed by the caller can use
    /// the caller's actor-local state.
    ///
    /// The client's background work logs to the task-local `Logger.current`, read as it starts.
    ///
    /// For a client that outlives one operation, such as the one a long-running service builds
    /// its ``PostgresDatabase`` on, run the client as a service instead.
    ///
    /// ```swift
    /// try await PostgresClient.withClient(configuration: configuration) { client in
    ///     try await migrations.apply(client: client)
    /// }
    /// ```
    public static func withClient<T: Sendable>(
        configuration: PostgresClient.Configuration,
        isolation: isolated (any Actor)? = #isolation,
        operation: (PostgresClient) async throws -> T
    ) async throws -> T {
        let client = PostgresClient(configuration: configuration, backgroundLogger: Logger.current)

        return try await withThrowingTaskGroup { group in
            group.addTask {
                await client.run()
            }
            defer { group.cancelAll() }

            return try await operation(client)
        }
    }
}
