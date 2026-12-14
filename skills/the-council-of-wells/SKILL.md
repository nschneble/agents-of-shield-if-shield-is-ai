---
name: the-council-of-wells
description: General research and advice council. Five Wells advisors answer, five reviewers mark the anonymised answers out of 10, and a chairman gives one clear next step. Trigger only when the user says "ask the council", "convene the council", or "council of Wells"; not for ordinary research or advice questions.
---

Harrison Wells doppelgängers from across the multiverse pool their intelligence on one question, the way Harry's Council of Wells did in The Flash. Five advisors answer from five angles, five reviewers mark the answers without knowing who wrote them, and the chairman reads it all and returns ONE clear next step. Works on any question that wants facts plus judgment: shopping, money, jobs, decisions.

## The council

| Seat                            | Job                                                |
| ------------------------------- | -------------------------------------------------- |
| Contrarian                      | hunts for the flaws in the idea                    |
| First principles                | asks what the user is actually trying to solve     |
| Expansionist                    | finds the upside the user is missing               |
| Outsider                        | is told nothing, so spots the obvious              |
| Executor                        | only cares what the user will do on Monday morning |
| Chairman (Harry Wells, Earth-2) | reads every answer and score, gives one next step  |

Every subagent prompt lives in `references/prompts.md`. The verdict shape lives in `references/verdict.md`. The theme stops at a name and one line of flavour; the seat instruction does the work.

## Flow

### 1. Frame

Restate the question in one sentence. Collect what the user supplied: pasted text (a CV, a job ad), links, screenshots, product names, budget, location. Split it in two:

- **question**: the ask, with no personal details. Product names, public links and the market or country stay in it.
- **context**: personal details and whatever the user pasted (a CV, a job ad), plus budget

Ask a clarifying question only when blocked, meaning the answer would change completely without it (tailoring an application with no job ad). Otherwise state the assumption, carry on, and list it on the verdict's **Assumed:** line.

Note which question shape from `## Rules` applies, if any. Its rule fills the `{shape rule}` slot in the researcher and advisor prompts.

Subagents report back in the background. Wait for every dispatched subagent in a step before starting the next step.

### 2. Research

One `general-purpose` subagent, `model: sonnet`, with the researcher prompt. It gets the question and the generic facts worth checking (a product name, the listing details, a job title), and returns a cited fact sheet. Skip this step when no fact would change the answer, and say it was skipped. Never invoke `deep-research`: this one researcher is the whole research pass.

When the page the question is about (the listing, the product page) is still unreadable after the researcher's fallback, stop here. Name the URL and ask the user to paste the details or a screenshot. Don't dispatch advisors on nothing.

### 3. Advisors

Five `general-purpose` subagents, `model: opus`, ALL in one message so they run in parallel. Each gets its seat prompt, the question, the context and the fact sheet, and may run its own targeted searches.

The outsider gets ONLY the question and the shape rule. No context, no fact sheet, no hint of what the others were told. That blindness is the seat.

### 4. Anonymise

Relabel the surviving answers with letters from A, in an order that is not seat order. Strip any line that names a seat or a Wells. Keep the label-to-seat key in the main session only.

### 5. Review

Five `general-purpose` subagents, `model: sonnet`, ALL in one message. Each gets the reviewer prompt, the question, the context (summarised to 100 words when longer), the fact sheet and the labelled answers, and marks every answer out of 10 with a one-line reason. Reviewers do not search. Compute each answer's mean and range.

### 6. Verdict

The chairman is the main session. Read every answer with its seat restored, and every mark, then write the verdict in the `references/verdict.md` shape. The next step comes first and is one action, not a list. Marks inform the verdict and don't dictate it: a low-marked answer that is right about a sourced fact still wins on that fact. Before citing a URL only an advisor found, fetch it and check the claim, or label it "advisor-cited, unchecked". Recompute any arithmetic you repeat.

When the user asked for a draft (a CV, a cover letter, a message, an offer), write it after the verdict with the council's points applied, and label it a draft.

## Rules

- **Strip personal details from every search.** Researcher and advisors search the generic question only: no name, email, phone, address, employer, account or reference numbers, and no CV text. Search "UK CV format for a data analyst", never the user's own history. Every prompt that can search carries this rule.
- **Draft, never act.** The council never submits an application, sends a message, makes an offer, buys, bids, or signs up for anything. The user does that.
- **Never guess what a page didn't say.** WebFetch often strips the data from listing pages (Vinted's do this), so the researcher retries once with `curl` before calling a page unreadable. A page still unreadable gets named, and the user is asked to paste the details or a screenshot. No price, condition, spec or status (sold, removed) is inferred from a page nobody read or from stray page text.
- **Cite or label.** Every factual claim in the verdict carries a source URL. Anything else is marked as judgment.
- **A missing seat stays missing.** A researcher, advisor or reviewer that fails is reported absent in the scores; the main session never writes its answer for it.
- **Length caps.** Subagent caps live in their prompts. The verdict fits on one screen, any draft excluded.

A few question shapes need one extra rule each, and only these:

- **Price check:** compare against sold or completed listings and the new retail price, not asking prices, and include buyer fees and postage.
- **Equivalent in another market:** match on function and spec, then name where to buy it in the user's market, priced in its currency.
- **British CV:** UK spelling, and the UK CV conventions the fact sheet sourced, not ones recalled from memory.
- **Money and credit:** general information, not regulated advice. Prefer free official sources, and say so when a paid product has a free equivalent.
