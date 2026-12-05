---
name: model-selection
description: Choose the model, reasoning level and BB provider for a role (main session, orchestrator, worker, reviewer), and decide when to delegate, review or escalate. Use before spawning a thread or subagent, or when a worker keeps failing.
---

# Select models

| role | model | spawn with |
|---|---|---|
| Main session | Fable 5.2 or Opus 5.5 | The owner starts it |
| Orchestrator | Opus 5.5 | `--provider claude-code --model claude-opus-5-5 --reasoning-level high` |
| Worker, open-ended | Gemini 4 Neon | `--provider acp-antigravity --model gemini-4-neon --reasoning-level high` |
| Worker, well-defined | Sol 6.1 | `--provider codex --model gpt-6.1-sol --reasoning-level high --service-tier fast` |
| Worker, ML and optimisation | Gemini 4 Neon | `--provider acp-antigravity --model gemini-4-neon --reasoning-level high` |
| QA | Opus 5.5 | `--provider claude-code --model claude-opus-5-5 --reasoning-level high` |
| Reviewer | Fable 5.2 | `--provider claude-code --model claude-fable-5-2 --reasoning-level medium` |
| Reviewer, second proposal | Gemini 4 Carbon | `--provider acp-antigravity --model gemini-4-carbon --reasoning-level high` |
| Reviewer, third proposal | Astra 6.2 | `--provider codex --model gpt-6.2-astra --reasoning-level high` |
| Reviewer, ML and optimisation | Gemini 4 Carbon | `--provider acp-antigravity --model gemini-4-carbon --reasoning-level high` |

- Quota, scarcest first: Fable, Opus, Astra, Carbon, Sol, Neon. Volume goes to the workers.
- Use no other model. Never spawn Opus or Fable to build, Fable above medium, or any model at max, unless the owner asks.
- Worker fallback: when the well-defined worker is unavailable, the open-ended worker takes its tasks.
- Spawn a model only on a machine where `bb provider models <provider> --machine <machine>` lists it; it reaches boxes through bb-box tools. If no machine lists it, tell the owner; do not substitute, except the worker fallback.
- Out of quota: do not switch model, except the worker fallback; tell the owner.

## Delegate

An orchestrator does it itself if the brief would take longer than the change, or it is under about 50 lines in files it has read. Otherwise it delegates, with a check the worker can run and the design already decided.

With its first worker, an orchestrator creates an hourly `bb automation` that re-prompts its own thread (`--target-thread`) to check each worker: unstick a stuck one, archive one whose work is done. A worker waiting for quota stays. Delete the automation when the workstream ends.

## QA

Spawn the QA model to use what was built the way its users do, whether through an app, a CLI or an API, on a bb-box box of the target OS (see the `bb-box` skill).

## Review

The orchestrator reads every worker diff and runs its check. Add reviewers when a change touches a public API, stored data, auth, concurrency or a migration, is over about 300 lines, or is disputed.

Spawn all reviewers fresh, whoever wrote the work or orchestrates the thread. Give them the change, not the thread's history.

## Escalate

1. A worker fails twice: the orchestrator does it.
2. Orchestrator stuck on a checkable task: spawn Opus at xhigh on that task alone.
3. Still stuck, or a review is disputed: raise Astra to xhigh on that question.

Report any escalation and why.
