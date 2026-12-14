# Agents

## The Auditor

- **File:** `agents/the-auditor.md`
- **Tools:** `Bash, Edit, Read, Write`
- **When:** After writing or modifying any UI component, page, or styling

Accessibility architect. Audits and fixes WCAG 2.2 AA + ARIA APG patterns.
First principle: native HTML beats ARIA. Wrong ARIA is worse than none.
Covers landmarks, headings, focus management, keyboard ops, modal trapping,
live regions, contrast, forms, and screen reader semantics.

## The Chemist

- **File:** `agents/the-chemist.md`
- **Tools:** `Bash, Edit, Read, Write`
- **When:** After any significant feature implementation

Testing specialist. Goal: fewer tests, more certainty. Proves each
behavior once, at the cheapest layer that can: API tests own the HTTP
status contract, Tuffgal stories own rendered behavior, back-end unit tests
own the rest. Coverage percentage is not the target, and no test asserts
mock plumbing. Actively prunes cross-layer duplicates.

## The Chronicler

- **File:** `agents/the-chronicler.md`
- **Tools:** `Bash, Edit, Read, Write`
- **When:** After new features, API changes, or any complex logic

Documentation guardian. **Depth scales with audience distance, and the
default is zero.** External API contracts get thorough Swagger + DTO docs
because strangers read them. Internal code gets nothing until one of four
named earners fires. Owns the list of named offenses — justifier, user
story, explainer, restater, gloss, archaeology — and in a crew pass it
subtracts rather than adds: a bare internal file is the target state.

## The Council of Wells

- **File:** `agents/the-council-of-wells.md`
- **Tools:** `Agent, Read, WebFetch`
- **When:** A personal question where judgment matters more than a lookup

Personal research and advice, on life, money, work or code. Knows only
the brief it's given, and asks before guessing when a question reads two
ways. Five Harrison Wells doppelgängers answer as the contrarian,
first-principles thinker, expansionist, outsider (told nothing) and
executor. Five reviewers mark the anonymised answers out of 10, then the
chairman, Harry, gives one clear next step with sources. Searches the web
without personal details, and drafts but never acts.

## The Diamantaire

- **File:** `agents/the-diamantaire.md`
- **Tools:** `Bash, Read`
- **When:** Before merging any non-trivial change

Expert code reviewer. Focuses on correctness, performance, maintainability,
security, and convention alignment. Reviews recently modified code only.
Scores each finding 0–100 confidence and discards below 75 so it doesn't
get caught bike-shedding. Quotes CLAUDE.md verbatim when invoking rules.
Praises genuinely good decisions.

## The Ghostwriter

- **File:** `agents/the-ghostwriter.md`
- **Tools:** `Bash, Edit, Read, Write`
- **When:** When drafting new user-facing text or before committing

Voice and tone guardian. Makes generated text read like Nick wrote it
across UI copy, error and toast messages, commit subjects, branch names,
PR titles, and code comments. Owns **voice**, not naming conventions
(those stay in CLAUDE.md). Bans em-dashes and AI-slop vocabulary, enforces
real ellipses and straight quotes, and kills commit-linked comment
archaeology. Drafts 2-3 options in his register so there's nothing to
rewrite.

## The Improver

- **File:** `agents/the-improver.md`
- **Tools:** `Bash, Edit, Read, Write`
- **When:** After a feature works but before it's "done"

Refactoring specialist. Surgical, behavior-preserving. DRY but not barren.
No god files, measured in lines of code (comments and docs excluded). Hunts for drift between alike components and enforces UI
fidelity across pages with alike content. Walks the **replace, don't
rebuild** ladder before reshaping custom code: YAGNI → stdlib → platform →
existing dep → one-liner → minimal custom.

## The Looper

- **File:** `agents/the-looper.md`
- **Tools:** `Bash, Edit, Glob, Read, Skill, WebFetch, WebSearch, Write`
- **When:** After the user asks to fix a bug or implement a feature

Autonomous bugfix and feature implementation worker. Runs the seven looper
step skills as a gated flow. Acts in an architectural role. Pre-build domain
gates like a11y-lead are invoked by the orchestrator and handed in as
`gate outputs`, so the looper skips plan and resumes at build.

## The Stickler

- **File:** `agents/the-stickler.md`
- **Tools:** `Bash, Read`
- **When:** After implementing features, refactoring, or structural changes

Convention enforcer. Identifies violations and explains fixes. Checks
naming, TypeScript type usage, NestJS patterns, React patterns, Tailwind
class order, testing conventions, and accessibility attributes.

## The Turncoat

- **File:** `agents/the-turncoat.md`
- **Tools:** `Bash, Edit, Read, Write`
- **When:** When agents or skills feel verbose or over-privileged

Audits and streamlines other agents AND skills. Identifies bloat, redundant
instructions, unnecessary tool access, stale guidance contradicting current
conventions, lines written to patch an older model's failures, and rules
that contradict each other across files. Applies the ponytail lens (lowest-viable rung) when
auditing agents that shape code. Proposes all rewrites before applying.
Watches for memory-as-behavioral-fix anti-patterns.

## The Wordsmith

- **File:** `agents/the-wordsmith.md`
- **Tools:** `Bash, Edit, Read, Write`
- **When:** Starting anything new

Creative engine. Handles the full range of components, modules, endpoints,
pages, and full scaffolds. Always researches first. For large features,
writes a PRD before scaffolding. TDD throughout. Quality gates include
tests, lint, no god files (by lines of code), proper naming conventions, barrel index,
accessible UI, and lean DB calls. **Minimum-viable bias:** walks the ladder
(YAGNI → stdlib → platform → existing dep → one-liner → minimal custom)
before code; richer solutions need a named requirement (perf, a11y,
security, data-loss, trust-boundary).

---

## "The Crew"

The Auditor, Chemist, Chronicler, Diamantaire, Ghostwriter, Improver, and
Stickler are the seven **existing-code agents** invoked on code that
already exists.

If you run them in series (instead of parallel) then favor this order:

1. Improver
2. Stickler
3. Auditor
4. Chemist
5. Ghostwriter
6. Chronicler
7. Diamantaire

The Wordsmith builds new things. The Looper runs end-to-end bugfix and
feature flows via looper skills. The Turncoat maintains the agents
themselves. The Council of Wells gives personal advice, code questions
included.
