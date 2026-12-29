// Copyright (c) 2026 Zaid Rahhawi
// SPDX-License-Identifier: MIT
// See LICENSE for license information.

/// Configuration parameters a ``PostgresDatabase`` applies to each transaction it begins.
///
/// Every entry becomes `set_config(name, value, true)` at the start of the transaction, so it is
/// visible to every statement inside and discarded when the transaction ends, whether by commit
/// or by rollback. A parameter can be any Postgres setting, such as `statement_timeout`, or a
/// custom one the application's policies read back with `current_setting`:
///
/// ```swift
/// let settings: PostgresSettings = ["app.caller_user_id": userId.uuidString.lowercased()]
/// ```
///
/// Settings are passed to the database when it is built. Settings that differ from one call to
/// the next, such as who is calling, are given to a database built for that call.
public struct PostgresSettings: Sendable, Hashable, ExpressibleByDictionaryLiteral {
    private var values: [String: String]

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

    /// Whether no parameter is set.
    public var isEmpty: Bool {
        values.isEmpty
    }

    /// The parameters in name order, which is the order they are applied in.
    ///
    /// - Complexity: O(*n* log *n*), where *n* is the number of parameters.
    public var sorted: [(name: String, value: String)] {
        values.sorted { $0.key < $1.key }.map { (name: $0.key, value: $0.value) }
    }
}
