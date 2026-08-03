# BillSense — Agentic AI: A-Z Workflow

> How the AI agent works end to end, from the trigger that wakes it to the push
> notification that lands on your phone. Companion to
> [app_workflow_story.md](app_workflow_story.md) (whole system) and
> [panel_defense_prep.md](panel_defense_prep.md) (viva Q&A).
>
> Code: [functions/agent_orchestrator.py](../functions/agent_orchestrator.py),
> [functions/agent_tools.py](../functions/agent_tools.py),
> [functions/main.py](../functions/main.py),
> [functions/notification_sender.py](../functions/notification_sender.py),
> [functions/instant_notifications.py](../functions/instant_notifications.py).

---

## 0. The big picture — two tiers, one goal

BillSense has **two** notification systems. Don't confuse them — the agent is only the second one.

| | **Tier 1 — Instant layer** | **Tier 2 — Smart agent** *(this doc)* |
|---|---|---|
| **What** | Rule-based, no AI | LLM agent that *reasons* |
| **Trigger** | A new `subscription_events` doc is written | Cloud Scheduler, every 6 hours |
| **Logic** | 1 event in → at most 1 push out | Reads many records, decides what's worth alerting |
| **Brain** | A Python dictionary lookup | Gemini 2.5 Flash via Vertex AI (ReAct loop) |
| **Handles** | Payment failed, trial ending, plan changed, etc. (single events) | Patterns: upcoming renewals, forgotten subs, spending limits, overdue renewals |
| **File** | `instant_notifications.py` | `agent_orchestrator.py` + `agent_tools.py` |

They are designed for **zero overlap**: e.g. renewal reminders are owned *exclusively* by the agent; single billing events are owned by the instant layer. The agent always checks notification history first so it never repeats what Tier 1 already sent.

This document is about **Tier 2, the agent**.

---

## A. What "agentic" means here

A normal program follows fixed `if/else` rules. An **agent** is given a *goal* and a set of *tools*, and it **decides for itself** which tools to call, in what order, based on what it learns along the way. BillSense's agent uses the **ReAct pattern** (Reason + Act):

```
Thought      → reason about what I need to know next
Action       → call ONE tool
Observation  → read the tool's result
   … repeat until I have enough evidence …
Final answer → produce a short list of notifications
```

So instead of us hard-coding "if renewal < 7 days, alert," we tell the model *"help the user avoid surprise charges, here are tools to inspect their data,"* and it works out the rest. The model is the **planner**; our Python tools are its **hands**.

---

## B. The trigger — when does the agent run?

Three entry points, all in [main.py](../functions/main.py):

1. **Scheduled (production):** `scheduled_agent_run` fires **every 6 hours** via Cloud Scheduler (`@scheduler_fn.on_schedule(schedule="every 6 hours")`). This is the real driver.
2. **Manual all-users (dev):** `manual_trigger_scheduled_run` — an HTTP endpoint that simulates the scheduled run locally (guarded by a dev secret). Not for production.
3. **Manual single-user (testing):** `trigger_agent` — HTTP `POST {"user_id": "..."}`, runs the agent for one user and returns the full trace.

When the scheduled run fires, `_run_for_all_users()`:
- calls `get_all_user_ids()` ([user_helpers.py](../functions/user_helpers.py)) to list every user,
- runs the agent **per user, sequentially**,
- delivers any notifications the agent produced,
- writes a summary doc to `scheduled_runs/{run_id}`.

> **Scale note:** runs are sequential with rate-limit sleeps — fine for a research deployment, parallelizable later (one independent run per user).

---

## C. Setup — authentication & the model client

Inside `run_agent(user_id)` ([agent_orchestrator.py](../functions/agent_orchestrator.py)):

- **Auth:** uses Application Default Credentials (ADC). In production it's the Cloud Function's service account; locally it's `gcloud auth application-default login`. Credentials are explicitly scoped to `cloud-platform` so Firebase Admin's credentials don't leak into the Vertex chain. **No API key.**
- **Model:** `GEMINI_MODEL` (default `gemini-2.5-flash`, overridable via `functions/.env`).
- **Client:** the unified `google-genai` SDK in **Vertex AI mode** (`genai.Client(vertexai=True, project=…, location="us-central1")`).
- **Chat session:** created with two things attached — the **system prompt** (the agent's instructions) and the **tool declarations** (what functions it may call).

### Hard limits (safety + cost rails)
- `MAX_ITERATIONS = 8` — at most 8 reasoning turns.
- `MAX_NOTIFICATIONS = 3` — at most 3 alerts per run.
- `ITERATION_DELAY_SECONDS = 2` — throttle between turns.
- On a `429`/`503`, wait `RATE_LIMIT_BACKOFF_SECONDS = 30` and retry **once**; if it still fails, return partial results instead of crashing.

---

## D. The system prompt — the agent's "job description"

`AGENT_SYSTEM_PROMPT` defines behavior. The key rules baked in:

- **Goal:** help the user save money, prevent surprise charges, surface forgotten subscriptions.
- **Always call `get_notification_history` early** — don't re-alert about something from the last 7 days unless it materially worsened.
- **Prioritize urgency:** `high` = action <48h (failed payment, trial ending in 1–2 days); `medium` = this week (renewal in 3–7 days, forgotten sub); `low` = informational (spending trend).
- **Be specific:** *"Your Spotify Family payment failed yesterday — card declined"* beats *"You have a payment issue."*
- **Self-reflect before answering:** is this useful or just noise? Does the user already know? Is the priority justified? Cut anything that fails.
- **Spending alerts only if opted in:** call `calculate_yearly_projection`; emit a `spending_alert` **only if** `exceeds_spend_limit` is true. If `spend_limit` is null (user never set one), emit nothing.
- **Two-tier rule:** don't duplicate the instant layer — but DO surface an un-alerted problem (e.g. a payment failure that hasn't appeared in notification history yet).
- **Zero is a valid answer:** if nothing matters, return an empty list.
- **Output:** ONLY a JSON object with a `notifications` array (strict schema, no prose).

---

## E. The tools — the agent's 8 "senses"

The agent cannot touch the database directly. It can only call these 8 **deterministic, read-only** Python functions ([agent_tools.py](../functions/agent_tools.py)). Each takes `user_id`, returns JSON, and never raises (errors come back as `{"error": …}`).

| # | Tool | What it answers |
|---|---|---|
| 1 | `get_upcoming_renewals(days_ahead=7)` | Which subscriptions renew within N days? |
| 2 | `get_payment_failures(days_back=7)` | Which payments recently failed? (dates sourced from the real `payment_failure` event) |
| 3 | `get_engagement_signal(service_name)` | Is the user actually using this service? → `active` (<30d) / `dormant` (30–90d) / `abandoned` (>90d) |
| 4 | `calculate_yearly_projection()` | Total monthly/yearly spend, per-service breakdown, the user's `spend_limit`, and `exceeds_spend_limit` |
| 5 | `get_spending_trend(months=3)` | Is spending trending up/down/flat, and by what %? |
| 6 | `detect_forgotten_subscriptions(dormant_days=60, min_wasted=10)` | Subs that are dormant/abandoned **and** still charging money |
| 7 | `get_notification_history(days_back=30)` | What have we already told this user? (dedup) |
| 8 | `get_trial_endings(days_ahead=5)` | Trials about to convert to paid charges |

These tools read two Firestore collections — `subscriptions` (current state) and `subscription_events` (the immutable history written by the on-device pipeline). "Meaningful" engagement is computed from non-billing event types; billing noise (`billing_confirmation`, `payment_failure`) doesn't count as the user *using* the service.

---

## F. The ReAct loop — step by step

This is the heart of `run_agent()`. Up to 8 iterations:

```
1. First message to Gemini:
   "Analyze the subscription data for user_id='…'. Decide what notifications
    (if any) to send. Today is YYYY-MM-DD."

2. Gemini responds. Two possibilities:

   (a) It returns one or more FUNCTION CALLS
       → we execute each tool via _dispatch_tool()
       → wrap each result as types.Part.from_function_response(...)
       → send all results back as the next message
       → loop again

   (b) It returns TEXT ONLY (no function calls)
       → the model is done reasoning
       → parse the text as the final JSON notifications list → exit
```

Worked example of a single run:

```
Iter 1  Thought: "Let me first see what I've already told them."
        Action:  get_notification_history()
        Obs:     { notifications: [ {Netflix renewal, 2 days ago} ] }

Iter 2  Thought: "Check for urgent failures."
        Action:  get_payment_failures()
        Obs:     { failures: [ {Spotify, declined, 1 day ago} ] }

Iter 3  Thought: "Any renewals coming up?"
        Action:  get_upcoming_renewals(days_ahead=7)
        Obs:     { renewals: [ {Netflix, 2 days} ] }   ← already notified, skip

Iter 4  Thought: "Check the spend limit."
        Action:  calculate_yearly_projection()
        Obs:     { monthly_total: 60, spend_limit: null }   ← no limit, no alert

Iter 5  (text only) → Final JSON:
        { "notifications": [
            { "service_name":"Spotify", "title":"Payment failed",
              "body":"Your Spotify payment was declined yesterday.",
              "priority":"high", "notification_type":"payment_failed",
              "reasoning":"Recent failure, not yet in notification history." }
        ]}
```

**Edge cases handled:**
- **Model rambles instead of returning JSON** → we nudge it once: *"Now produce ONLY the final JSON…"*.
- **Hits 8 iterations without finishing** → one forced final turn: *"You've reached the budget, produce the JSON now."*
- **Rate limit (429/503)** → back off 30s, retry once, else return what we have.

---

## G. Guardrails — why it can't hallucinate alerts

Three independent constraints stop the LLM from inventing things:

1. **Grounding:** the agent has *no* free-form data access. It can only learn about the user through the 8 tools, which return real Firestore documents. It literally cannot reference a service that isn't in the data.
2. **Schema validation:** `_validate_notifications()` runs on the model's output — it drops malformed items, truncates `title`≤50 / `body`≤150 chars, normalizes priority, **dedups by `(service_name, notification_type)`**, sorts by priority, and **hard-caps at 3**.
3. **History dedup:** the prompt forces a `get_notification_history` call so the model suppresses anything already sent in the last 7 days.

So even a "creative" model response is filtered down to at most 3 valid, deduplicated, grounded notifications.

---

## H. Delivery — from JSON to your phone

If the run succeeds and produced notifications, `deliver_all()` ([notification_sender.py](../functions/notification_sender.py)) runs for each one:

1. **Save to Firestore** (`save_notification_to_firestore`): writes a doc into the `notifications` collection with `status="pending"`, a `deep_link` (e.g. `billsense://notifications` or `billsense://dashboard`), and empty delivery fields.
2. **Push via FCM** (`send_fcm_push`): looks up the user's `fcm_token`, builds a `messaging.Message` (high-priority Android config for urgent alerts; APNs payload for iOS), and sends it. On success it patches the doc with `sent_at` + `fcm_message_id`; on an invalid token it **clears the stale token**; quota/other errors are recorded, never raised.

The notification reaches the user **two ways**:
- **App closed →** FCM push notification (needs a valid token; on iOS needs APNs/Apple Developer account).
- **App open →** the Flutter `NotificationBannerService` is listening live on the `notifications` collection and pops an in-app banner for any doc created in the last 60 seconds — this works **without** APNs.

Either way the alert also persists in the **Alerts tab** for later.

---

## I. Audit trail & persistence — proving what the agent did

Everything is recorded for transparency and evaluation:

- **Per-run trace** → `agent_runs` collection (`_persist_run`): the full `thoughts`, `actions`, `observations`, `final_notifications`, `iteration_count`, timing (`compute_duration_ms` vs `wall_duration_ms`), `gemini_call_count`, `success`, `error`. This is your evidence the ReAct loop actually reasoned (see `docs/agent_phase1_evidence/`).
- **Audit log** → `audit_logs` collection ([audit_logger.py](../functions/audit_logger.py)): `agent.run_started`, `agent.run_completed` / `agent.run_failed`, `notification.delivered` — the same collection the Flutter app writes to.
- **Scheduled-run summary** → `scheduled_runs/{run_id}`: users processed, successes/failures, total notifications, duration.

Timing is split deliberately: **wall time** includes rate-limit sleeps; **compute time** excludes them — so reported "reasoning time" isn't inflated by throttling.

---

## J. The complete flow in one picture

```
Cloud Scheduler (every 6h)
   └── scheduled_agent_run → _run_for_all_users()
         └── for each user_id:
               └── run_agent(user_id)
                     ├── auth (ADC, cloud-platform scope) + Vertex client
                     ├── chat = Gemini 2.5 Flash + system prompt + 8 tool decls
                     │
                     │   ReAct loop (≤8 iterations):
                     ├── Thought → Action(tool) → Observation ──┐
                     │        ▲                                  │
                     │        └──────────────────────────────────┘
                     │   (get_notification_history, get_payment_failures,
                     │    get_upcoming_renewals, calculate_yearly_projection, …)
                     │
                     ├── Final text → _parse_final_json()
                     ├── _validate_notifications()  (dedup, caps ≤3, schema)
                     ├── persist trace → agent_runs/  + audit_logs/
                     │
                     └── deliver_all()  (per notification)
                           ├── save → notifications/ (status=pending, deep_link)
                           └── FCM push → user's device
                                 ├── app closed → system push (needs APNs on iOS)
                                 └── app open   → in-app banner (Firestore listener)
                                       └── tap "View" → deep link → detail / tab
```

---

## K. One-paragraph summary (for the slide)

Every 6 hours, a Cloud Function wakes a **Gemini 2.5 Flash agent** for each user. Guided by a system prompt and a **ReAct loop**, the agent autonomously calls up to **8 read-only Firestore tools** to inspect that user's subscriptions, payment failures, renewals, engagement, and spending — reasoning over the *patterns* a simple rule couldn't catch. It self-checks against past notifications to avoid noise, then emits **at most 3** grounded, schema-validated alerts. Those are saved to Firestore and pushed via FCM, surfacing as a system notification (app closed) or an in-app banner (app open). Single billing events are handled separately by a faster, rule-based **instant layer**, so the agent focuses purely on **deliberative, pattern-based financial insight** — and every run is fully traced in `agent_runs` for auditability.
