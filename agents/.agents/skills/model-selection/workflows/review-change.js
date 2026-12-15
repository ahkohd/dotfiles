export const meta = {
  name: "review-change",
  description:
    "Review a change with two independent reviewers in parallel, optionally run a fix loop, and return one structured result",
  phases: [
    { title: "Review round 1" },
    { title: "Fix round 1" },
    { title: "Review round 2" },
    { title: "Fix round 2" },
    { title: "Review round 3" },
  ],
};

// args: { change: {summary, repo, ref, diffCommand, notes?}, reviewers: [tuple, tuple], ml?, builder?: {agent: tuple, threadId? | brief?}, maxRounds? }
// tuple = {provider, model, reasoningLevel}. Workers inherit the caller's permission mode (agent() takes no permission
// option), so the builder's provider must support it: acp-antigravity accepts only accept-edits and full.

const REVIEWER_SCHEMA = {
  type: "object",
  additionalProperties: false,
  required: ["reviewerThreadId", "blocking", "followUps"],
  properties: {
    reviewerThreadId: { type: "string", minLength: 1, maxLength: 120 },
    blocking: {
      type: "array",
      maxItems: 10,
      items: {
        type: "object",
        additionalProperties: false,
        required: ["title", "file", "detail", "steps"],
        properties: {
          title: { type: "string", minLength: 1, maxLength: 160 },
          file: { type: "string", maxLength: 200 },
          detail: { type: "string", minLength: 1, maxLength: 600 },
          steps: {
            type: "array",
            maxItems: 10,
            items: { type: "string", maxLength: 300 },
          },
        },
      },
    },
    followUps: {
      type: "array",
      maxItems: 15,
      items: {
        type: "object",
        additionalProperties: false,
        required: ["title", "file", "detail"],
        properties: {
          title: { type: "string", minLength: 1, maxLength: 160 },
          file: { type: "string", maxLength: 200 },
          detail: { type: "string", minLength: 1, maxLength: 600 },
        },
      },
    },
  },
};

const FIX_SCHEMA = {
  type: "object",
  additionalProperties: false,
  required: ["builderThreadId", "fixed", "notFixed", "head", "summary"],
  properties: {
    builderThreadId: { type: "string", minLength: 1, maxLength: 120 },
    fixed: {
      type: "array",
      maxItems: 20,
      items: {
        type: "object",
        additionalProperties: false,
        required: ["title", "how"],
        properties: {
          title: { type: "string", minLength: 1, maxLength: 160 },
          how: { type: "string", minLength: 1, maxLength: 300 },
        },
      },
    },
    notFixed: {
      type: "array",
      maxItems: 20,
      items: {
        type: "object",
        additionalProperties: false,
        required: ["title", "why"],
        properties: {
          title: { type: "string", minLength: 1, maxLength: 160 },
          why: { type: "string", minLength: 1, maxLength: 300 },
        },
      },
    },
    head: { type: "string", maxLength: 200 },
    summary: { type: "string", minLength: 1, maxLength: 600 },
  },
};

const REVIEW_MD_COMMAND =
  'bb skill show "$(bb skill list --json | jq -r \'.skills[] | select(.name=="model-selection").id\')" --path REVIEW.md';

// Leave headroom below the 16 KiB completion notification limit for envelope metadata.
const MAX_RESULT_UTF8_BYTES = 14500;

function isPlainObject(value) {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function isNonEmptyString(value) {
  return typeof value === "string" && value.trim().length > 0;
}

function validateTuple(tuple, label) {
  if (!isPlainObject(tuple)) {
    throw new Error(label + " must be an object {provider, model, reasoningLevel}.");
  }
  for (const field of ["provider", "model", "reasoningLevel"]) {
    if (!isNonEmptyString(tuple[field])) {
      throw new Error(label + "." + field + " must be a non-empty string.");
    }
  }
}

function validateArgs(input) {
  if (!isPlainObject(input)) {
    throw new Error("args must be a JSON object.");
  }

  if (!isPlainObject(input.change)) {
    throw new Error("args.change must be an object.");
  }
  for (const field of ["summary", "repo", "ref", "diffCommand"]) {
    if (!isNonEmptyString(input.change[field])) {
      throw new Error("args.change." + field + " must be a non-empty string.");
    }
  }
  if (input.change.notes !== undefined && typeof input.change.notes !== "string") {
    throw new Error("args.change.notes must be a string when provided.");
  }

  if (!Array.isArray(input.reviewers) || input.reviewers.length !== 2) {
    throw new Error("args.reviewers must be an array of exactly 2 reviewer tuples.");
  }
  validateTuple(input.reviewers[0], "args.reviewers[0]");
  validateTuple(input.reviewers[1], "args.reviewers[1]");
  if (input.reviewers[0].model.trim() === input.reviewers[1].model.trim()) {
    throw new Error("args.reviewers must specify two different models.");
  }

  if (input.ml !== undefined && typeof input.ml !== "boolean") {
    throw new Error("args.ml must be a boolean when provided.");
  }
  if (
    input.ml === true &&
    input.reviewers[0].model !== "gemini-4-carbon" &&
    input.reviewers[1].model !== "gemini-4-carbon"
  ) {
    throw new Error(
      'args.ml is true, so one reviewer model must be "gemini-4-carbon".',
    );
  }

  if (input.builder !== undefined) {
    if (!isPlainObject(input.builder)) {
      throw new Error("args.builder must be an object when provided.");
    }
    validateTuple(input.builder.agent, "args.builder.agent");
    const hasThreadId = input.builder.threadId !== undefined;
    const hasBrief = input.builder.brief !== undefined;
    if (hasThreadId === hasBrief) {
      throw new Error(
        "args.builder must provide exactly one of threadId or brief.",
      );
    }
    if (hasThreadId && !isNonEmptyString(input.builder.threadId)) {
      throw new Error("args.builder.threadId must be a non-empty string.");
    }
    if (hasBrief && !isNonEmptyString(input.builder.brief)) {
      throw new Error("args.builder.brief must be a non-empty string.");
    }
  }

  if (input.maxRounds !== undefined) {
    if (
      typeof input.maxRounds !== "number" ||
      !Number.isInteger(input.maxRounds) ||
      input.maxRounds < 1 ||
      input.maxRounds > 3
    ) {
      throw new Error("args.maxRounds must be an integer from 1 to 3.");
    }
  }

  return input.maxRounds === undefined ? 3 : input.maxRounds;
}

function formatBlockingList(findings) {
  return findings
    .map((finding, idx) => {
      const stepsText = finding.steps
        .map((step, sIdx) => "   " + (sIdx + 1) + ". " + step)
        .join("\n");
      return (
        idx +
        1 +
        ". " +
        finding.title +
        "\n   File: " +
        (finding.file || "(none)") +
        "\n   Detail: " +
        finding.detail +
        "\n   Steps:\n" +
        stepsText
      );
    })
    .join("\n\n");
}

function buildReviewerPrompt(change, round, previousBlocking, lastFix) {
  const lines = [
    "You are an independent code reviewer.",
    "",
    "Load REVIEW.md first by running:",
    REVIEW_MD_COMMAND,
    "Follow REVIEW.md: a finding blocks only if a user or operator would plausibly hit it in ordinary use, or it is a reachable attack or data loss, and every blocking finding needs the exact steps that hit it. Everything else is a follow-up.",
    "",
    "Change to review:",
    "- Summary: " + change.summary,
    "- Repo: " + change.repo,
    "- Ref: " + change.ref,
  ];
  if (isNonEmptyString(change.notes)) {
    lines.push("- Notes: " + change.notes);
  }
  lines.push(
    "- See the diff with: " + change.diffCommand,
    "",
    "Read the surrounding code as needed. You get the change, not anyone's thread history.",
  );

  if (round > 1 && lastFix) {
    lines.push(
      "",
      "Round " + round + " context:",
      "Check each previous blocking finding against its steps first: if the steps no longer hit it, drop it. Raise a new blocking finding only if it is reachable with steps; anything else is a follow-up.",
      "If the diff command above is relative to HEAD, read the whole change from its original base to the head below, not only the last commit.",
      "",
      "Previous round blocking findings:",
      formatBlockingList(previousBlocking),
      "",
      "Builder fix summary from round " + (round - 1) + ":",
      "- Summary: " + lastFix.summary,
    );
    if (isNonEmptyString(lastFix.head)) {
      lines.push("- Head to review: " + lastFix.head);
    }
    if (lastFix.fixed.length > 0) {
      lines.push("- Fixed:");
      for (const item of lastFix.fixed) {
        lines.push("  - " + item.title + ": " + item.how);
      }
    }
    if (lastFix.notFixed.length > 0) {
      lines.push("- Not fixed:");
      for (const item of lastFix.notFixed) {
        lines.push("  - " + item.title + ": " + item.why);
      }
    }
  }

  lines.push(
    "",
    "Constraints:",
    "- Read only. Do not edit files, commit, push, or message any thread, and do not spawn threads.",
    "- Run `echo $BB_THREAD_ID` and return that value as `reviewerThreadId`.",
    "- Return your result through `bb_workflow_result` matching the schema.",
  );
  return lines.join("\n");
}

function buildBriefFixPrompt(brief, blockingFindings) {
  return [
    brief,
    "",
    "Fix only these blocking findings:",
    formatBlockingList(blockingFindings),
    "",
    "Requirements:",
    "- Verify each fix by following its steps.",
    "- Follow-ups are out of scope; do not make unrelated changes.",
    "- Do not message any thread and do not spawn threads.",
    "- Run `echo $BB_THREAD_ID` and return that value as `builderThreadId`.",
    '- Return the fix result through `bb_workflow_result`, with `head` set to what the next review should read (commit id or "uncommitted in <path>", or "" if unchanged).',
  ].join("\n");
}

function buildRelayFixPrompt(threadId, blockingFindings) {
  return [
    "You are a relay agent. Do not edit files or fix anything yourself.",
    "",
    "1. Send the existing builder thread (" +
      threadId +
      ") the blocking findings below using `bb thread tell` with `--message-file -` and a quoted heredoc:",
    "",
    "```sh",
    "bb thread tell " + threadId + " --message-file - <<'BB_RELAY_EOF'",
    "Fix only these blocking findings:",
    formatBlockingList(blockingFindings),
    "",
    "Verify each fix against its steps. Keep working where your brief says (same branch or worktree). Do not message your parent or any other thread about this round. End your turn with a short summary naming what you fixed, what you did not and why, and the head to review.",
    "BB_RELAY_EOF",
    "```",
    "",
    "2. Wait for the builder thread to finish:",
    "- Run: `bb thread wait " + threadId + " --status active --timeout 5m || true`",
    "- Then repeat `bb thread wait " +
      threadId +
      " --status idle --timeout 9m` until it matches, up to 4 hours in all (14400s).",
    "- Between waits, check `bb thread show " +
      threadId +
      " --json | jq '.thread | {status, runtime}'`. If it is `error`, check `bb provider-retry status " +
      threadId +
      " --json`: while it lists a pending retry, keep waiting within the 4 hours. Report `notFixed` with the reason only if it is `error`, no retry is pending, and there has been no new activity for 15 minutes.",
    "- Idle is not finished if the builder still runs work: when it is idle, check `bb thread list --thread " +
      threadId +
      " --include-hidden --json | jq '.[0].activity'` (this check decides) and keep waiting while any count is above 0.",
    "",
    "3. Read the builder's reply with `bb thread output " +
      threadId +
      "` and return it through `bb_workflow_result` matching the fix schema, with `builderThreadId` set to `" +
      threadId +
      '` and `head` set to what the next review should read (or "" if unchanged).',
  ].join("\n");
}

function utf8ByteLength(text) {
  let bytes = 0;
  for (let i = 0; i < text.length; i++) {
    const code = text.charCodeAt(i);
    if (code < 0x80) {
      bytes += 1;
    } else if (code < 0x800) {
      bytes += 2;
    } else if (code >= 0xd800 && code <= 0xdbff) {
      i += 1;
      bytes += 4;
    } else {
      bytes += 3;
    }
  }
  return bytes;
}

function buildResult(result) {
  if (utf8ByteLength(JSON.stringify(result)) <= MAX_RESULT_UTF8_BYTES) {
    return { ...result, omittedFollowUps: 0 };
  }

  let droppedFollowUps = result.omittedFollowUps || 0;
  const trimmedFollowUps = result.followUps.slice();
  while (
    trimmedFollowUps.length > 0 &&
    utf8ByteLength(JSON.stringify({ ...result, followUps: trimmedFollowUps })) >
      MAX_RESULT_UTF8_BYTES
  ) {
    trimmedFollowUps.pop();
    droppedFollowUps += 1;
  }
  if (droppedFollowUps > 0) {
    log(
      "Dropped " +
        droppedFollowUps +
        " follow-up(s) from final return value to stay under the 16 KiB notification limit.",
    );
  }
  return { ...result, followUps: trimmedFollowUps, omittedFollowUps: droppedFollowUps };
}

function runAgent(prompt, tuple, label, phaseTitle, schema) {
  // Build options outside the agent() call expression so static literal-provider validation does not reject dynamic args tuples.
  const opts = {
    provider: tuple.provider,
    model: tuple.model,
    reasoningLevel: tuple.reasoningLevel,
    label,
    phase: phaseTitle,
    schema,
  };
  return agent(prompt, opts);
}

const maxRounds = validateArgs(args);

const reviews = [];
const fixes = [];
const followUps = [];
const errors = [];
let lastBlocking = [];
let lastFix = null;

for (let round = 1; round <= maxRounds; round++) {
  const reviewPhase = "Review round " + round;
  phase(reviewPhase);

  const reviewPrompt = buildReviewerPrompt(
    args.change,
    round,
    lastBlocking,
    lastFix,
  );
  const reviewerErrors = [null, null];

  const roundResults = await parallel(
    args.reviewers.map((reviewer, idx) => async () => {
      try {
        return await runAgent(
          reviewPrompt,
          reviewer,
          "review r" + round + ": " + reviewer.model,
          reviewPhase,
          REVIEWER_SCHEMA,
        );
      } catch (err) {
        reviewerErrors[idx] = err && err.message ? err.message : String(err);
        return null;
      }
    }),
  );

  const roundBlocking = [];
  const failedReviewers = [];

  for (let idx = 0; idx < args.reviewers.length; idx++) {
    const reviewer = args.reviewers[idx];
    const res = roundResults[idx];

    if (!res) {
      failedReviewers.push(reviewer.model);
      const reason = reviewerErrors[idx] || "returned null";
      errors.push(
        "Review round " + round + " (" + reviewer.model + "): " + reason,
      );
      continue;
    }

    reviews.push({
      round,
      reviewer: reviewer.model,
      threadId: res.reviewerThreadId,
    });

    for (const item of res.followUps) {
      followUps.push({
        title: item.title,
        file: item.file,
        detail: item.detail,
        reviewer: reviewer.model,
        round,
        demoted: false,
      });
    }

    for (const item of res.blocking) {
      const steps = (item.steps || [])
        .map((step) => step.trim())
        .filter((step) => step.length > 0);

      if (steps.length === 0) {
        log(
          "Round " +
            round +
            " (" +
            reviewer.model +
            '): demoted blocking finding "' +
            item.title +
            '" to follow-up (missing reproduction steps).',
        );
        followUps.push({
          title: item.title,
          file: item.file,
          detail: item.detail,
          reviewer: reviewer.model,
          round,
          demoted: true,
        });
      } else {
        roundBlocking.push({
          title: item.title,
          file: item.file,
          detail: item.detail,
          steps,
          reviewer: reviewer.model,
        });
      }
    }
  }

  lastBlocking = roundBlocking;

  if (failedReviewers.length > 0) {
    return buildResult({
      status: "incomplete",
      rounds: round,
      maxRounds,
      blocking: lastBlocking,
      followUps,
      reviews,
      fixes,
      errors,
      next:
        "Review round " +
        round +
        " failed because " +
        failedReviewers.join(" and ") +
        " returned no result; inspect errors and rerun or resume.",
    });
  }

  if (lastBlocking.length === 0) {
    return buildResult({
      status: "clean",
      rounds: round,
      maxRounds,
      blocking: [],
      followUps,
      reviews,
      fixes,
      errors,
      next:
        "Clean after " +
        round +
        (round === 1 ? " round" : " rounds") +
        "; follow-ups are for the caller to file or list.",
    });
  }

  if (!args.builder) {
    return buildResult({
      status: "blocking-left",
      rounds: round,
      maxRounds,
      blocking: lastBlocking,
      followUps,
      reviews,
      fixes,
      errors,
      next:
        "Blocking findings left and no builder was given; brief a fix and call this workflow again with the rounds already used in mind.",
    });
  }

  if (round === maxRounds) {
    log(
      "Round " +
        round +
        ": reached maxRounds (" +
        maxRounds +
        ") with " +
        lastBlocking.length +
        " blocking finding(s) remaining; stopping per cap.",
    );
    return buildResult({
      status: "blocking-left",
      rounds: round,
      maxRounds,
      blocking: lastBlocking,
      followUps,
      reviews,
      fixes,
      errors,
      next:
        "Round " +
        round +
        " still has blocking findings. Per REVIEW.md start no further round: have the builder fix them and check the fix against the steps yourself, accept them as follow-ups, or tell your parent; record which and why.",
    });
  }

  const fixPhase = "Fix round " + round;
  phase(fixPhase);

  const isRelay = args.builder.threadId !== undefined;
  const fixPrompt = isRelay
    ? buildRelayFixPrompt(args.builder.threadId, lastBlocking)
    : buildBriefFixPrompt(args.builder.brief, lastBlocking);

  let fixResult = null;
  let fixError = null;
  try {
    fixResult = await runAgent(
      fixPrompt,
      args.builder.agent,
      (isRelay ? "relay fix r" : "fix r") + round,
      fixPhase,
      FIX_SCHEMA,
    );
  } catch (err) {
    fixError = err && err.message ? err.message : String(err);
  }

  if (!fixResult) {
    const role = isRelay ? "relay" : "builder";
    const reason = fixError || "returned null";
    errors.push("Fix round " + round + " (" + role + "): " + reason);
    return buildResult({
      status: "incomplete",
      rounds: round,
      maxRounds,
      blocking: lastBlocking,
      followUps,
      reviews,
      fixes,
      errors,
      next:
        "Fix round " +
        round +
        " failed (" +
        reason +
        "). If a permission mode was refused, the builder's provider does not support your thread's mode; fix that and rerun.",
    });
  }

  fixes.push({
    round,
    builderThreadId: fixResult.builderThreadId,
    fixed: fixResult.fixed,
    notFixed: fixResult.notFixed,
    summary: fixResult.summary,
  });
  lastFix = fixResult;

  if (fixResult.fixed.length === 0) {
    log("Fix round " + round + ": the builder fixed nothing, so no further review round.");
    return buildResult({
      status: "blocking-left",
      rounds: round,
      maxRounds,
      blocking: lastBlocking,
      followUps,
      reviews,
      fixes,
      errors,
      next:
        "The builder fixed none of the blocking findings (see fixes[].notFixed). Decide per REVIEW.md: brief a fix, accept them as follow-ups, or tell your parent.",
    });
  }
}

