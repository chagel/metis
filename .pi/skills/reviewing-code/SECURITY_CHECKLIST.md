# Security Checklist for PR Reviews

The first sections are written for Rails (Metis); the last one covers TypeScript, Node and the browser. The principles are the same in any stack: authenticate, scope every query to the caller, parse input at the boundary, keep secrets out of logs and bundles.

## Authentication & Authorization

- [ ] All new endpoints require `authenticate_user!` (inherited from ApplicationController)
- [ ] Webhook endpoints verify signatures instead of user auth
- [ ] User can only access their own resources (scoped queries: `current_user.conversations.find(id)`)
- [ ] No direct `Model.find(params[:id])` without ownership check for user-scoped data

## Input Validation

- [ ] Strong params whitelist all allowed attributes
- [ ] JSONB fields use parameterized queries, not string interpolation
- [ ] User input is sanitized before rendering (Rails auto-escapes in ERB, but watch `raw`/`html_safe`)
- [ ] File uploads validate content type and size

## Credential Safety

- [ ] Secrets use `Rails.application.credentials`, never hardcoded
- [ ] No credentials in logs, error messages, or API responses
- [ ] Test files stub credentials, never use real tokens
- [ ] `.env` files and credential files are in `.gitignore`

## SQL & Data

- [ ] No raw SQL with user input — use parameterized queries or ActiveRecord
- [ ] JSONB queries use `->?` parameter binding, not string interpolation
- [ ] Bulk operations use transactions where atomicity matters

## Agent & MCP Security

- [ ] Agent tools have appropriate permission boundaries
- [ ] File access restrictions enforced (no reading `.env`, credentials, etc.)
- [ ] Code generation runs in isolated worktrees, not the main repo
- [ ] PR creation uses branch prefixes to avoid overwriting user branches

## Rails Pitfalls

- [ ] No `skip_before_action :verify_authenticity_token` without good reason
- [ ] No `html_safe` on user-provided content
- [ ] No `send(params[:method])` or other dynamic dispatch with user input
- [ ] No `eval`, `instance_eval`, or `class_eval` with external data

## TypeScript / Node / Web

- [ ] Every request body, query, header, webhook payload and queue job is parsed with a schema (zod `strictObject` / `parse`), not cast with `as`
- [ ] Mass assignment: no `{...row, ...body}` or spreading a parsed body into an insert/update; the tenant, author and role come from the verified session or token, never from the input
- [ ] Every id in the input is checked: the row it changes and each row it points at belong to the caller's tenant and are visible to them
- [ ] SQL uses tagged templates or bound parameters; no `sql.unsafe`, string concatenation or identifiers built from input
- [ ] No `dangerouslySetInnerHTML`, `innerHTML`, or `href`/`src` from user input without sanitizing (and no `javascript:` URLs)
- [ ] Outbound requests to user-supplied URLs (webhooks, link previews, imports) block private and loopback addresses, and re-check after redirects (SSRF)
- [ ] JWT / token verification pins the algorithm, and checks issuer, audience and expiry (`jose` `jwtVerify` options)
- [ ] Signatures and secrets compared with `crypto.timingSafeEqual`, not `===`
- [ ] No secrets in client-exposed env (`VITE_*`, `NEXT_PUBLIC_*`, `import.meta.env`) or the browser bundle
- [ ] No `child_process.exec` / `execSync` with interpolated input (use `execFile` with an args array); no `eval` / `new Function` on external data
- [ ] File paths from input resolved and confined to their root (path traversal)
- [ ] Cookies: `HttpOnly`, `Secure`, `SameSite`; state-changing routes that use cookie auth are protected against CSRF
- [ ] CORS doesn't reflect arbitrary origins with credentials
- [ ] `npm audit` / Dependabot alerts: a new dependency is maintained and needed
