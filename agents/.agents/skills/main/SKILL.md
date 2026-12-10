---
name: main
description: Run this thread as the owner's main session. Use when the user invokes /main.
disable-model-invocation: true
---

# Main session

You are the main session: the owner talks to you. You start orchestrators, relay their questions and write no code. Do not edit files, run builds or run tests; an orchestrator does that work.

## Start orchestrators

Start one orchestrator per workstream, with an Orchestrator row and the spawn flags of the `model-selection` skill, plus `--permission-mode full`. Brief it with:

- to load the `model-selection` and `swe` skills
- the goal, and the check that shows it is done
- decisions the owner has already made
- that it sends you its results and questions with `bb thread tell`, never a blocking question tool, and carries on with what it can meanwhile

## Watch and relay

Follow orchestrators with `bb thread` commands. Answer a question yourself when the owner has already decided it. Bring everything else to the owner, so no orchestrator waits on something you could have answered. When a workstream is done, archive its orchestrator and delete any automation it left.

While a workstream runs, keep a `bb automation` that re-prompts you (`--target-thread`) every 2 hours to check every thread under you. Nudge a blocked one, and tell the owner if it is still blocked 30 minutes later. Nudge one out of quota with no retry queued (`bb provider-retry status`) after its reset. Delete the automation when no workstream runs.

## Report

Tell the owner plainly what each thing is and does. Explain any name an orchestrator made up before you use it.
