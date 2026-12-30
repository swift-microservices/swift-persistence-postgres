// Copyright (c) 2026 Zaid Rahhawi
// SPDX-License-Identifier: MIT
// See LICENSE for license information.

/// Configuration parameters a ``PostgresDatabase`` applies to each transaction it begins.
///
/// Every entry becomes `set_config(name, value, true)` at the start of the transaction, so it is
/// visible to every statement inside and discarded when the transaction ends, whether by commit
/// or by rollback. Entries are applied in name order. A parameter can be any Postgres setting,
/// such as `statement_timeout`, or a custom one the application's policies read back with
/// `current_setting`:
///
/// ```swift
/// let settings: PostgresSettings = ["app.caller_user_id": userId.uuidString.lowercased()]
/// ```
///
/// A database applies the settings it was built with and the settings bound for the task, which
/// ``withPostgresSettings(_:_:)`` and ``withPostgresSettings(merging:_:)`` bind and ``current``
/// reads. Where both name a parameter, the database's own value wins.
public struct PostgresSettings: Sendable, Hashable, ExpressibleByDictionaryLiteral {
    /// The settings bound for the current task, which a ``PostgresDatabase`` applies to every
    /// transaction it begins under that task.
    ///
    /// Empty until ``withPostgresSettings(_:_:)`` or ``withPostgresSettings(merging:_:)`` binds
    /// some.
    public static var current: PostgresSettings {
        bound
    }

    @TaskLocal static var bound: PostgresSettings = [:]

    var values: [String: String]

    /// An empty set of settings.
    public init() {
        self.values = [:]
    }

    /// Settings from a dictionary of parameter names to values.
    public init(_ values: [String: String]) {
        self.values = values
    }

    /// Settings from a dictionary literal of parameter names to values; a repeated name keeps the
    /// last value.
    public init(dictionaryLiteral elements: (String, String)...) {
        self.values = Dictionary(elements, uniquingKeysWith: { $1 })
    }

    /// The value of a parameter, or `nil` if it is not set.
    public subscript(name: String) -> String? {
        get { values[name] }
        set { values[name] = newValue }
    }
}

/// Runs `operation` with `settings` bound for the task, in place of the settings already bound.
///
/// Inside the operation ``PostgresSettings/current`` is `settings`, whatever was bound around it;
/// the settings bound around it return when the operation ends. To add to them instead, use
/// ``withPostgresSettings(merging:_:)``.
///
/// ```swift
/// try await withPostgresSettings(["app.caller_user_id": callerId]) {
///     try await database.withTransaction(operation)
/// }
/// ```
///
/// The operation preserves the caller's actor isolation, including across suspension.
///
/// - Parameters:
///   - settings: The settings to bind.
///   - operation: The work to run with them bound.
/// - Returns: The value `operation` returned.
/// - Throws: The error `operation` threw.
public func withPostgresSettings<Result>(
    _ settings: PostgresSettings,
    _ operation: () async throws -> Result
) async throws -> Result {
    try await PostgresSettings.$bound.withValue(settings) {
        try await operation()
    }
}

/// Runs `operation` with `settings` laid over the settings already bound for the task.
///
/// A parameter that `settings` names takes its value; every other bound setting is kept. Nested
/// calls accumulate, so each `Database` layer adds what it knows and runs the database beneath
/// it:
///
/// ```swift
/// return try await withPostgresSettings(merging: ["app.caller_user_id": callerId]) {
///     try await database.withTransaction(operation)
/// }
/// ```
///
/// Bind what describes the call, such as who is calling. A setting that belongs to one database,
/// such as its `role`, is passed to that database when it is built, where it wins over a bound
/// setting of the same name.
///
/// The operation preserves the caller's actor isolation, including across suspension.
///
/// - Parameters:
///   - settings: The settings to lay over ``PostgresSettings/current``.
///   - operation: The work to run with the result bound.
/// - Returns: The value `operation` returned.
/// - Throws: The error `operation` threw.
public func withPostgresSettings<Result>(
    merging settings: PostgresSettings,
    _ operation: () async throws -> Result
) async throws -> Result {
    let merged = PostgresSettings.current.values.merging(settings.values) { _, new in new }

    return try await withPostgresSettings(PostgresSettings(merged), operation)
}
