# Row-level security

Binding the tenant to the transaction so that policies can isolate it.

## Overview

A row-level security policy reads the tenant from a setting that is local to the transaction.
The sections below describe the policy, how long the setting lasts, where the tenant is bound,
and what a transaction does when no tenant is bound.

### Policies isolate tenants

Postgres row-level security is tenant isolation: a policy on a table decides which rows a
statement sees and writes, and the policy can read the tenant from a configuration parameter
with `current_setting`, in both `USING` and `WITH CHECK`:

```sql
ALTER TABLE posts ENABLE ROW LEVEL SECURITY;

CREATE POLICY posts_by_author ON posts
    USING (author_id = NULLIF(current_setting('app.caller_user_id', true), '')::uuid)
    WITH CHECK (author_id = NULLIF(current_setting('app.caller_user_id', true), '')::uuid);
```

`NULLIF` matters: once a pooled connection has carried the setting, reading it in a later
transaction yields `''` rather than `NULL`, and `''::uuid` is an error rather than a non-match.

A policy takes effect only on a table with row-level security enabled, as above, and never for a
superuser, a role with `BYPASSRLS`, or the table's owner unless the table also has
`FORCE ROW LEVEL SECURITY`. The service therefore connects as a role that is none of these.

That is all a policy should decide. Whether a caller is an administrator, and what they may do,
is a rule about the application and belongs in the use case, never in a policy: a policy that
reads a role is authorization done in SQL, where it cannot be tested with the rest of the
domain. The application's side is to make sure `app.caller_user_id` is set for the tenant before
any statement in the transaction runs. That is what ``PostgresSettings`` are for.

### Settings are transaction-local

``PostgresDatabase`` applies every setting with `set_config(name, value, true)`. The `true`
makes the setting local to the transaction: visible to every statement inside it, and discarded
when it ends, by commit or by rollback. A pooled connection therefore never carries one caller's
settings into the next caller's transaction, whatever happened to the task that held it.

### Where the tenant is bound

The tenant is known where a request enters the process, and the application carries it from there
to its use cases however it carries the caller, such as a task-local that layer binds:

```swift
enum Caller {
    @TaskLocal static var id: UUID?
}

return try await Caller.$id.withValue(caller.id) {
    try await next(request, context)
}
```

A `Database` layer of the application, built once at startup around the ``PostgresDatabase``,
turns the caller into a setting as each transaction begins. It binds the setting for the task with
``withPostgresSettings(merging:_:)``, over the ones already bound, and runs the database beneath
it:

```swift
/// A database layer that scopes each transaction beneath it to the caller the task carries.
struct CallerDatabase<Scope: Sendable>: Database {
    let database: any Database<Scope>

    nonisolated(nonsending) func withTransaction<T: Sendable>(
        _ operation: (Scope) async throws -> T
    ) async throws -> T {
        var settings: PostgresSettings = [:]
        if let callerId = Caller.id {
            settings["app.caller_user_id"] = callerId.uuidString.lowercased()
        }
        return try await withPostgresSettings(merging: settings) {
            try await database.withTransaction(operation)
        }
    }
}

let database = CallerDatabase(
    database: PostgresDatabase<PostgresPostsScope>(client: client)
)
```

That layer is the only code that knows what a caller means to Postgres. It runs on the caller's
actor, as ``PostgresDatabase/withTransaction(_:)`` does, and layers stack: each adds what it knows
and passes the rest along. A layer that must run the database beneath it with none of the settings
bound above it uses ``withPostgresSettings(_:_:)``, which binds its settings in their place.

Bind what describes the call. A setting that belongs to one database, such as its `role` or
`application_name`, is given to that database when it is built, where it wins over a bound setting
of the same name. A transaction therefore never runs with another database's value for it.

### No tenant means no setting

A transaction begun with no tenant bound runs without one. Under a policy like the one above that
read returns no rows rather than failing. Write policies so that an unbound tenant sees nothing,
and keep one integration test in each service that asserts exactly that.

Work that must see every tenant, an administrator's report, a job run by another service, does
not bind a tenant and does not run through the policed role at all: it connects as a role whose
policy is `USING (true)`, and the use case that owns it names the tenant it means in its own
`WHERE` clause.
