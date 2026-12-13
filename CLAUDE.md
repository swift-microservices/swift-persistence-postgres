# Repository guidelines

This package is the Postgres driver for swift-persistence. Read this before changing anything.

## What this package is

- One product, `PersistencePostgres`: `PostgresDatabase`, `PostgresScope`, `PostgresSettings`,
  the `OperationContext` key the settings are bound under, `PostgresClient.withClient` for a
  client that lives as long as one operation, and, behind the `Configuration` trait,
  `PostgresClient.Configuration.init(config:)`.
- It depends on swift-persistence by tag, PostgresNIO, swift-log, and swift-operation-context, and,
  only when the `Configuration` trait is enabled (the default), on swift-configuration with its own
  traits off (`traits: []`) and on swift-nio-ssl, whose `NIOSSL` that code imports. Nothing else.
- `Configuration` is a package trait, enabled by default. Code that uses swift-configuration is
  wrapped in `#if Configuration`, and the package builds and tests with `--disable-default-traits`.
- Every unit of work is a transaction. Settings are applied with `set_config(name, value, true)`
  and are therefore transaction-local.

## What does not belong here

- `withConnection` or any path that runs statements outside a transaction. Settings are
  transaction-local by design; a session-scoped caller on a pooled connection would leak to the
  next borrower.
- Query, row, or connection abstractions. PostgresNIO's types are that layer.
- Knowledge of what a caller is. The application binds `OperationContext.postgresSettings` where it
  establishes the caller; this package only reads them.
- Migrations, pool sizing and timeouts. Those are the composition root's. `init(config:)` reads only
  the connection keys (host, port, database, user, password, TLS) from a reader the caller has
  already scoped; it never scopes the reader itself.

## Swift

- Swift 6.3, strict concurrency, `Sendable` everywhere it is meaningful.
- There is one logger: the task-local `Logger.current`, read as each unit of work begins. No API
  takes one.
- Tests use Swift Testing and run against a real Postgres; `scripts/test.sh` starts one. The
  database suite fails, rather than skips, when `POSTGRES_HOST` is unset. Every behaviour the
  database promises has a test: caller isolation from an actor and from `@MainActor` across a
  query, commit on return, rollback and unwrapped rethrow on throw, rollback and cleared settings
  on cancellation, settings visible inside and gone after commit and rollback, constant and
  context settings merged with context winning, scope built on the transaction's connection, the
  caller's logger used by each transaction, and a setting the server refuses thrown before the work
  runs.
- `withClient` is proven without a server: caller isolation, a thrown error stopping the client
  and reaching the caller, and cancellation stopping the client.
- `init(config:)` is proven without a server, from an `InMemoryProvider`: every key read, a reader
  scoped per role, TLS required with full verification by default, `disable` ignoring the other
  `tls` keys, trust roots from a file, a client certificate pair, and a missing required key, an
  out-of-range port, an unknown `tls.mode`, half a client certificate pair, and an unreadable client
  certificate each failing with an error that names the key. These tests are wrapped in
  `#if Configuration`.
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

The standard library CI from the swift-microservices-architect skill
([A library's CI workflows](https://github.com/swift-microservices/swift-microservices-architect-skill/blob/main/skills/swift-microservices-architect/references/delivery.md#a-librarys-ci-workflows)).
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
