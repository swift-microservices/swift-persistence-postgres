// Copyright (c) 2026 Zaid Rahhawi
// SPDX-License-Identifier: MIT
// See LICENSE for license information.

import Logging
import OperationContext
import Persistence
import PersistencePostgres
import PostgresNIO
import Testing

@Suite(
    .requiresDatabase,
    .serialized,
    .timeLimit(.minutes(1))
)
struct PostgresDatabaseTests {
    struct PostNotFound: Error, Equatable {}

    let logger = Logger(label: "test")

    @Test("A transaction preserves the caller's actor isolation across a database query")
    func transactionInheritsCallerIsolation() async throws {
        let caller = TransactionCaller()
        try await caller.run(logger: logger)
        #expect(await caller.calls == 2)
    }

    @Test("A transaction preserves MainActor isolation across suspension")
    @MainActor
    func transactionInheritsMainActorIsolation() async throws {
        let state = LocalState()
        try await PostgresClient.withClient(configuration: TestDatabase.configuration(), logger: logger) { client in
            let database: any Database<ConnectionScope> = PostgresDatabase(client: client)

            try await database.withTransaction { scope in
                MainActor.preconditionIsolated()
                state.calls += 1
                try await scope.connection.query("SELECT 1", logger: logger)
                await Task.yield()
                MainActor.preconditionIsolated()
                state.calls += 1
            }
        }
        #expect(state.calls == 2)
    }

    @Test("Returning commits the work")
    func returningCommits() async throws {
        try await PostgresClient.withClient(configuration: TestDatabase.configuration(), logger: logger) { client in
            let database = PostgresDatabase<ConnectionScope>(client: client)
            let table = "commits_\(UInt32.random(in: 0...UInt32.max))"

            try await database.withTransaction { scope in
                try await scope.connection.query("CREATE TABLE \(unescaped: table) (title TEXT)", logger: logger)
                try await scope.connection.query("INSERT INTO \(unescaped: table) VALUES ('Hello')", logger: logger)
            }

            let titles = try await database.withTransaction { scope in
                try await scope.connection.query("SELECT title FROM \(unescaped: table)", logger: logger)
                    .decode(String.self)
                    .reduce(into: [String]()) { $0.append($1) }
            }
            #expect(titles == ["Hello"])

            try await database.withTransaction { scope in
                _ = try await scope.connection.query("DROP TABLE \(unescaped: table)", logger: logger)
            }
        }
    }

    // A scope built on any connection but the transaction's would autocommit the table, and it
    // would survive the rollback, so this also proves the scope shares the transaction.
    @Test("Throwing rolls back the scope's work and rethrows the same error, unwrapped")
    func throwingRollsBack() async throws {
        try await PostgresClient.withClient(configuration: TestDatabase.configuration(), logger: logger) { client in
            let database: any Database<ConnectionScope> = PostgresDatabase(client: client)
            let table = "rollbacks_\(UInt32.random(in: 0...UInt32.max))"

            await #expect(throws: PostNotFound()) {
                try await database.withTransaction { scope in
                    try await scope.connection.query("CREATE TABLE \(unescaped: table) (title TEXT)", logger: logger)
                    throw PostNotFound()
                }
            }

            let exists = try await database.withTransaction { scope in
                try await scope.connection.query("SELECT to_regclass(\(table)) IS NOT NULL", logger: logger)
                    .decode(Bool.self)
                    .reduce(into: [Bool]()) { $0.append($1) }
            }
            #expect(exists == [false])
        }
    }

    @Test("Cancellation rolls back work and clears settings before the connection is reused")
    func cancellationRollsBack() async throws {
        try await PostgresClient.withClient(configuration: TestDatabase.configuration(maximumConnections: 1), logger: logger) { client in
            let database: any Database<ConnectionScope> = PostgresDatabase(client: client)
            let table = "cancelled_\(UInt32.random(in: 0...UInt32.max))"
            let (started, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))

            let transaction = Task {
                defer { continuation.finish() }
                var context = OperationContext()
                context.postgresSettings = ["app.caller_user_id": "cancelled-caller"]
                try await OperationContext.withContext(context) {
                    try await database.withTransaction { scope in
                        try #require(try await scope.setting("app.caller_user_id") == "cancelled-caller")
                        try await scope.connection.query("CREATE TABLE \(unescaped: table) (title TEXT)", logger: logger)
                        continuation.yield(())
                        try await Task.sleep(for: .seconds(60))
                    }
                }
            }
            defer { transaction.cancel() }

            // Cancel only after the transaction has performed a write. Finishing the stream
            // also releases this wait if setup fails before the signal.
            for await _ in started { break }
            transaction.cancel()
            await #expect(throws: CancellationError.self) { try await transaction.value }

            let (exists, setting) = try await database.withTransaction { scope in
                let exists = try await scope.connection.query("SELECT to_regclass(\(table)) IS NOT NULL", logger: logger)
                    .decode(Bool.self)
                    .reduce(into: [Bool]()) { $0.append($1) }
                return (exists, try await scope.setting("app.caller_user_id"))
            }
            #expect(exists == [false])
            #expect(setting == nil)
        }
    }

    @Test("Settings are gone once the transaction commits")
    func settingsAreTransactionLocal() async throws {
        // One connection in the pool, so the next transaction reuses the one that was configured.
        try await PostgresClient.withClient(configuration: TestDatabase.configuration(maximumConnections: 1), logger: logger) { client in
            let database = PostgresDatabase<ConnectionScope>(client: client)
            var context = OperationContext()
            context.postgresSettings = ["app.caller_user_id": "user-1"]

            try await OperationContext.withContext(context) {
                try await database.withTransaction { scope in
                    try #require(try await scope.setting("app.caller_user_id") == "user-1")
                }
            }
            let afterCommit = try await database.withTransaction { scope in
                try await scope.setting("app.caller_user_id")
            }
            #expect(afterCommit == nil)
        }
    }

    @Test("Constant and context settings both apply inside the transaction; context wins on the same name")
    func constantAndContextSettingsMerge() async throws {
        try await PostgresClient.withClient(configuration: TestDatabase.configuration(), logger: logger) { client in
            let database = PostgresDatabase<ConnectionScope>(
                client: client,
                settings: ["app.caller_role": "anonymous", "application_name": "tests"]
            )

            let unbound = try await database.withTransaction { scope in
                try await scope.setting("app.caller_role")
            }
            #expect(unbound == "anonymous")

            var context = OperationContext()
            context.postgresSettings = ["app.caller_role": "user", "app.caller_user_id": "user-1"]
            let bound = try await OperationContext.withContext(context) {
                try await database.withTransaction { scope in
                    (
                        role: try await scope.setting("app.caller_role"),
                        user: try await scope.setting("app.caller_user_id"),
                        application: try await scope.setting("application_name")
                    )
                }
            }
            #expect(bound.role == "user", "The context overrides the constant of the same name.")
            #expect(bound.user == "user-1", "A context-only setting applies.")
            #expect(bound.application == "tests", "A constant the context does not name still applies.")
        }
    }

    @Test("A transaction and its settings queries log to the caller's task-local logger")
    func transactionLogsToTaskLocalLogger() async throws {
        try await PostgresClient.withClient(configuration: TestDatabase.configuration(), logger: logger) { client in
            let database = PostgresDatabase<ConnectionScope>(client: client, settings: ["application_name": "tests"])
            let records = LogRecords()

            try await withLogger(logLevel: .trace, handler: RecordingLogHandler(records: records)) { _ in
                try await database.withTransaction { _ in }
            }
            #expect(records.messages.isEmpty == false)
        }
    }

    @Test("A database built with a logger binds it for each transaction and hands it to a scope that takes one")
    @available(*, deprecated, message: "Exercises the logger initializers kept for source compatibility.")
    func explicitLoggerIsBoundForTheTransaction() async throws {
        try await PostgresClient.withClient(configuration: TestDatabase.configuration(), logger: logger) { client in
            let records = LogRecords()
            let explicit = Logger(label: "explicit") { _ in RecordingLogHandler(records: records) }
            let database = PostgresDatabase<LoggerScope>(client: client, settings: ["application_name": "tests"], logger: explicit)

            let scopeLogger = try await database.withTransaction { scope in scope.logger.label }
            #expect(scopeLogger == "explicit")
            #expect(records.messages.isEmpty == false)
        }
    }
}

private actor TransactionCaller {
    private let state = LocalState()

    var calls: Int { state.calls }

    func run(logger: Logger) async throws {
        try await PostgresClient.withClient(configuration: TestDatabase.configuration(), logger: logger) { client in
            let database: any Database<ConnectionScope> = PostgresDatabase(client: client)

            try await database.withTransaction { scope in
                self.preconditionIsolated()
                state.calls += 1
                try await scope.connection.query("SELECT 1", logger: logger)
                await Task.yield()
                self.preconditionIsolated()
                state.calls += 1
            }
        }
    }
}

/// Intentionally non-Sendable to verify actor-local reference captures.
final class LocalState {
    var calls = 0
}
