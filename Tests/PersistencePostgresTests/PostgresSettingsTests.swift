// Copyright (c) 2026 Zaid Rahhawi
// SPDX-License-Identifier: MIT
// See LICENSE for license information.

import PersistencePostgres
import Testing

/// The settings bound for a task need no server: these read ``PostgresSettings/current``.
struct PostgresSettingsTests {
    @Test("Nested scopes accumulate, the inner one wins on the same name, and each ends with its scope")
    func nestedScopesAccumulate() async throws {
        let outer: PostgresSettings = ["app.caller_user_id": "user-1", "app.tenant": "first"]
        let inner: PostgresSettings = ["app.tenant": "second", "statement_timeout": "5s"]
        let both: PostgresSettings = ["app.caller_user_id": "user-1", "app.tenant": "second", "statement_timeout": "5s"]
        #expect(PostgresSettings.current == PostgresSettings())

        try await withPostgresSettings(merging: outer) {
            try await withPostgresSettings(merging: inner) {
                #expect(PostgresSettings.current == both)
            }
            #expect(PostgresSettings.current == outer)
        }

        #expect(PostgresSettings.current == PostgresSettings())
    }

    @Test("A scope bound without merging holds only its own settings, and the outer ones return when it ends")
    func scopeReplacesBoundSettings() async throws {
        let outer: PostgresSettings = ["app.caller_user_id": "user-1", "app.tenant": "first"]
        let inner: PostgresSettings = ["statement_timeout": "5s"]

        try await withPostgresSettings(merging: outer) {
            try await withPostgresSettings(inner) {
                #expect(PostgresSettings.current == inner)
            }
            #expect(PostgresSettings.current == outer)
        }
    }

    @Test("The operation preserves MainActor isolation across suspension")
    @MainActor
    func operationInheritsMainActorIsolation() async throws {
        let state = LocalState()

        try await withPostgresSettings(merging: ["app.caller_user_id": "user-1"]) {
            MainActor.preconditionIsolated()
            state.calls += 1
            await Task.yield()
            MainActor.preconditionIsolated()
            state.calls += 1
        }

        #expect(state.calls == 2)
    }
}
