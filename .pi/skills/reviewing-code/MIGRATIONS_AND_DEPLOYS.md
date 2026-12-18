# Migrations and Deploys

## Migrations

During a deploy the old version runs on the new schema, and after a rollback it runs
there for longer. Read each migration against the code **before** this PR too.

- **Expand first, remove later.** Dropping or renaming a column, or adding a `NOT NULL`
  without a default or a stricter `CHECK`, breaks the version still running. The
  removal goes in a later deploy.
- **Locks.** `CREATE INDEX` without `CONCURRENTLY` (which can't run in a transaction),
  a validated foreign key or `CHECK` on a big table, a type change that rewrites it. Ask
  for a `lock_timeout`: a migration that waits for a lock blocks everyone behind it.
- **Backfills** in batches and outside the schema change. If old rows are ambiguous,
  leave them empty or stop. Don't guess.
- **The down step never widens access.** Dropping a column that limits a token leaves an
  unlimited token for the old code: revoke it first, under a lock that also stops new
  ones from being issued. Try the down step on rows that only the new version can
  make: new enum values, nulls, arrays that end up empty.
- Versions sort after the newest one on main, also compared with open PRs.

## Deploys

- **Settings are checked before traffic moves**, for every role, by the same code that
  uses them. A check that reads a setting differently from the driver proves nothing:
  with a repeated URL parameter, one may take the first and the other the last.
- **Half-finished releases.** Find the order in which roles switch. If the web role is
  live and the worker fails to start, what runs, and do the docs say so?
- **Stopping.** `server.close()` waits for open responses, so on SIGTERM end streams
  first, then close idle connections. One time limit covers the whole shutdown: it starts
  before the first `await` and is shorter than the platform's kill timeout.
- **Rollback** with the newer schema still in place, and with the old image still kept.
- **Commands in docs and scripts get copied.** Look for a trial or restore command that
  points at production, a target that can be read in two ways (a name or a whole
  connection string), and a step that changes something shared with another system.
- **Public docs** don't say how production is set up or run.
