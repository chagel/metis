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

Who may see a row and who may issue a token are in [DATA_ACCESS.md](DATA_ACCESS.md).

- [ ] The tenant, author and role come from the verified session or token, never from the input. No `{...row, ...body}` into a write
- [ ] Every id in the input is checked: the row it changes and each row it points at
- [ ] Outbound requests to user-supplied URLs block private, loopback and link-local addresses at connect time, and again after redirects. A development exemption can't be on in production
- [ ] `jose`: `jwtVerify` checks issuer and audience only when given them, and accepts a token without `exp` unless `requiredClaims` lists it
- [ ] SAML: the signed assertion is the one that is read; audience, recipient and expiry are checked; an assertion and its request id work once
- [ ] The address to return to after sign-in stays on our own origin
- [ ] A session that says "admin" or "active" is checked against the database, or lives only briefly
- [ ] Development sign-in and test switches stop the server from starting in production
- [ ] Links from input allow only `http(s)` where they reach an email, another client or non-React HTML: zod's `z.url()` accepts `javascript:`. React 19 blocks such an `href` itself, so there it isn't a P1
- [ ] Public endpoints without a session: a rate limit, a body size limit, and the same answer whether or not the record exists
- [ ] Error reports carry no text that users typed, no request bodies and no tokens. An allowlist of fields holds better than removing known ones
- [ ] MCP: a tool checks the same scope and permissions as its REST route, and results from an MCP server are untrusted input
