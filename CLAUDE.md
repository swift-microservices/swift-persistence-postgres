# Repository guidelines

This package is the Postgres driver for swift-persistence. Read this before changing anything.

## What this package is

- One product, `PersistencePostgres`: `PostgresDatabase`, `PostgresScope`, `PostgresSettings`,
  and `withPostgresSettings(_:)` and `withPostgresSettings(merging:)`, which bind settings for a
  task.
- It depends on swift-persistence by tag, PostgresNIO, and swift-log. Nothing else.
- Every unit of work is a transaction. Settings are applied with `set_config(name, value, true)`
  and are therefore transaction-local.

## What does not belong here

- `withConnection` or any path that runs statements outside a transaction. Settings are
  transaction-local by design; a session-scoped caller on a pooled connection would leak to the
  next borrower.
- Query, row, or connection abstractions. PostgresNIO's types are that layer.
- Knowledge of what a caller is. A `PostgresDatabase` applies the settings bound for the task
  beneath the ones it was built with; a `Database` layer of the application binds a call's
  settings with `withPostgresSettings(merging:)`.
- Extensions on PostgresNIO's types, such as helpers that build, configure or run a
  `PostgresClient`. The application owns its client; this package takes one.
- Migrations, pool sizing and timeouts. Those are the composition root's.

## Swift

- Swift 6.3, strict concurrency, `Sendable` everywhere it is meaningful.
- There is one logger: the task-local `Logger.current`, read as each unit of work begins. No API
  takes one.
- Tests use Swift Testing and run against a real Postgres; `scripts/test.sh` starts one. The
  database suite fails, rather than skips, when `POSTGRES_HOST` is unset. Every behaviour the
  database promises has a test: caller isolation from an actor and from `@MainActor` across a
  query, commit on return, rollback and unwrapped rethrow on throw, rollback and cleared settings
  on cancellation, settings visible inside and gone after commit and rollback, the task's
  settings applied beneath the database's own, scope built on the transaction's connection, the
  caller's logger used by each transaction, and a setting the server refuses thrown before the
  work runs.
- Binding is proven without a server: nested `withPostgresSettings(merging:)` scopes accumulating
  with the inner one winning, `withPostgresSettings(_:)` holding only its own settings, each
  ending with its scope, and caller isolation.
- Doc comments on every public declaration; the DocC catalog is the long-form explanation.
- Use the checked-in `.swift-format`, copied exactly from apple/swift-temporal-sdk at
  `508797b5468dbc532f77c317bf9df0cb3231f5c1`: four-space indentation, 150-column lines,
  and ordered imports. Format all tracked Swift files, including `Package.swift`, and run
  `swift-format lint --strict`. Public documentation remains a repository requirement even
  though this formatter does not enforce it.
- File headers use the compact license format documented below.

## Releases

- Every pull request carries exactly one label: `⚠️ semver/major`, `🆕 semver/minor`,
  `🔨 semver/patch`, or `semver/none`. The label check blocks merging without one.
- Releases are GitHub Releases, created by the Auto Release workflow: run it by hand on `main`
  and it computes the next version from the labels of the pull requests merged since the last
  release, tags it, and writes the notes from `.github/release.yml`. A major bump is refused
  there and is cut by hand.
- Consumers pin by tag, never by branch or path.

## CI

The standard library CI from [ci](https://github.com/swift-microservices/ci#a-library).
Exceptions:

- `postgres_image: postgres:18-alpine` runs the tests in the ci repository's `tests.yml` beside a
  PostgreSQL 18 service, health-checked with `pg_isready`, because swiftlang's
  `swift_package_test.yml` cannot attach one: the same toolchains and flags, `swift test -c
  release`. The static Linux SDK build still runs through swiftlang's workflow with its tests
  turned off.
- The Foundation linking check skips `PersistencePostgres`
  (`foundation_linking_check_excluded_products`): it depends on PostgresNIO 1.33, which links full
  Foundation. Owned code uses FoundationEssentials where available. Remove the exclusion when
  PostgresNIO no longer requires full Foundation.
