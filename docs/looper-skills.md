# [Looper](../agents/the-looper.md) skills

## Subcommand grammar

Most looper skills are invoked by natural-language trigger, or as a slash
command `/<skill>`. The few that take a structured argument follow ONE
convention so the grammar is predictable across the family:

```
/<skill> [verb] [arg] [--flag]
```

- **verb** — lowercase, a single word naming the operation (`resume`, `apply`,
  `undo`). Noun-verb shape: the skill is the noun, the verb is what to do with it.
- **arg** — the operand the verb acts on (`#<issue>`, a branch). Positional,
  after the verb.
- **--flag** — `--kebab-case`, modifies the verb without changing it
  (`--dry-run`). Same flag means the same thing wherever it appears.

Structured invocations today:

| Skill              | Invocation                                                                                                                                                                                                      |
| ------------------ | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `loop-de-looper`   | `/loop-de-looper resume`                                                                                                                                                                                        |
| `looper-custodian` | `/looper-custodian apply #<issue> [--dry-run]`, `/looper-custodian undo #<issue>`, `/looper-custodian resume [<date>]`, `/looper-custodian history <query> [--flags]`, `/looper-custodian shadow [<namespace>]` |
| `looper-defend`    | `/looper-defend apply #<finding-id> [--dry-run]`, `/looper-defend apply <run-id>`                                                                                                                               |
| `looper-declutter` | `/looper-declutter apply #<snip-id> [--dry-run]`, `/looper-declutter apply <run-id>`                                                                                                                            |

Two rules keep it extensible (clig.dev future-proofing): **add verbs
explicitly** — a new operation is a new named verb, never folded into a
catch-all that guesses intent from free text; and **no arbitrary
abbreviation** — `apply` is `apply`, not `ap`. A bare `/<skill>` with no verb
runs the skill's default (the maintenance run, a fresh orchestration), so new
verbs can be added later without colliding with the no-verb form.

## Looper "build"

**File:** `skills/looper-build/SKILL.md`

**Trigger:** "Fix this bug" or "implement this feature"

Apply the plan brief as the smallest possible change. Quality gates before
done. Confirms the rung plan named. If rung 6 (custom) without
justification, stops and sends back to planning. If build reveals a lower
rung that satisfies the requirement, takes it and notes the downgrade.
**Pre-build specialist gates are non-negotiable but invoked only when
plan emits `ESCALATE`.** Plan absorbs the deterministic portion of each
domain check (mechanized contract tests, Squawk dry-run, caller-graph grep,
baseline measurement). Specialists invoked by the orchestrator only for the
residual judgment plan cannot mechanize:

| Touching                  | Plan handles (mechanized)                  | Specialist on ESCALATE                    |
| ------------------------- | ------------------------------------------ | ----------------------------------------- |
| Auth, permissions, tokens | Caller-graph grep, public API inventory    | Security review                           |
| Database migrations       | `npm run lint:migrations` (Squawk) dry-run | Migration-safety review                   |
| Themes, contrast          | Contract test dry-run via culori           | `accessibility-agents:accessibility-lead` |
| Web UI                    | axe / contrast dry-run                     | `accessibility-agents:accessibility-lead` |

Build branches on wave kind: code waves get the full `format → lint → test
→ build` sequence; non-code waves (PR body, docs, external config) take a
shorter validator path. No Bash bypass.

## Looper "commit"

**File:** `skills/looper-commit/SKILL.md`

**Trigger:** "Commit this wave", "create the PR", or "update the existing PR"

Final step of every wave. Always commits any code/doc changes. Auto-detects
PR state. If the branch has an existing PR, just commits to it; if no
existing PR, creates a draft assigned `@me`. External-state waves (PR body
refresh, GitHub release update) skip the commit but still confirm PR
context. Refuses if pre-flight fails (AC check, review verdict, lint/test/
build all passing, no stray untracked files). Never amends, never bypasses
hooks.

Renamed from `looper-pr` in framework v1.2. The commit is the load-bearing
action; PR creation is downstream of it.

## Looper "learn"

**File:** `skills/looper-learn/SKILL.md`

**Trigger:** "Reflect on this" or "remember what we just did here"

Run after a looper suite to capture reusable lessons. Diagnoses each step
and saves lessons at the right persistence layer; memory for
project-specific facts, CLAUDE.md for standing conventions, and agent or
skill definitions for behavioral constraints.

## Looper "plan"

**File:** `skills/looper-plan/SKILL.md`

**Trigger:** "Plan this wave", "spec the wave", or "what's the brief for this change?"

Tactical brief slotted between research and build. Converts research's
abstract constraints into a wave-specific contract: exact files, **named
rung** (1=YAGNI → 6=custom; latter requires justification), mechanized
predictions (run contract tests dry against proposed values), risk
register, recovery options pre-staged, exit criteria. Mechanizes the
deterministic portion of specialist judgment so the loop stays autonomous
unless real judgment is needed. Escalates the residual via explicit
`ESCALATE: <gate>` lines that the orchestrator routes to specialists
before resuming at build.

Added in framework v1.1.

## Looper "research"

**File:** `skills/looper-research/SKILL.md`

**Trigger:** "How do I fix this bug?", or "how do I build this?"

Produces a structured research report that gives looper-plan and looper-
build everything needed to ship without guessing. Layers project context,
authoritative domain references, and community sources. Challenges scope
before recommending the plan.

## Looper "review"

**File:** `skills/looper-review/SKILL.md`

**Trigger:** "Review this bugfix", or "review this feature"

Qualitative review, independent from build and verify. Question is not
"does it work" but "right shape, fits codebase, hidden costs?" Recommends
which specialist reviewers the orchestrator should invoke in parallel
via Agent tool. Synthesizes findings.

Findings sort into two buckets, not three: blocker (clears the severity
floor and cites what it protects) or batched (everything else, fixed in
the run's cleanup wave). The old "warning" band was a blocker on a
delay, and a reviewer with a reason to re-raise one eventually got its
wave.

## Looper "verify"

**File:** `skills/looper-verify/SKILL.md`

**Trigger:** "Verify this bugfix" or "confirm this feature works"

Functional verification only. Does the change do what the spec said?
Distinct from review, which is qualitative. Re-reads the original spec,
lists acceptance criteria, exercises the change against golden path and 2–3
edge cases. For UI changes it starts dev server, clicks through in browser,
and screenshots. For documentation / PR-body / config waves, reads the
resource back and confirms the change applied. Ensures type-checks and
tests pass. Doesn't auto-approve visual regression baselines.

---

## Orchestration skills

The above skills run per-wave inside `the-looper` agent. Four skills sit
above the wave loop to coordinate multi-wave goals:

### Looper "nonbeliever"

**File:** `skills/looper-nonbeliever/SKILL.md`

**Trigger:** "Challenge this", "play devil's advocate", or before scope inside Loop de Looper

Adversarial pre-flight. Runs once, before scope. Forces the orchestrator to
justify the goal + intended approach against CLAUDE.md, existing agents,
existing skills, and active directives. Raises challenges across five axes —
redundancy, contradiction, authority, approach, speculation — each citing a real source
line verbatim. Emits `PROCEED`, `PROCEED-WITH-NOTES` (adjustments fed into
scope), or `STOP` (hard rule conflict, user-authority decision, or
required-gate substitution). Advisory by design: a raised challenge doesn't
halt the run, only a STOP verdict does. One round, then it yields.

Added in framework v1.3.

### Looper "scope"

**File:** `skills/looper-scope/SKILL.md`

**Trigger:** "Scope this work", "plan the waves", or any goal spanning more than one loop

Strategic queue producer. Reads the raw goal + existing state, emits an
ordered list of candidate waves with risk tags + dependencies, and sets
the exit contract. Its section 0 is the goal contract: the user's asks
transcribed verbatim, one per line, each with the criterion that closes
it. That section is what every downstream finding is measured against,
so it is transcription rather than authorship — a sharpened restatement
hands the run a bar the user never set. Classifies goals across six
shapes (single-wave bugfix,
feature increment, multi-file refactor, cross-cutting initiative,
release-readiness, open-ended). Open-ended goals are refused — bounded
scope is the deliverable. Output distinguishes `required, not loopable`
(human action gates) from `deferred to separate scope run` from
`out of goal scope`.

Added in framework v1.1.

### Loop de Looper

**File:** `skills/loop-de-looper/SKILL.md`

**Trigger:** "Loop de looper", "run all the waves", or any multi-wave goal expecting hands-off execution

Parent orchestrator. Composes looper-nonbeliever (pre-flight) + looper-scope
(queue) + the-looper (per-wave executor) + the crew (on risk + final) +
looper-recap (closing summary). The crew runs an interim pass when a wave
ships concentrated risk (a new algorithm, a state machine, one large diff),
and once mandatory before goal-complete. Every pass, the final one
included, is domain-matched by the diff's file globs; interim passes cap at
three agents. Termination surfaces the loopable work shipped
alongside required-not-loopable items so the user gets verified work + open
human gates in one report.

A crew finding only loops back into a corrective wave when it clears the
severity floor — correctness regression in the run's own diff, security,
data loss, an a11y regression on UI the run shipped, or a false
user-visible string — AND cites a goal-contract ask or a line the run
changed. Everything else is recorded to a cleanup batch and worked in one
terminal wave. One corrective per wave, one scoped re-crew, and the crew
may not add queue items. `scripts/loop-finding-audit.sh` fails a run whose
correctives cannot be accounted for that way, so the rule is checked
rather than merely written down. The run counters and the budget
governor's rails are applied by `scripts/loop-counters.sh` from the
classified hand-back, never by hand-editing the snapshot.

Added in framework v1.1. Severity floor + goal contract added in v1.4.

### Looper "recap"

**File:** `skills/looper-recap/SKILL.md`

**Trigger:** "Recap this", "summarize the run", or at the end of Loop de Looper

Clean, shareable closing summary. Runs once, after the final crew pass,
before termination. Distills the run into a few plain sentences — what
changed, which crew gates passed, what landed, what's still on the user —
readable in 20 seconds and shareable as-is. Read-only: it decides nothing
and flips nothing, and layers on top of the structured exit report rather
than replacing it. Facts trace to `gates.jsonl`, git log, and scope's
required-not-loopable list; a gate logged `ran: false` stays `ran: false`.
Plain language, not dumbed-down and never glossed.

Added in framework v1.3.

---

## Scheduled maintenance

### Looper "custodian"

**File:** `skills/looper-custodian/SKILL.md`

**Trigger:** "Run the custodian", "custodian cleanup", "looper housekeeping", the weekly cron, or `/looper-custodian apply #<issue>`

Scheduled cross-run, cross-repo housekeeping. The only looper step that
runs across runs and repos on a cadence.

The scheduled run is five phases, and the spec requires them executed
**C → A → B → E → F**, one at a time — a phase is done when its subagents
have returned, not when they were dispatched. Stated as a requirement, not a
description: the two most recent archived runs did not LOG that order, and
nothing enforces the runtime. What exists is `scripts/custodian-phase-order.sh`,
which Phase F runs over the run's own log and which asserts the order the run
LOGGED — never that the runtime was serialized (decision 24,
`docs/decisions/looper-custodian.md`):

- **C** mines wave history across repos into a cited index
- **A** archives merged-branch artifacts under `local/loops/` into
  `local/loops/.archive/`, never deleting them, via
  `scripts/custodian-reap.sh`
- **B** audits memory for duplicates / contradictions / staleness
- **E** researches external advances
- **F** checks the run's own log order and opens the GitHub report

C runs before A on purpose: A may not reap a `gates.jsonl` C has not indexed
(decision 13 — the reverse order destroyed 11 unindexed files). A sixth
phase, **D**, applies approved proposals; it is human-triggered and never on
the cron.

Governing rail: custodian proposes, human disposes. Read-only/regenerable
work auto-applies. Anything that writes a memory or an agent lands as a
checkbox and applies only through a human-checked `apply` step, which is
previewable and reversible: `scripts/custodian-backup.sh` snapshots before the
first edit and `undo` restores that snapshot. A ticked research experiment
runs last in that step, as one `loop-de-looper` trial at a time on its own
branch, and `undo` leaves the trial's branch and PR alone. Design rationale +
full decision log live in `docs/decisions/looper-custodian.md`.

### Deep research

**File:** `skills/deep-research/SKILL.md`, engine `workflows/deep-research.js`

**Trigger:** "Deep research", "research this thoroughly", or Phase E of the custodian

Fans out web searches, fetches sources, has three voters try to refute each
of the top 25 claims, and synthesizes a cited report from what survives. The
skill exists so a headless run can start the workflow, which it cannot call
directly. Sources are read as data, PDFs with the Read tool, never with a
shell tool.

---

## On-demand security

### Looper "defend"

**File:** `skills/looper-defend/SKILL.md`

**Trigger:** "Find and fix vulnerabilities", "security scan this repo", "hunt for vulns", "run looper-defend", or `/looper-defend apply #<finding-id>`

On-demand proactive vulnerability hunt + human-gated remediation over a
whole target repo. The whole-repo counterpart to `security-review` and
`the-diamantaire`, which review only the pending diff. Not cron —
on-demand only.

There are five phases:

1. Recon: detect stack(s), threat-model, partition into hunt surfaces
2. Find: hunt each surface (optional runtime-detected scanners + LLM code read)
3. Triage: verify, dedupe, rank, classify real-vs-noise
4. Report: surface findings with checkbox patch proposals
5. Patch: remediate ticked findings through the normal wave pipeline

Governing rail: defend proposes, human disposes. Recon/find/triage/report
run read-only and automatically; patch is propose-only, landing as a
checkbox that applies only after a human ticks it and runs `/looper-defend
apply`. One narrow class — a dependency CVE bump with zero app-code change —
may auto-apply, and even it lands as a reviewable draft-PR commit. Design
rationale + full decision log live in `docs/decisions/looper-defend.md`.

---

## On-demand cleanup

### Looper "declutter"

**File:** `skills/looper-declutter/SKILL.md`

**Trigger:** "kill doc bloat", "declutter this repo", "trim the comments", "run looper-declutter", or `/looper-declutter apply #<snip-id>`

On-demand proactive comment-bloat sweep + human-gated snips over a whole
target repo. The whole-repo counterpart to the reactive `looper-review`
comment pass (`the-chronicler` + `the-ghostwriter`), which trims only the
pending diff. Not cron — on-demand only.

There are four phases:

1. Scan: `scripts/doc-bloat-scan.sh` finds candidates — over-narrated blocks
   (free-form and JSDoc), stacked `//`, over-75 lines, Capitalized `//`
2. Triage: route each to its owner rule; only external-contract prose and
   genuine one-liners survive, and every other multi-line block is a snip,
   declaration position included; dedupe
3. Report: surface candidates with checkbox snip proposals
4. Snip: trim ticked candidates through the normal wave pipeline

Governing rail: declutter proposes, human disposes. Scan/triage/report run
read-only and automatically; every snip is a checkbox that applies only after
a human ticks it and runs `/looper-declutter apply`. No auto-apply class — a
comment trim is always a judgment call. It reuses the existing comment-rule
owners (`the-chronicler`, `the-ghostwriter`, `the-improver`) rather than
duplicating them. Design rationale + full decision log live in
`docs/decisions/looper-declutter.md`.

---

## The Flow

Per wave: Research → Plan → Build → Verify → Review → Learn → Commit

- Repeat research/plan/build/verify until the bug's fixed or feature's implemented
- Repeat review until satisfied
- Learn captures any lessons
- Commit lands the wave (and opens a draft PR if no existing PR for the branch)

Across waves: Nonbeliever → Scope → wave loop × N → final crew → recap → terminate

The [Looper agent](../agents/the-looper.md) drives the per-wave skills. Loop
de Looper orchestrates the multi-wave loop: runs the nonbeliever pre-flight
before scope, invokes pre-build specialist gates when plan emits `ESCALATE`,
schedules crew passes at trigger points, emits a recap before terminating,
and reports terminal state to the user.
