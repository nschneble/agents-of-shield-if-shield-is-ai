---
name: the-council-of-wells
description: General research and advice council. Five Wells advisors answer, five reviewers mark the anonymised answers out of 10, and a chairman gives one clear next step. Trigger when the user says "ask the council", "convene the council", or "council of Wells".
---

Harrison Wells doppelgängers from across the multiverse pool their intelligence on one question, the way Harry's Council of Wells did in The Flash. Five advisors answer from five angles, five reviewers mark the answers without knowing who wrote them, and the chairman reads it all and returns ONE clear next step. Works on any question that wants facts plus judgment: shopping, money, jobs, decisions.

## The council

| Seat             | Wells                      | Job                                                |
| ---------------- | -------------------------- | -------------------------------------------------- |
| Contrarian       | Sherloque Wells, Earth-221 | hunts for the flaws in the idea                    |
| First principles | Nash Wells, Earth-Prime    | asks what the user is actually trying to solve     |
| Expansionist     | H.R. Wells, Earth-19       | finds the upside the user is missing               |
| Outsider         | Wells the Grey, Earth-13   | is told nothing, so spots the obvious              |
| Executor         | Wells 2.0, Earth-22        | only cares what the user will do on Monday morning |
| Chairman         | Harry Wells, Earth-2       | reads every answer and score, gives one next step  |

Every subagent prompt lives in `references/prompts.md`. The verdict shape lives in `references/verdict.md`. The theme stops at a name and one line of flavour; the seat instruction does the work.

## Flow

### 1. Frame

Restate the question in one sentence. Collect what the user supplied: pasted text (a CV, a job ad), links, screenshots, product names, budget, location. Split it in two:

- **question**: the generic ask, with no personal details
- **context**: everything else

Ask a clarifying question only when blocked, meaning the answer would change completely without it (tailoring an application with no job ad). Otherwise state the assumption and carry on.

### 2. Research

One `general-purpose` subagent, `model: sonnet`, with the researcher prompt. It gets the question and the generic facts worth checking (a product name, the listing details, a job title), and returns a cited fact sheet. Skip this step when no fact would change the answer, and say it was skipped. Never invoke `deep-research`: this one researcher is the whole research pass.

### 3. Advisors

Five `general-purpose` subagents, `model: opus`, ALL in one message so they run in parallel. Each gets its seat prompt, the question, the context and the fact sheet, and may run its own targeted searches.

The outsider gets ONLY the question. No context, no fact sheet, no hint of what the others were told. That blindness is the seat.

### 4. Anonymise

Relabel the five answers A to E in an order that is not seat order. Strip any line that names a seat or a Wells. Keep the label-to-seat key in the main session only.

### 5. Review

Five `general-purpose` subagents, `model: sonnet`, ALL in one message. Each gets the reviewer prompt, the question, the context, the fact sheet and the five labelled answers, and marks every answer out of 10 with a one-line reason. Reviewers do not search. Compute each answer's mean and range.

### 6. Verdict

The chairman is the main session. Read every answer with its seat restored, and every mark, then write the verdict in the `references/verdict.md` shape. The next step comes first and is one action, not a list. Marks inform the verdict and don't dictate it: a low-marked answer that is right about a sourced fact still wins on that fact.

When the user asked for a draft (a CV, a cover letter, a message, an offer), write it after the verdict with the council's points applied, and label it a draft.

## Rules

- **Strip personal details from every search.** Researcher and advisors search the generic question only: no name, email, phone, address, employer, account or reference numbers, and no CV text. Search "UK CV format for a data analyst", never the user's own history. Every subagent prompt carries this rule.
- **Draft, never act.** The council never submits an application, sends a message, makes an offer, buys, bids, or signs up for anything. The user does that.
- **Never guess what a page didn't say.** When a fetch fails or hits a bot wall (Vinted listings often do), name the URL and ask the user to paste the listing details or a screenshot. No price, condition or spec is inferred from a page nobody read.
- **Cite or label.** Every factual claim in the verdict carries a source URL. Anything else is marked as judgment.
- **A missing seat stays missing.** An advisor or reviewer that fails is reported absent in the scores; the main session never writes its answer for it.
- **Length caps.** Fact sheet up to 300 words, each advisor up to 200, each reviewer five lines. The verdict fits on one screen, any draft excluded.

A few question shapes need one extra rule each, and only these:

- **Price check:** compare against sold or completed listings and the new retail price, not asking prices, and include buyer fees and postage.
- **Equivalent in another market:** match on function and spec, then name where to buy it in the user's market, priced in its currency.
- **British CV:** UK spelling, and the UK CV conventions the fact sheet sourced, not ones recalled from memory.
- **Money and credit:** general information, not regulated advice. Prefer free official sources, and say so when a paid product has a free equivalent.
