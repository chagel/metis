# TypeScript / Node / React Anti-Patterns to Catch in Reviews

Assume `strict` mode and a linter (Biome or ESLint) run in CI: don't report what
`tsc` or the linter already fails on. These are the bugs that type-check and lint
clean. Check the repo's `tsconfig.json` and lint config first; a rule it turned
off (e.g. `noNonNullAssertion`) is a decision, not a finding.

## Types That Lie

The compiler trusts these, so a wrong one is a runtime bug with a green build.

```ts
// BAD: unchecked data typed by assertion
const body = (await req.json()) as CreateTask;
const event = JSON.parse(raw) as WebhookEvent;
const row = result[0] as Task;            // may be undefined

// GOOD: parse at the boundary; the type follows from the schema
const body = createTask.parse(await req.json());
type CreateTask = z.infer<typeof createTask>;
```

Flag:
- `as T`, `as unknown as T`, `<T>x` on data from a request, `JSON.parse`, `fetch`,
  env, a jsonb column, a queue payload or a webhook. Boundaries parse; the
  inside trusts.
- `any` (explicit, or leaking from an untyped dependency) flowing into typed code.
- `!` on a value that can really be missing (array index, `Map.get`, `find`).
- `@ts-ignore`, or `@ts-expect-error` without a reason.
- Hand-written types that duplicate a schema (`z.infer`, the DB schema): they drift.
- A function returning `Promise<any>` or an implicit wide type at a module's
  public edge; an exported function deserves a declared return type when
  callers depend on its shape.

## Unions and Exhaustiveness

```ts
// BAD: a new status silently falls through to the default
switch (task.status) {
  case 'open': return 'Open';
  case 'done': return 'Done';
  default: return '';
}

// GOOD: adding a status fails to compile here
switch (task.status) {
  case 'open': return 'Open';
  case 'done': return 'Done';
  default: return task.status satisfies never;
}
```

- A `switch` / `if` chain over a union with a catch-all `default` hides new cases.
- A `Record<Status, …>` lookup (or `satisfies Record<…>`) is often better than a switch.
- A bag of optional fields where only some combinations are valid should be a
  discriminated union (`{kind: 'a', …} | {kind: 'b', …}`).
- A closed set of values as `string` instead of a literal union.

## Async

```ts
// BAD: not awaited, errors vanish, the write may not finish before the response
items.forEach(async item => { await save(item); });
void notify(user);

// GOOD
await Promise.all(items.map(item => save(item)));   // or a for…of loop when order or load matters
await notify(user);
```

- Floating promises: a call to an async function whose result is dropped, unless
  it is deliberately fire-and-forget with its own `.catch`.
- `forEach(async …)`, `filter(async …)`, `if (asyncFn())` (a promise is always truthy).
- `Promise.all` over unbounded input against a DB or an API: no concurrency limit.
- Sequential `await` in a loop where the calls are independent (and the reverse:
  `Promise.all` where order or a transaction matters).
- A `try` that wraps a promise it doesn't `await`: the catch never runs.
- A transaction callback that starts work it doesn't await: it runs after commit,
  outside the transaction.
- Missing `AbortSignal` / timeout on outbound `fetch` in a request path.

## Errors

- `catch (e)` is `unknown`: `e.message` without narrowing (`e instanceof Error`).
- `catch {}` or `catch { return null }` that swallows a real failure. Catch the
  specific error at the boundary and let others reach the error monitor.
- Throwing strings or plain objects; losing the cause (`new Error(msg, {cause: e})`).
- An error message sent to the caller that names rows or URLs they can't see.
- Unhandled rejections in a server: an async route handler the framework doesn't
  await, an event-emitter callback, a timer.

## Values and Equality

- `||` where `??` is meant: `0`, `''` and `false` become the default.
- `==` / `!=` outside `== null`.
- `Array.prototype.sort` / `reverse` / `splice` mutating an array the caller or
  React state owns. Use `toSorted`, `toReversed`, `toSpliced`, spreads.
- Object spread to update a record: `{...row, ...input}` lets an input key the
  caller shouldn't set through (see Mass assignment in the security checklist).
- Dates: `new Date(string)` on a non-ISO string, local-time math on the server,
  `toLocaleString` without an explicit time zone, milliseconds vs seconds mixed.
- Floating-point money; `parseInt` without a radix or on untrusted input
  (`Number()` plus a schema is clearer).

## Module Boundaries

- Server-only code (DB clients, secrets, `node:` modules) imported into a file
  the browser bundle includes. Look for type-only imports that became value
  imports.
- A cycle between modules (initialization order bugs, `undefined` at import time).
- Barrel files (`index.ts` re-exporting everything) that pull a heavy or
  server-only module into the client.
- Top-level side effects in a module that tests or other entry points import.

## React

```tsx
// BAD: derived state synced in an effect — one render stale, easy to desync
const [fullName, setFullName] = useState('');
useEffect(() => setFullName(`${first} ${last}`), [first, last]);

// GOOD: compute it during render
const fullName = `${first} ${last}`;
```

- `useEffect` used for derived state, for event handling, or to fetch data the
  app's data layer (React Query, a loader, a sync engine) should own.
- Effects without cleanup: subscriptions, timers, listeners, in-flight requests
  whose result lands after unmount or after the input changed (race on fast typing).
- Stale closures: a callback or interval reading state captured at mount.
- `key={index}` on a list that reorders, inserts or deletes: state attaches to the
  wrong row.
- An object or array literal, or an inline function, passed to a memoized child or
  an effect dependency, defeating the memo or re-running the effect each render.
- Clearing a form or closing a dialog before the write is accepted: typed text is
  lost when the server refuses.
- Optimistic updates that don't roll back on failure, or that render something
  the server would store differently.
- User-visible strings inline when the repo has an i18n dictionary.
- Accessibility the linter can't see: a clickable `div`, a dialog without focus
  management, an icon button without a label.

## Data Access

- Tagged-template SQL (`sql\`…${x}\``) is parameterized; `sql.unsafe(…)`, string
  concatenation, or an identifier built from input is not.
- A query that answers a caller without the tenancy filter the repo uses
  (account, team, member).
- Read-then-write decisions without a constraint or a row lock
  (`select … for update`), when two callers can race.
- N+1: an `await` per row inside a loop over query results.
- A job enqueued outside the transaction of the write it belongs to: a rolled-back
  write still runs the job.
- Jobs that aren't safe to run twice or to overlap themselves; a cron job whose
  input schema rejects `{}`.
- Migrations: editing one already applied; a `down` that loses data or widens access.

## Tests

- New logic without a unit test; a new endpoint or permission rule without an
  integration test that checks the refused callers, not only the allowed one.
- Mocks of the module under test, or mocks so wide the test proves only the mock.
- Snapshot tests standing in for assertions on the behavior that matters.
- Tests depending on order, wall-clock time or shared rows (use fake timers,
  fresh ids per run).
- `test.only` / `describe.only` / `.skip` left in.
- Assertions on implementation details (call counts on internals) instead of
  outcomes.
