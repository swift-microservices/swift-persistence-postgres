# ``PersistencePostgres``

The Postgres driver for `Persistence`: transactions over a `PostgresClient`, with per-transaction settings.

## Overview

``PostgresDatabase`` is a `Database` over a PostgresNIO connection pool. Each unit of work
borrows a connection, begins a transaction, applies the ``PostgresSettings`` for the call,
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

Where the caller becomes known, its settings are bound for every transaction under that task:

```swift
var operationContext = OperationContext.current
operationContext.postgresSettings = ["app.caller_user_id": caller.id.uuidString.lowercased()]
return try await OperationContext.withContext(operationContext) {
    try await next(request, context)
}
```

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

The logger given to ``PostgresNIO/PostgresClient/withClient(configuration:isolation:logger:operation:)``
is the pool's background logger, for the life of the client.

Code that passes a logger explicitly still compiles, with deprecation warnings.
``PostgresDatabase/init(client:settings:logger:)`` binds its logger as `Logger.current` while each
transaction runs, and a scope that implements ``PostgresScope/init(connection:logger:)`` is built
with `Logger.current`. A scope implements exactly one of the two initializers.

### Configuration

With the `Configuration` package trait, on by default, a client configuration is read from a
swift-configuration `ConfigReader`. Each pool reads the same keys from its own scope, so one source
can configure a pool per database role:

```swift
let config = ConfigReader(provider: EnvironmentVariablesProvider())
let app = try PostgresClient.Configuration(config: config.scoped(to: "postgres.app"))
let migrator = try PostgresClient.Configuration(config: config.scoped(to: "postgres.migrator"))
```

The keys are `host`, `port`, `database`, `user`, `password`, `tls.mode`, `tls.trustRootsPath`,
`tls.certificatePath`, and `tls.privateKeyPath`. TLS is required, with full certificate and host
name verification, unless `tls.mode` is `disable`.
``PostgresNIO/PostgresClient/Configuration/init(config:)`` documents each key, its type, and its
default.

## Topics

### The database

- ``PostgresDatabase``
- ``PostgresScope``

### Settings

- ``PostgresSettings``
- ``PostgresSettingsKey``
- ``OperationContext/OperationContext/postgresSettings``

### Clients

- ``PostgresNIO/PostgresClient/Configuration/init(config:)``
- ``PostgresNIO/PostgresClient/withClient(configuration:isolation:logger:operation:)``

### Design

- <doc:RowLevelSecurity>
