# ``PersistencePostgres``

The Postgres driver for `Persistence`: transactions over a `PostgresClient`, with per-transaction settings.

## Overview

``PostgresDatabase`` is a `Database` over a PostgresNIO connection pool. Each unit of work
borrows a connection, begins a transaction, applies the transaction's ``PostgresSettings``,
builds the application's ``PostgresScope`` on that connection, and hands it to the work.

The transaction closure preserves the caller's actor isolation, including across suspension,
so an actor can read and update its own state inside the closure.
Other work on that actor may run while the closure is suspended. Database rollback does not
undo in-memory mutations. The scope and its transaction-bound repositories must not outlive the
operation; finish all work using them before returning or throwing. `Sendable` does not extend
their lifetime, and a nonescaping closure does not prevent its arguments from being retained.

Repositories inside the scope use PostgresNIO directly. This package adds no query, row, or
connection abstraction of its own; the driver's types are that layer.

### Example

The application's scope builds its repositories on the transaction's connection, and the
composition root builds one database over the pool:

```swift
struct PostgresPostsScope: PostgresScope, CreatePostUseCaseScope {
    let postRepository: any PostRepository

    init(connection: PostgresConnection) {
        self.postRepository = PostgresPostRepository(connection: connection)
    }
}

let database = PostgresDatabase<PostgresPostsScope>(
    client: client,
    settings: ["application_name": "posts"]
)
```

Settings that differ from one call to the next, such as who is calling, are bound for the task
by a `Database` layer of the application, with ``withPostgresSettings(merging:_:)``. The database
applies them beneath its own: where both name a parameter, the database's own value wins.

```swift
return try await withPostgresSettings(merging: ["app.caller_user_id": callerId]) {
    try await database.withTransaction(operation)
}
```

<doc:RowLevelSecurity> shows the whole layer. ``withPostgresSettings(_:_:)`` binds its settings
in place of the ones already bound, for work that must run with none of them.

### Logging

``PostgresDatabase`` logs to swift-log's task-local `Logger.current`, read as each transaction
begins: the transaction and its `set_config` queries use the logger of the task that calls
``PostgresDatabase/withTransaction(_:)``. Repositories pass `Logger.current` to PostgresNIO's
`query` and `execute` as well, so a `withLogger` scope bound where a request or task begins covers
every query under it:

```swift
func create(title: String) async throws {
    try await connection.query("INSERT INTO posts (title) VALUES (\(title))", logger: Logger.current)
}
```

## Topics

### The database

- ``PostgresDatabase``
- ``PostgresScope``

### Settings

- ``PostgresSettings``
- ``withPostgresSettings(_:_:)``
- ``withPostgresSettings(merging:_:)``

### Design

- <doc:RowLevelSecurity>
