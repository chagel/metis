# TypeScript Patterns

Bugs that pass strict `tsc` and the linter.

## Types that lie

- `as T`, `!` or `any` on data from outside: a request, `JSON.parse`, `fetch`, env, a
  jsonb column, a job payload. Parse it with a schema and infer the type from that.
- zod: `z.object` drops unknown keys silently, and `z.strictObject` is strict only at
  its own level. A misspelled optional field in a nested object then "succeeds"
  without its value. This matters most where the caller is an agent or an integration.
- A catch-all `default` over a union hides the next case. Ask for `satisfies never` or
  a `Record<Status, …>`.
- `||` where `0`, `''` or `false` is a real value.
- A type-only import from server code that became a value import: it pulls the database
  client or a secret into the browser bundle.

## Async

- A promise nobody awaits: `forEach(async …)`, a `try` around a promise that isn't
  awaited, work started in a transaction callback that finishes after the commit.
- An outbound `fetch` without a time limit in a request, a job or app start-up.
- `res.json()` outside the error handling. A proxy or a restarting server can answer
  200 with HTML.
- An error handler that turns every failure into "not found" or an empty list.
