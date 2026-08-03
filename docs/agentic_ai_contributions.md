# Agentic AI — Contribution Split (2 Members)

The agentic AI subsystem is divided along one clean seam:

> **One member owns how the agent *thinks*. The other owns what the agent can *see* and how its decisions *reach the user*.**

This keeps both contributions genuinely "agentic," keeps the workload balanced, and gives each member a self-contained part they can build and defend independently.

---

## The agent — what it is, how many, how it's called

**What it is.** BillSense has **one autonomous AI agent** — an LLM-powered "financial guardian." It is given a goal (help the user avoid surprise charges and wasted money) and a set of data tools, and it **decides for itself** which data to inspect and what, if anything, is worth alerting the user about. It works in a **reason → act → observe** loop: think about what it needs to know, call a tool to find out, read the result, and repeat until it has enough evidence to decide.

**How many.** Just **one agent design**. It runs **once per user** — so in a cycle there are many independent runs of the same agent, one per user, each isolated to that user's data. Each run is bounded: at most **8 reasoning steps** and at most **3 notifications**, so it can never spiral or spam.

> Note: the fast, **rule-based instant notification layer** is *not* an agent — it does no reasoning and uses no LLM. It's separate automation that reacts to single billing events. The one true agent is the deliberative reasoning agent described above. (This distinction matters in the viva — don't call the instant layer an "agent.")

**How it's called (three ways):**
1. **Automatically on a schedule — every 6 hours.** This is the main production path: the system wakes the agent for every user, one after another. No user action needed.
2. **On-demand for a single user.** A manual trigger used for testing and demos — runs the agent for one chosen user and returns the full reasoning trace (every thought, tool call, and result).
3. **On-demand for all users.** A manual version of the scheduled run, used to test the whole cycle without waiting 6 hours.

**What it can "see" while reasoning.** The agent reasons using **8 trusted data tools** (built by Member B). It can only learn about the user through these tools, which is what keeps it grounded in real facts. Full list below.

---

## The agentic tools — full details (8 tools)

These are the **8 functions the agent is allowed to call** while reasoning. Each one runs a safe, read-only lookup over the user's data and hands back a plain result the agent can act on. They are **deterministic** (same input → same output — no AI inside them) and they **never crash** (any problem comes back as a normal result, not a failure). The agent never touches the database directly; it can only ask through these 8 tools.

| # | Tool | What it answers | Inputs (with defaults) |
|---|---|---|---|
| 1 | **get_upcoming_renewals** | Which subscriptions renew within the next few days? | `days_ahead` = 7 |
| 2 | **get_payment_failures** | Which payments failed recently, and how long ago? | `days_back` = 7 |
| 3 | **get_engagement_signal** | Is the user actually using a given service? Returns *active* (<30 days), *dormant* (30–90), or *abandoned* (>90) since their last real use. | `service_name` (required) |
| 4 | **calculate_yearly_projection** | Total monthly and yearly spend, a per-service breakdown, the user's spending limit, and whether that limit is exceeded. | *(none)* |
| 5 | **get_spending_trend** | Is spending going up, down, or flat, and by what percentage? | `months` = 3 |
| 6 | **detect_forgotten_subscriptions** | Which subscriptions is the user still paying for but no longer using (dormant **and** still charging money)? | `dormant_days` = 60, `min_wasted` = 10 |
| 7 | **get_notification_history** | What alerts has the user already been sent? (so the agent never repeats one) | `days_back` = 30 |
| 8 | **get_trial_endings** | Which free trials are about to convert into paid charges? | `days_ahead` = 5 |

**How the agent "calls" them.** During its reason → act → observe loop, the agent picks **one tool at a time** by name, optionally choosing the inputs (e.g. "look 14 days ahead instead of 7"). The tool runs, returns its result, and the agent reads it before deciding its next step. A typical run uses about **3–6 tool calls**. The system prompt tells the agent to **always call `get_notification_history` first** so it can avoid duplicate alerts, and to call `calculate_yearly_projection` when checking the spending limit.

**Why 8 and not one big query.** Splitting the data access into small, single-purpose tools is what makes the system *agentic*: the agent chooses *which* questions to ask based on what it finds, rather than being handed everything at once. It also keeps each tool simple, testable, and safe.

---

## Member A — Agent Reasoning ("the brain")

**Owns how the agent thinks and how we prove it thinks well.**

Responsibilities:
- Design the **reasoning loop** — the step-by-step "think → act → observe → repeat" cycle the agent follows to investigate a user's finances before deciding anything.
- Integrate and configure the **large language model** that powers the agent.
- Write and tune the **system prompt** — the agent's job description and rules of behaviour (urgency levels, "check history first," "stay silent when nothing matters," the strict output format).
- Enforce **safety guardrails** on the agent's output — validating it, removing duplicates, capping the number of alerts, and rejecting anything malformed so the model can't produce noise or invent alerts.
- Handle **reliability** — retries, rate-limit backoff, and reasoning-budget limits so a run always finishes cleanly.
- Run the **agent evaluation** — measuring notification accuracy (did it alert on the right things, and avoid false alarms) and analysing the reasoning traces.

**Research angle to claim:** *Can a language-model agent reason reliably and safely over personal-finance data?* — the reasoning design, prompt engineering, anti-hallucination guardrails, and the quality evaluation.

---

## Member B — Grounding & Delivery ("the hands and voice")

**Owns what the agent is allowed to see, the two-tier notification design, and how an alert actually reaches the user.**

Responsibilities:
- Build the **grounding layer** — the set of trusted data lookups the agent uses to inspect the user's subscriptions, payments, renewals, engagement, and spending. This is what keeps the agent tied to real facts instead of guessing.
- Design the **two-tier notification architecture** — a fast, rule-based **instant layer** for single billing events (e.g. a payment just failed) working alongside the **smart agent** for pattern-based insights, with clear rules so the two never send duplicate alerts.
- Implement **notification delivery** — saving each alert and pushing it to the user's device, including handling missing/expired devices and suppressing repeats within a time window.
- Build the **user-facing receipt** — the in-app alert banner and the alerts list where notifications appear and can be acted on.
- Maintain the **supporting services** — user lookups and the audit trail that records what was sent.

**Research angle to claim:** *How do you ground a language model in real user data, and architect reactive + deliberative notifications without duplication?* — the trusted data layer, the two-tier separation, deduplication strategy, and delivery.

---

## The interface between the two members

They only need to agree on **two contracts**, then they can work in parallel without touching each other's work:

1. **Data lookups → a fixed result shape.** Member B guarantees each lookup returns clean, predictable data; Member A consumes it.
2. **A notification → a fixed format** (service, title, body, priority, type, reasoning). Member A produces it; Member B delivers it.

---

## Shared understanding (both should know)

- **The event vocabulary** — the shared naming for billing-event types (payment failure, renewal, trial ending, etc.). Member A's rules and Member B's instant layer both rely on it, so both must understand it.
- **Deduplication** — Member A avoids duplicates *within a single agent run*; Member B avoids duplicates *across runs and across the two tiers*. Each should be able to explain their half.

---

## One-line summary

- **Member A** builds the **reasoning agent** — the decision-making brain and the proof it decides well.
- **Member B** builds the **grounding and delivery system** — the trusted data the agent reasons over, the two-tier design, and the path that gets each alert onto the user's phone.
