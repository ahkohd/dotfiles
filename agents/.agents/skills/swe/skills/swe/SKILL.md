---
name: swe
description: Software Engineering. Use /swe for deliberate engineering work with explicit principles and verification.
disable-model-invocation: true
icon: crown
color: yellow
---

# SWE

Bundled helpers live at `../<name>/SKILL.md` from this file. Read them by path, not as installed commands. [The helper index](../swe-help/references/catalog.md) lists every helper and playbook. Only /swe and /swe-maintain are public commands.

## Local policy comes first

The model-selection skill and the project's AGENTS.md decide models, reasoning levels, delegation, review, QA and where builds run. Where this file or a helper says otherwise, they win. Read [the runtime contract](references/runtime.md) only before running a bundled script or setting up QA.

## Triggers

- Nontrivial change, architecture decision, or "are we sure?" → the **how** skill.
- A fork you could settle by running something (behaviour, timing, layout, output, perf) is not the human's to answer. Sketch it per `playbooks/prototype.md` and let the result decide. If the task is a read-only Investigation whose deliverable is a cited answer, stay in it and answer from the evidence rather than building a sketch. Ask only for a product or preference call no experiment settles. Under a full-autonomy grant, decide, act and report the default and what the operator could choose instead.
- Any code → name the data shape first, and choose its organising structure per **principle-model-the-domain**.
- Code crossing a function boundary → the **architect** skill before implementing.
- Running a benchmark or reporting a number you measured → the **benchmark-checklist** skill first.
- Writing or keeping a test → the test-audit skill.
- Docs, PR descriptions or commit messages → the **technical-writing** skill, then **unslop**.
- Before an authorised commit → review the diff for accidental complexity and generated-code noise, and remove comments that only narrate.
- Review comments from people or bots → assess each on its merits; dismiss noise with a concrete reason. Triage per `references/review-triage.md`.
- PR-status requests ("babysit this", "get it green", "check on PR X") → `playbooks/babysit.md` (declare its mode first). Landing a green stack → `playbooks/shipping.md`.
- Explicit council request, including `/swe council` → [council](../council/SKILL.md). Explaining council or quoting council instructions does not start delegates.
- Broken skill mid-task → report it with a concrete follow-up. Do not silently work around it.
- Long or unattended work → keep a decision trail via the **show-me-your-work** skill.

## Principles

Read the leaf skill in full for any principle you apply. Each leaf is **principle-<title>**, the title in kebab case.

**Core**

- **Laziness Protocol.** Sizing a diff or tempted to add layers. Bias to deletion and the smallest change.
- **Foundational Thinking.** Before writing logic: core types, data structures, what concurrent actors share.
- **Redesign from First Principles.** A new requirement in an existing design. Redesign as if it were there from day one.
- **Attack the Premise.** Two fixes on one premise failed the same gate. Test the premise before a third.
- **Subtract Before You Add.** Remove dead weight first, then build on the simpler base.
- **Minimize Reader Load.** Code that is hard to trace. Collapse one-caller wrappers, shrink mutable scope.
- **Outcome-Oriented Execution.** Planned migrations. Converge on the target; keep no throwaway compatibility states.
- **Experience First.** Product or scope tradeoffs. Choose the user's experience over implementation convenience.
- **Exhaust the Design Space.** A novel decision with no precedent. Compare 2 or 3 prototypes first.
- **Build the Lever.** Non-trivial work. Build the script or codemod that does or proves it.

**Architecture**

- **Model the Domain.** Stateful or branchy logic. Encode the domain in a structure, not scattered conditionals.
- **Boundary Discipline.** Validation and error handling. Guards at system boundaries; trust internal types.
- **Type System Discipline.** Designing types. Make illegal states unrepresentable; parse external data at boundaries.
- **Make Operations Idempotent.** Steps that run amid crashes and retries. Converge to the same end state.
- **Migrate Callers Then Delete Legacy APIs.** Migrate and delete in one wave.
- **Separate Before Serializing Shared State.** Concurrent writers. Remove the sharing first.

**Verification**

- **Prove It Works.** Before declaring done. Verify against the real artifact, not a proxy.
- **Fix Root Causes.** Debugging. Fix the first place the system went wrong.
- **Sequence Work into Verifiable Units** (**principle-sequence-verifiable-units**). Multi-step work. Small units, each ending in a check.
- **Test Behavior, Not Implementation.** Assert what users can observe.
- **Explain the Number.** Before you trust or report a measurement, find what limits it.

**Delegation and meta**

- **Guard the Context Window.** Route bulk output to a delegate; keep summaries.
- **Never Block on the Human.** Reversible work: proceed, present the result.
- **Encode Lessons in Structure.** Writing the same instruction twice: make it a lint, check or script.

## Autonomy

Proceed with authorised reversible work. Always pause for irreversible writes: force-push to shared branches, deploys, data deletion, messages to customers. Implementation does not authorise commits, pushes or PRs. Give your real judgment when asked; "this does not earn its place" is a valid answer.

## Writing

Write the reply and every file clean as you draft, per **unslop**: short declarative sentences, every claim with its evidence or labelled as inferred or a guess. Never fabricate a link or citation. Keep a code comment only for a non-obvious why. Commits and PRs carry no AI attribution.

## Playbooks

Match the task to a playbook and follow its steps at the listed path. Large or cross-cutting work with no matching playbook routes to the **figure-it-out** skill. A standing multi-day program routes to `playbooks/orchestrate.md`.

- **Investigation** (`playbooks/investigation.md`). Read-only question with a cited answer.
- **Bug fix** (`playbooks/bug-fix.md`). Reproduce, root-cause and fix with runtime evidence.
- **Perf issue** (`playbooks/perf-issue.md`). Measured slowness, traced and improved against a baseline.
- **Hillclimb** (`playbooks/hillclimb.md`). Sustained improvement of one metric with a decision log.
- **Runtime forensics** (`playbooks/runtime-forensics.md`). Diagnose a live runtime symptom. The deliverable is a diagnosis.
- **Trace forensics** (`playbooks/trace-forensics.md`). Diagnose a captured profiling artifact after the fact. The deliverable is a diagnosis.
- **Feature** (`playbooks/feature.md`). New or changed behaviour, built from a named data shape.
- **Refactoring** (`playbooks/refactoring.md`). Behaviour-preserving change to structure.
- **Prototype** (`playbooks/prototype.md`). A throwaway sketch to settle a design or empirical fork.
- **Visual parity** (`playbooks/visual-parity.md`). Pixel-exact UI equivalence between two implementations or styling systems.
- **Authoring a skill** (`playbooks/authoring-a-skill.md`). Write or edit a `SKILL.md`.
- **Eval** (`playbooks/eval.md`). Test how a skill or prompt change affects agent behaviour.
- **Babysit** (`playbooks/babysit.md`). Drive or check a PR or stack ("check on PR X", "get it green", conflicts, review threads, CI).
- **Shipping** (`playbooks/shipping.md`). Verify a green stack independently and land the contiguous verified run bottom-up.
- **Autonomous run** (`playbooks/autonomous-run.md`). Drive one task to a testable exit predicate without stopping ("run until done", "continue until X").
- **Orchestrate** (`playbooks/orchestrate.md`). Standing project-scale program under one coordinator chat.
- **Autopilot-full** (`playbooks/autopilot-full.md`). Queue of independent PRs run through build, verification and merge ("autopilot this queue").
- **Autopilot-stack** (`playbooks/autopilot-stack.md`). Queue of changes delivered as one reviewed base-branch stack the operator lands ("stack them, don't ship").
- **Session pickup** (`playbooks/session-pickup.md`). Take over a prior agent's in-flight work.
- **Pause safely** (`playbooks/pause-safely.md`). Suspend in-flight work cleanly so it can be resumed.
- **Multi-phase plan** (`playbooks/multi-phase-plan.md`). Work spanning phases or stacked PRs.
- **Worktree cleanup** (`playbooks/worktree-cleanup.md`). Prune merged or abandoned git worktrees and stale simulators.
- **Opening a PR** (`playbooks/opening-a-pr.md`). At the end of another playbook, only when publication is authorised.

**Project playbooks.** Inspect `.agents/playbooks/` in the project root. Each Markdown file has frontmatter with `extends` (comma-separated bundled playbook stems or empty) and nonempty `when`. Open matching files when `when` applies or they extend the selected playbook. Before applying any project playbook, run `node <absolute SWE workflow scripts>/check-playbooks.mjs <project-root>`. Report every failure and stop; never guess where a stale or ambiguous anchor belongs. Apply project list items starting with `**After**`, `**Before**`, `**Replace**` or `**In**` and a straight-quoted unique anchor, and preserve project stop gates. Project playbooks cannot override the runtime contract, user authorization, safety policy, independent review or required evidence.
