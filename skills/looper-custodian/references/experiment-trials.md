# Phase D — experiment trials

How `apply` runs a ticked `E-<n>`: the sort, the decision rule fixed before
launch, the trial itself, the record, and what `--dry-run` and `undo` do with
it. `references/phase-d-apply.md` step 8 is the pointer site. Consult this
file only when an `apply` has a ticked `E-<n>`.

## When the trials run

Last. Every other ticked box is resolved first, and step 6's summary comment
is posted, so a trial never starts while a memory or agent edit is half done.

The trials need a clean tree: `git status --porcelain` prints nothing. Check
it after steps 3–4 and before step 6 posts its comment, so the stop line
below can end that comment, and again before every launch (`## One trial`).
Each trial branches off the default branch in this checkout, and an uncommitted
edit rides along into it, where the trial's waves can commit it. A `D-turncoat`
edit is the usual cause. When the tree is dirty, launch nothing, log it, and
stop. Re-running `apply #<issue>` after the human commits them is the resume
path. Every non-E item is then a no-op, and the trials launch. Custodian
never commits or stashes the edits itself.

The stop must be impossible to miss. The terminal summary and step 6's issue
comment each END with this line, bold, on its own, with every dirty file
named and nothing after it:

```text
**Experiments not started: working tree dirty (<file>, <file>). Commit, then re-run `/looper-custodian apply #<issue>`.**
```

Never fold it into a paragraph or a table row, and never replace the file
list with a count. `--dry-run` ends with the same line when the tree is dirty
before the apply, or when a ticked `D-turncoat` would leave a tracked edit
behind. In that second case the files it names are the turncoat targets.

## Sort each ticked `E-<n>`

In this order:

1. **Already recorded** (`bash scripts/custodian-experiments.sh list --issue <issue>` shows it): skip it and link the existing result. This is the E step's idempotence.
2. **Answerable by a lookup**: when the `validate-by` is a `history` query or a guardrail replay, the orchestrator runs it, writes the report and records it. No trial. Running a loop for a lookup is the redundancy issue #94's pre-flight caught five times.
3. **Everything else** runs as one trial.

## Fix the decision rule before launch

The rule says what result means adopt and what means reject. Any other
result is inconclusive. It is read verbatim from the ticked box's `rule:` line, which Phase E writes
(`references/report-issue.md` `## Checkbox shape`) and the human may edit
before ticking. It is never derived at launch. A box with no `rule:` line
does not launch. It is
reported `skipped: no decision rule` and stays waiting, and `--dry-run` says
so. That way `--dry-run` and the real `apply` read the same text, and consent
covers the rule that runs. The rule becomes the exit criterion of the trial's
goal contract, so `run-state.json` holds it before wave 1. It is not revised
after launch. A result it did not foresee is inconclusive.

The orchestrator applies the rule to its own rerun of the trial's scorer. The
agent that ran the trial does not grade it. `the-council-of-wells` is not the
judge: decision 34 in `docs/decisions/looper-custodian.md` says why.

## One trial

Trials run one at a time. `loop-de-looper` runs in this session as its
orchestrator, and its state is keyed to the branch this checkout has checked
out, so two at once would share one HEAD. While the trials run, this session
owns the checkout.

1. Check the tree again. If it is dirty, launch nothing and end the terminal summary and the conclusions comment with: ``**Experiments not finished: <E-n>, <E-n>. Working tree dirty (<file>, <file>). Commit, then re-run `/looper-custodian apply #<issue>`.**``
2. Probe the usage window with `scripts/usage-window-probe.sh` before each launch, at the threshold `references/usage-window-gates.md` sets. At or above it, launch no more trials. The rest wait for a re-run of `apply`.
3. Note the starting branch. Run `git switch -c custodian-trial/<issue>-E-<n> <default>` plainly, never behind `2>/dev/null ||`, then assert that `git branch --show-current` prints that name before the first state write. A swallowed switch once keyed a whole run's state to `main`. If the branch already exists with a `run-state.json` and no record, switch to it and run `/loop-de-looper resume` there instead.
4. Run `loop-de-looper`. The goal is the item's text, its `validate-by` and the decision rule. Every wave brief carries the rules in `## What every wave brief carries`. At Step 1, set `read_only: true` on each queue entry whose deliverable is a result rather than a file, and put a line in that wave's brief telling `the-looper` to write `"read_only": true` into its `_declared` journal line (`skills/loop-de-looper/references/state-schemas.md`). `loop-state-audit.sh` accepts a skipped commit only when both carry it. A flag the journal lacks drifts as declared late. The audit reads only the last `_declared` line, so every retry, re-dispatch and resume brief for that wave carries the line too.
5. When the run hands back, run its scorer again, run `git status` in every repo the trial touched, and run `ls -t` on the agent-memory dirs of the agents it dispatched. If this checkout is dirty, stay on the trial branch and stop with step 1's line, so the edit never rides into the next trial. Otherwise switch back to the starting branch and assert it.

A trial that pauses or halts for context pressure ends the E step unrecorded.
Its branch and `run-state.json` let the next `apply` resume it. A trial that
STOPs (a nonbeliever STOP, a scope refusal, a spent budget rail) is a result,
recorded `inconclusive` with the reason, so a re-run does not relaunch it.

## What every wave brief carries

Each line is a snag a past experiment run hit:

- Work under `local/custodian/experiments/<issue>-work/E-<n>/`. Keep eval inputs in a directory that holds nothing else, and grep the prompts for `plant|key|answer` before dispatch.
- Before any git command in a scratch dir, assert that `git rev-parse --show-toplevel` prints that dir. A denied `git init` makes `git -C` act on this repo.
- Write no memory. Lessons go in the hand-back for `looper-learn`.
- Subagents return text, never a report file, which the harness refuses. Builders and judges end with a fixed `RESULT:` or `VERDICT:` line that the scorer reads.
- Before a replayed crew pass, grep each reviewer's memory for the finding being replayed. A reviewer that already holds it cannot be tested on it.
- `the-looper` builds the eval: corpus, plants and scorer. The orchestrator dispatches any reviewer or builder fan-out, at most 20 per message counting agents already running, because `the-looper` has no Agent tool. A wave the orchestrator runs entirely itself, with no `the-looper` dispatch, still gets a journal, which the orchestrator writes (`skills/loop-de-looper/references/state-schemas.md` `## wave-N.jsonl line shapes`). #126's waves 3 and 4 had none, and their run read as drift until it was backfilled.

## Record and report

- Verdict tokens: adopt is `follow-up`, because the change waits in a PR or in a named follow-up, and `status` makes it `adopted` once it merges. Reject is `rejected`, and anything else is `inconclusive`.
- The orchestrator writes `local/custodian/experiments/<issue>-E-<n>.md`, posts it as a comment on the issue, then runs `bash scripts/custodian-experiments.sh record` with that comment's URL. That way the comment and record exist as soon as each trial lands, even if a later one dies.
- After the last trial, or when a usage-window or pause stop ends the E step early, post one conclusions comment with one row per ticked `E-<n>`: its verdict (adopt, reject, inconclusive, waiting or skipped), one line of evidence, a link to its comment, and its PR number if it opened one. The comment is public, so it follows the sanitization rules in `references/report-issue.md`, the same as the body. When any `E-<n>` is still waiting, the comment ends with the same kind of bold line as a dirty tree, naming them: ``**Experiments not finished: <E-n>, <E-n>. Re-run `/looper-custodian apply #<issue>`.**`` A dirty-tree stop before the first launch posts no conclusions comment, so the "not started" line on step 6's comment stays last. A dirty-tree stop after a trial posts the conclusions comment, ending with step 1's "not finished" line.

## `--dry-run` and `undo`

`--dry-run` prints, for each ticked `E-<n>`, its route (recorded, lookup or
trial), the trial branch, the goal, the decision rule as the box states it
(or that it has none and will not launch), and whether the tree is clean
enough to launch. It creates no branch and launches, records and posts
nothing.

The E step writes nothing step 2 snapshots. Its records, reports and work
dirs are records of work, not edits. So an `apply` whose only remaining work
is the E step takes no snapshot, and `undo` still targets the last `apply`
that edited something. `undo` leaves every trial artifact alone: branches,
commits, PRs, work dirs, records, reports and issue comments. A trial's
change is reversed by closing its PR. Deleting its branch is the human's
call. Neither `apply` nor `undo` does either.
