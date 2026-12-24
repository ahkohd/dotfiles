---
name: model-selection
description: Choose the model, reasoning level and BB provider for a role (main session, orchestrator, worker, reviewer), and decide when to delegate or review. Use before spawning a thread or subagent.
---

# Select models

| role | model | spawn with |
|---|---|---|
| Main session | Fable 5.2 or Opus 5.6 | The owner starts it |
| Orchestrator | Opus 5.6 | `--provider claude-code --model claude-opus-5-6 --reasoning-level medium` |
| Orchestrator | Gemini Neon | `--provider acp-antigravity --model gemini-4-neon --reasoning-level high` |
| Orchestrator, ML and optimisation | Gemini Neon | `--provider acp-antigravity --model gemini-4-neon --reasoning-level high` |
| Worker, open-ended | Gemini Neon | `--provider acp-antigravity --model gemini-4-neon --reasoning-level high` |
| Worker, well-defined | Gemini Helium | `--provider acp-antigravity --model gemini-helium --reasoning-level high` |
| Worker, open-ended or well-defined | Sonnet 5.6 | `--provider claude-code --model claude-sonnet-5-6 --reasoning-level medium` |
| Worker, ML and optimisation | Gemini Neon | `--provider acp-antigravity --model gemini-4-neon --reasoning-level high` |
| QA | Opus 5.6 | `--provider claude-code --model claude-opus-5-6 --reasoning-level medium` |
| Reviewer | Fable 5.2 | `--provider claude-code --model claude-fable-5-2 --reasoning-level medium` |
| Reviewer | Astra 6.3 | `--provider codex --model gpt-6.3-astra --reasoning-level high` |
| Reviewer, ML and optimisation | Gemini Carbon | `--provider acp-antigravity --model gemini-4-carbon --reasoning-level high` |
| Reviewer, ML and optimisation, second | Astra 6.3 | `--provider codex --model gpt-6.3-astra --reasoning-level high` |

- Quota, scarcest first: Fable, Opus, Sonnet, Astra, Carbon, Helium, Neon. Volume goes to the workers.
- Use no other model or reasoning level. Spawn only workers to build.
- Brief builders and orchestrators to load the `swe` skill; reviewers load `REVIEW.md` and QA loads neither: `bb skill show "$(bb skill list --json | jq -r '.skills[] | select(.name=="swe").id')" --path skills/swe/SKILL.md`.
- Spawn every thread with `--parent-self --parent-notifications stuck --lifecycle-owner-thread "$BB_THREAD_ID"`, and brief it to send its result with one `bb thread tell` when done.[^relay]
- Worker fallback: when the well-defined worker is unavailable, the open-ended worker takes its tasks. Put "fallback" in the thread title and the brief.
- Spawn a model only on a machine where `bb provider models <provider> --machine <machine>` lists it; it reaches boxes through bb-box tools.
- If no machine lists a model, or it is out of quota, tell the owner; do not substitute, except the worker fallback.

## Orchestration

An orchestrator makes a change itself if it is under about 50 lines in files it has read, or quicker than a brief. Otherwise, a task whose design and a check the worker can run fit in a short brief goes to the well-defined worker;[^study] any other goes to the open-ended worker, which designs it, splits the build among well-defined workers and hands back one change for review. The ML and optimisation worker designs its own work.

An orchestrator, or an open-ended worker that splits the build, keeps a `bb automation` from its first spawn that re-prompts it (`--target-thread`) every 2 hours to check the threads it spawned: unstick stuck ones, archive finished ones, leave those waiting for quota. It deletes the automation when the work ends.

## QA

Spawn the QA model to use what was built the way its users do, on a bb-box box of the target OS (see the `bb-box` skill). It outranks unit tests.

## Review

Review every change with the `review_change` tool. Set `mlOrOptimisation` for ML and optimisation work. Pass the builder's thread so it runs the fix loop. It runs in the background and wakes you once with the result. If it reports reviewers unavailable, tell the owner.

Whoever acts on the findings loads `REVIEW.md`: `bb skill show "$(bb skill list --json | jq -r '.skills[] | select(.name=="model-selection").id')" --path REVIEW.md`.

[^study]: Token spend study, 1 to 10 Dec 2026. A blind rater judged 19 of 29 Neon worker briefs well-defined. Giving those to the well-defined worker (Hydrogen then) would have saved about $1,500 to $2,500.
[^relay]: Token spend study, 1 to 10 Dec 2026. 76% of orchestrator and main-session spend was not started by the owner: messages from parents and children, and automation and completion notices.
