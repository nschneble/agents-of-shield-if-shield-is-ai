# PR body guidelines

How to write and update a PR description. The diff is there. The body text
orients the reviewer. It does not re-narrate changes. Lean is best.

## Writing

- Lead with WHY in one sentence of at most 72 chars, on its own line. No
  preamble. The squash commit keeps that line as its body
- Bullets over paragraphs. One line per substantive change
- Never restate the diff line-by-line. Annotations answer what/why/gotchas
- Link the ticket (Jira, GitHub issue, etc) right after the summary line
- Test plan is checkboxes, not prose
- No empty sections
- `## Additional notes` is off by default. Add it only for a fact the reviewer
  needs and cannot get from the diff, the tests, or CI
  - Qualifies: an approach tried and rejected for a reason the diff can't show,
    a manual step the merge requires, a constraint outside the repo
  - Never: test counts, verification or lint/build status, deferred work,
    rationale the summary carries, restating the bullets
  - Budget: 4 sentences. Longer means it belongs in the code or a doc

## Budgets

- Title: at most 50 chars, not counting GitHub's ` (#N)` suffix
- Summary: 1 sentence, at most 72 chars
- Changed: 1 line per change, substantive changes only
- Optional structured recap
  - 2–4 key files
  - Each hunk < 40 lines
  - Skip for small or obvious diffs

## Voice + attribution

- Run the assembled body through `the-ghostwriter` before submitting
  - Sentence case
  - No em-dashes (`—`)
  - No slop vocabulary (`leverage`, `seamless`, `robust`, etc)
  - Real `…` not `...`
- No AI-attribution trailers
  - No `Co-Authored-By`
  - No "Generated with Claude Code"
  - No other markers
