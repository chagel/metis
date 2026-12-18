# Data Access: Permissions, Writes, Jobs, Queries

## One rule, every path

For each kind of record the diff reads or exposes, find the rule for who may see it,
then list every path to it: list, detail, search, count or badge, later pages, export,
related rows, error text, webhook, delivery log, job, live signal. Look for the one
that skips the rule or has its own copy of it.

- **Existence and timing leak too.** "Something changed in this workspace", sent to
  everyone, tells them when a colleague works in a private folder. So do a count, a
  409 instead of a 404, and a log row with no content.
- **Raw data forwarded.** An event or audit row written for internal use and then sent
  out whole carries fields that the outgoing format promised to leave out. Ask for a
  list of allowed fields.
- **Access that ends.** When a record moves to another team, lists must drop it. Whether
  an old link still opens is policy: check that it does what the PR says. Queued work
  checks access again when it runs, and stopping it must not delete the record of what
  was already sent.
- **Admins** don't automatically see other people's private spaces. A count made from
  what the admin can see is then wrong as proof that something is unused.

## Credentials

- **Who may issue it** matters as much as what it can do. If an admin can create a token
  that acts as any member, the admin has every member's access, private spaces
  included. Acting for a person needs that person's consent.
- A scope added to an existing route gives its holders everything that route can do.
- Rows from before an owner column existed have no owner. They must match nobody. A
  fallback to the caller, or a backfill that guesses from a similar column, gives
  access away.
- Deactivating a person must reach their tokens, tokens that act for them, queued work
  and open streams.

## Writes that race

- A decision made on a read, then a write, with no lock or constraint between them:
  "last admin", "first to accept", "not used yet".
- A job or event created outside the transaction of its write: it runs after a
  rollback, or is lost after a commit.
- A retry or a repeated request that makes a second event with a new id. The receiver
  can't tell it from a new one. Check that "completed" fires on the change, not on
  every write that contains the value.
- A client that makes a new id for every attempt. The first one was saved but its answer
  was lost, so pressing the button again makes a second record. One id per form or draft.
- A state worked out from a row that another process may delete ("resent" because a
  newer delivery exists).
- Jobs run twice and overlap. A scheduled job's payload must pass its own schema.

## Connection pools

- Work inside a transaction that takes another connection from the same pool. Once
  every connection is held by a transaction waiting for a second one, all of them wait
  forever. Look for a helper that uses the global client instead of the transaction.
- Add up the pools of all processes, with old and new versions running together during a
  deploy, and compare that with the database login's limit. Count the job library's
  own pool and any LISTEN connection.

## Pagination and counts

- The order needs a unique last column, and the cursor must hold every column of the
  order. Otherwise rows with equal values repeat or go missing. Check nullable columns.
- Permission and search filters belong in the query, before `LIMIT`.
- The cursor is input: validate it, and never let it carry the tenant or the filter.
- A count or badge uses the same rule and range as the list it describes. "Mark all
  read" covers only what the person could see.

## Kysely and postgres.js

Types prove that columns exist, not that the query is right.

- A missing tenant filter compiles. So does a permission rule about a table that the
  query doesn't read; it fails only when run.
- `db` used inside `transaction().execute(async trx => …)`, directly or in a helper: that
  query runs outside the transaction.
- `sql.raw`, `sql.ref`, `sql.table`, `sql.unsafe` or a dynamic column with input that isn't
  checked against a fixed list.
- `executeTakeFirst()` where a missing row is an error: it returns `undefined`. An
  `update` whose affected row count nobody checks.
- postgres.js returns `bigint`, `count(*)` and `numeric` as **strings** unless the client
  sets a parser. `countAll<number>()` only changes the type, so `count + 1` is `'51'`.
- A join to a one-to-many table repeats the parent rows: wrong counts, sums and limits.
