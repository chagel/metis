# Metis

[![CI](https://github.com/chagel/metis/actions/workflows/ci.yml/badge.svg)](https://github.com/chagel/metis/actions/workflows/ci.yml)
[![License: Apache 2.0](https://img.shields.io/badge/License-Apache--2.0-blue.svg)](LICENSE)
[![PRs Welcome](https://img.shields.io/badge/PRs-welcome-brightgreen.svg)](https://github.com/chagel/metis/pulls)

**Your team's AI workspace for proactive work and controlled automation. Self-hosted. Open source.**

Metis helps you and your team prepare for what's next and carry work through
to completion. Get meeting briefs and draft replies before you ask, turn
requests into multi-step workflows, and review progress and approvals in
one place. Run it on your infrastructure with your choice of supported LLM
provider.

Start with chat. Add shared skills and scheduled routines. Let supported
actions earn more autonomy as you accept their results—with your approval
before they move up.

**[Try Metis locally](#quickstart) · [Explore workflows](docs/workflows.md) · [Deploy on your infrastructure](docs/deployment.md)**

<table>
  <tr>
    <td><img src="docs/metis-2606.png" alt="Metis run board showing workflow progress across projects" height="340"></td>
    <td><img src="docs/metis-2605.png" alt="Metis live streaming agent chat" height="340"></td>
  </tr>
  <tr>
    <td align="center">Track work, handoffs and approvals across projects</td>
    <td align="center">Work with the agent in live streaming chat</td>
  </tr>
</table>

## Put it to work

Metis is for individuals and teams who want an AI agent connected to their
work, with control over hosting, models and delegated actions.

| What you want to do | How Metis helps |
| --- | --- |
| Prepare for the day ahead | Foresight uses your memories, recent chats and granted sources to prepare briefs, drafts and plans as **hunches** you can use or dismiss. |
| Move a request through review | Run multi-step **workflows** with approval gates. Track progress and blocked steps on a board across projects. |
| Keep recurring work moving | Set up **routines** that run saved prompts on a schedule or in response to a webhook. |
| Reuse your team's know-how | Author **skills** in the UI or with the agent, import them from GitHub, and share them with your team. |
| Work in your own codebase | Delegate a workflow step to the **local bridge**, which runs pi, Claude Code or Codex in a git worktree on your machine. |

These are ways to use the existing capabilities; connected sources and
background runs require configuration and authorization.

## Why Metis

### Useful work before the next prompt

Tell Metis what to watch by adding a **direction**. Its Foresight routine can
research that direction alongside your goals, recent conversations and the
calendar, email, issues or documents you've granted it access to. It prepares
work and brings back the result, its sources and why it matters now.

Continue a hunch in chat, mark it useful, or dismiss it. When it proposes a
workflow, review the prepared input and choose **Do it** to start the run.
[Explore hunches →](docs/hunches.md)

### Autonomy you can inspect and adjust

Metis records supported proactive decisions with their rationale, evidence
and outcome. For memory updates, pausing directions and dismissing outdated
hunches, five kept outcomes can earn a request to move up an autonomy level.
You approve the increase; undoing or rejecting an acting decision moves that
kind of action down.

The current ceiling is **act with undo**, within the action's undo window.
Memory review writes start at that level; direction pausing and hunch
dismissal start as proposals. Workflow starts proposed by Foresight and skill
publication remain proposals requiring your action. You can also adjust
supported levels in settings.
[See the decision model and current scope →](docs/decisions.md)

### Memory you can review

Metis records preferences, goals and commitments as you chat. A nightly
review maintains that memory, with before-and-after changes and reasons you
can inspect. Eligible review changes can be undone within their undo window.
[Explore memory →](docs/memory.md)

### Shared work, on your infrastructure

Metis combines team workspaces, shared skills, project workflows and a live
run board. Connect external tools through the connector catalog, including
GitHub, Linear, Notion and Google Workspace. MCP is the primary connector
transport; Google Workspace currently uses the `gws` CLI.

Choose among the LLM providers supported by **[pi](https://pi.dev)**, with
model selection per conversation. Provider keys are managed by the
deployment; connector authorization is managed per team and member.
Metis is licensed under **Apache 2.0**.
[Explore connectors →](docs/connectors.md)

## From a request to a repeatable workflow

1. **Start in chat.** Give the agent a task, attach relevant files and use
   connected tools. It can run shell and coding tools and return artifacts.
2. **Make the process reusable.** Capture know-how in a skill or define a
   workflow with steps and approval gates.
3. **Track and review.** Follow runs across projects, approve a step, request
   changes, or delegate work to your local machine.
4. **Schedule recurring work.** Create a routine, grant the access it needs
   and enable its schedule or webhook trigger.

[Workflows](docs/workflows.md) · [Skills](docs/skills.md) ·
[Routines](docs/routines.md) · [Local bridge](docs/local-bridge.md)

## Controls for background work

Unattended routine turns receive only their granted connector credentials
and allowed host actions. Daily run and cost checks govern whether another
routine can start; a running turn can exceed the cost threshold.

These controls have defined limits: a granted connector includes its write
tools, and routine-launched workflow steps run with the launcher's full
access. Runtime isolation depends on deployment configuration. Review the
[unattended-run boundaries](docs/unattended-runs.md) and
[runtime guide](docs/coding-runtime.md) when setting up automation.

## Quickstart

For a local development instance, install Docker, then run:

```sh
curl -fsSL https://metiser.com/setup | bash
```

The installer clones the repository, prompts for a provider key and starts
Rails, PostgreSQL and pi in containers. It prefers Docker; on Apple silicon
with macOS 26+, it also supports Apple's `container` runtime. You can
[inspect the installer](public/setup) before running it.

Open [localhost:3000](http://localhost:3000) and sign in with the seeded
development account: `admin@metis.local` / `password`.

Or start from a checkout:

```sh
git clone https://github.com/chagel/metis.git
cd metis
cp .env.example .env
# Edit .env to set ANTHROPIC_API_KEY or another supported provider key.
docker compose up --build
# With Apple's container runtime, use bin/container-dev instead.
```

The development stack runs pi inside the app container using the `local`
agent runtime. It does not isolate individual agent runs from the app. For
production, follow the [deployment guide](docs/deployment.md) and choose an
appropriate [agent runtime](docs/coding-runtime.md), such as Docker with
gVisor, E2B, Daytona or microsandbox.

**Try a first task:** ask Metis to turn an attached project brief into a plan.
Then connect a tool your team uses, create a reusable skill, or add a direction
for Foresight to follow. Configure the routine's access before enabling
background work.

To uninstall the local stack, run this from the checkout or its parent:

```sh
curl -fsSL https://metiser.com/setup | bash -s uninstall
```

This removes containers, volumes (including local database data) and locally
built images, while keeping the checkout.

## Architecture and documentation

Metis runs the **pi agent harness** through `pi-agent-rb`, with **Rails 8.1**,
**Hotwire** and **PostgreSQL** providing the application layer. pi executes
the work; Rails manages identity, credentials, visibility and orchestration.
The local bridge can delegate steps to other coding agents on your machine.

- [Vision](VISION.md): product direction and design boundaries.
- [Architecture](docs/architecture.md): how a turn flows through the system.
- [Configuration](docs/configuration.md): providers, environment and account access.
- [Deployment](docs/deployment.md): production setup with Kamal.
- [Agent runtimes](docs/coding-runtime.md): execution environments and isolation.
- [Teams and access](docs/teams.md): collaboration and membership.
- [Observability](docs/observability.md): usage, cost and optional tracing.

## Contribute

Found a problem or have a concrete use case? [Open an issue](https://github.com/chagel/metis/issues).
For code changes, read [VISION.md](VISION.md) and the
[contributor guidance](AGENTS.md), then open a pull request.

```sh
bin/rails test   # Minitest suite
bin/ci           # Lint, security scans and tests
```

Metis grew out of [Themis](https://pipihosting.github.io/themis/), its
Claude-based sibling. See [VISION.md](VISION.md) for the project's origins.

Licensed under the [Apache License 2.0](LICENSE).
