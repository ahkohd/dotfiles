# Review rules

## Blocking means reachable

- A finding blocks only if a user or operator would plausibly hit it in ordinary use. Everything else is a follow-up.[^study]
- Give the steps that hit it for every blocking finding. A finding without steps is a follow-up.
- A reachable attack or data loss also blocks. Give the steps.[^security]

## Rounds

- Start a new round only for blocking findings. Keep follow-ups out of the fix brief.[^study]
- File follow-ups as issues, or list them in your report.
- A change gets at most 3 review rounds. If round 3 still has blocking findings, start no fourth. The orchestrator chooses one: the builder fixes them and the orchestrator checks the fix against the steps, with no new review round; it accepts them as follow-ups; or it tells its parent. It records which and why.[^rounds]

[^study]: Token spend study, 1 to 10 Dec 2026. Astra 6.2 marked 77% of its findings blocking, and a blind rater judged 8% of those reachable. 16 of the 28 rounds it helped cause rested on theoretical findings.
[^security]: On 10 Dec every blocking finding on the bb-box pins workflow was a proven attack, not ordinary use.
[^rounds]: Token spend study, 7 to 13 Dec 2026. Repeat rounds took 16% to 43% of review spend, and one change went through 17 rounds.
