# Default PR body template

Fallback when the target repo has no `.github/PULL_REQUEST_TEMPLATE.md` and
recently merged PRs show no clear house style. Step 3 in SKILL.md.

Keep it lean. `templates/pr-guidelines.md` governs brevity + voice. Copy
the fenced block + keep the surrounding Step 3 rules.

## Step 3: Create draft PR (only if no existing)

```markdown
[Bugfix|Feature|Chore]: Short title (at most 50 chars)

Why this change, in one sentence of at most 72 chars.

**Changed:**

- Substantive change 1 (file or area)
- Substantive change 2
```

Leave out `## Additional notes` unless it clears the bar in
`templates/pr-guidelines.md`.
