---
name: model-selection
description: Choose the model, reasoning level and BB provider for a role (main session, orchestrator, worker, reviewer), and decide when to delegate or review. Use before spawning a thread or subagent.
---

# Select models

| role | model | spawn with |
|---|---|---|
| Main session | Fable 5.2 or Opus 5.5 | The owner starts it |
| Orchestrator | Opus 5.5 | `--provider claude-code --model claude-opus-5-5 --reasoning-level high` |
| Orchestrator | Gemini 4 Neon | `--provider acp-antigravity --model gemini-4-neon --reasoning-level high` |
| Orchestrator, ML and optimisation | Gemini 4 Neon | `--provider acp-antigravity --model gemini-4-neon --reasoning-level high` |
| Worker, open-ended | Gemini 4 Neon | `--provider acp-antigravity --model gemini-4-neon --reasoning-level high` |
| Worker, well-defined | Gemini 4 Hydrogen | `--provider acp-antigravity --model gemini-4-hydrogen --reasoning-level high` |
| Worker, ML and optimisation | Gemini 4 Neon | `--provider acp-antigravity --model gemini-4-neon --reasoning-level high` |
| QA | Opus 5.5 | `--provider claude-code --model claude-opus-5-5 --reasoning-level high` |
| Reviewer | Fable 5.2 | `--provider claude-code --model claude-fable-5-2 --reasoning-level medium` |
| Reviewer | Astra 6.2 | `--provider codex --model gpt-6.2-astra --reasoning-level high` |
| Reviewer, ML and optimisation | Gemini 4 Carbon | `--provider acp-antigravity --model gemini-4-carbon --reasoning-level high` |

- Quota, scarcest first: Fable, Opus, Astra, Carbon, Hydrogen, Neon. Volume goes to the workers.
- Use no other model or reasoning level. Spawn only workers to build.
- Brief threads to load the `swe` skill: `bb skill show "$(bb skill list --json | jq -r '.skills[] | select(.name=="swe").id')" --path skills/swe/SKILL.md`.
- Spawn every thread with `--parent-self --parent-notifications stuck --lifecycle-owner-thread "$BB_THREAD_ID"`, and brief it to send its result with one `bb thread tell` when done.[^relay]
- Worker fallback: when the well-defined worker is unavailable, the open-ended worker takes its tasks. Put "fallback" in the thread title and the brief.
- Spawn a model only on a machine where `bb provider models <provider> --machine <machine>` lists it; it reaches boxes through bb-box tools.
- If no machine lists a model, or it is out of quota, tell the owner; do not substitute, except the worker fallback.

## Orchestration

An orchestrator does it itself if the brief would take longer than the change, or it is under about 50 lines in files it has read. Otherwise it delegates. If a short brief can settle the design and a check the worker can run, the task goes to the well-defined worker.[^study] If not, it goes to the open-ended worker, which settles the design, splits the build into well-defined tasks for well-defined workers, and hands back one change for review. The ML and optimisation worker decides the design of its work.

When it spawns its first thread, an orchestrator, or an open-ended worker that splits the build, creates a `bb automation`, every 2 hours, that re-prompts its own thread (`--target-thread`) to check each thread it spawned: unstick a stuck one, archive one whose work is done. A thread waiting for quota stays. Delete the automation when the work ends.

## QA

Spawn the QA model to use what was built the way its users do, on a bb-box box of the target OS (see the `bb-box` skill). It outranks unit tests.

## Review

Review every change with two different fresh reviewers, picked at random from those available. ML and optimisation work always gets its own reviewer plus one other; if its own reviewer is unavailable, tell the owner. Give them the change, not the thread's history.

Reviewers, and whoever acts on their findings, load `REVIEW.md`: `bb skill show "$(bb skill list --json | jq -r '.skills[] | select(.name=="model-selection").id')" --path REVIEW.md`.

[^study]: Token spend study, 1 to 10 Dec 2026. A blind rater judged 19 of 29 Neon worker briefs well-defined. Giving those to Hydrogen would have saved about $1,500 to $2,500.
[^relay]: Token spend study, 1 to 10 Dec 2026. 76% of orchestrator and main-session spend was not started by the owner: messages from parents and children, and automation and completion notices.
