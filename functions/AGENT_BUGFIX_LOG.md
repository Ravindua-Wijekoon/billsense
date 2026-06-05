# Agent Evaluation Bug Log

This log documents bugs discovered during evaluation runs and their fixes.
It is cited in the paper as evidence of evaluation rigor — bugs were found by
running the agent on real data, not by code inspection alone.

---

## BUG-001: `get_payment_failures` reports wrong `days_since_failure`

**Discovered:** 2026-05-13  
**Severity:** Medium — incorrect date in agent-generated notification body  
**Status:** Fixed

### Observed symptom

On 2026-05-13, the agent generated the notification body:

> "Your Spotify Family payment of $16.99 failed **yesterday, May 12th** due to
> insufficient funds."

The actual Spotify payment failure email was received and processed on **2026-05-07**
(six days earlier), making `days_since_failure` = 1 instead of 6.

### Root cause

`get_payment_failures` computed the failure date from the subscription document's
`last_updated` field:

```python
# agent_tools.py (before fix)
updated = _to_utc(sub.get("last_updated"))
...
"days_since_failure": (NOW() - updated).days,
```

`last_updated` is a Firestore write timestamp on the `subscriptions` document. It
reflects the last time **any field** on that document was written — including writes
by maintenance scripts, admin updates, or the `refresh_demo_dates.py` script. When
`refresh_demo_dates.py` ran on 2026-05-12 to refresh subscription renewal dates, it
touched the Spotify document, bumping `last_updated` to 2026-05-12 even though the
payment had failed five days earlier.

### Why the other date-sensitive tools are unaffected

`get_engagement_signal` and `detect_forgotten_subscriptions` were both audited and
found clean:

- `get_engagement_signal` reads `e.get("processed_at")` from `subscription_events`
  documents, which are append-only (written once, never bumped by refresh scripts).
- `detect_forgotten_subscriptions` delegates all engagement timing to
  `get_engagement_signal`, and computes wasted spend from `e.get("processed_at")`
  on the same event collection.

### Fix

[`agent_tools.py` — `get_payment_failures`](agent_tools.py)

The function now queries `subscription_events` for the most recent event where
`email_type == "payment_failed"` (case-insensitive) for the matching service, and
uses that event's `processed_at` as the canonical failure date. It falls back to
`last_updated` only when no such event exists (e.g. subscriptions imported without
event history).

The result field was also renamed from `last_updated` to `failure_date` to more
accurately describe what the value represents to the model.

```python
# agent_tools.py (after fix) — simplified
payment_failed_events = [
    _to_utc(e.get("processed_at"))
    for e in _fetch_user_events(user_id, service_name)
    if (e.get("email_type") or "").lower() == "payment_failed"
]
valid = [d for d in payment_failed_events if d is not None]
failure_dt = max(valid) if valid else _to_utc(sub.get("last_updated"))
```

### Lesson

Document fields that record write metadata (`last_updated`, `modified_at`,
`updated_at`) must never be used as proxies for domain event timestamps. The
`subscription_events` collection exists precisely to hold immutable, append-only
event records with reliable `processed_at` timestamps. All agent tools should
source temporal reasoning from events, not from document metadata.

---

## BUG-002: Vocabulary mismatch between production extraction API and agent tool layer

**Discovered:** 2026-05-17
**Severity:** High — 4 of 5 notification categories silently broken in production
**Status:** Fixed

### Observed symptom

During the agentic-AI evaluation (`evaluation/scripts/agentic_ai_eval.py`), the
ReAct agent reliably emitted notifications for only one category
(`renewal_reminder`, 5/5 reps). For the other four scenarios — payment failure,
trial ending, forgotten subscription, and spending alert — the agent's final
output was almost always an empty `notifications` list.

Initial hypothesis was that the eval seed was under-specified. Patching the seed
to add the events each agent tool queries (using the values from
`seed_demo_data.py`: `payment_failed`, `subscription_general`, etc.) made S1 and
S2 pass. But this "fix" was masking the real bug: those event values are **not
what the production pipeline writes**.

### Root cause

The agent's tool layer (`agent_tools.py`) was developed and tested against
`seed_demo_data.py`, which used a hand-crafted email_type taxonomy
(`payment_failed`, `trial_started`, `plan_change`, `cancellation`,
`subscription_general`, plus uppercase `PAYMENT_CONFIRMED` / `RENEWAL`). The
production extraction API at `Extaction_host/app.py` uses a different taxonomy
derived from the email classifier's label set:

```
billing_confirmation, cancellation_confirmation, free_trial_ending,
payment_failure, payment_method_update, plan_upgrade_downgrade,
promotional_discount, refund_confirmation, renewal_reminder,
subscription_confirmation
```

All five points where the agent compared `email_type` to a hard-coded string
used the demo vocabulary, not the production vocabulary:

| Location in `agent_tools.py` (pre-fix) | Demo value compared | Production value actually written |
|---|---|---|
| `MEANINGFUL_EVENT_TYPES` | `{trial_started, plan_change, cancellation, subscription_general}` | `{free_trial_ending, plan_upgrade_downgrade, cancellation_confirmation, subscription_confirmation, payment_method_update, refund_confirmation}` |
| `BILLING_EVENT_TYPES` (unused but stale) | `{billing_confirmation, renewal, payment_failed}` | `{billing_confirmation, payment_failure}` |
| `get_payment_failures` event filter | `"payment_failed"` | `"payment_failure"` |
| `get_spending_trend` charge filter | `("PAYMENT_CONFIRMED", "RENEWAL")` (uppercase) | `("billing_confirmation",)` |
| `detect_forgotten_subscriptions` wasted-spend filter | `("PAYMENT_CONFIRMED", "RENEWAL")` (uppercase) | `("billing_confirmation",)` |
| `get_trial_endings` sub-doc trial check | `email_type.upper() == "TRIAL_STARTED"` | `email_type.lower() == "free_trial_ending"` |

Net effect in production: `get_payment_failures` returns 0 results for any user
because no event matches `payment_failed`. `get_engagement_signal` returns
`"unknown"` for every subscription because no event matches the meaningful set.
`detect_forgotten_subscriptions` therefore never fires (no dormancy signal, plus
wasted-spend is always 0). `get_spending_trend` returns 0 for every bucket. Only
the tools that read fields directly off the subscription document
(`get_upcoming_renewals`, `calculate_yearly_projection`,
`get_notification_history`) behaved correctly.

### Why this was missed before the eval

`seed_demo_data.py` writes the demo vocabulary, and `agent_tools.py` was checked
against that. End-to-end manual testing through the Flutter app would have
surfaced the mismatch, but the manual demo path used `seed_demo_data.py` rather
than the live extraction pipeline.

### Fix

`agent_tools.py` — replace every hard-coded `email_type` string with the
production-vocabulary equivalent. Semantic mapping:

| Agent concept | Old (demo vocab) | New (production vocab) |
|---|---|---|
| "This event = a payment failed" | `payment_failed` | `payment_failure` |
| "This event = meaningful user engagement" (used to detect dormancy) | `{trial_started, plan_change, cancellation, subscription_general}` | `{free_trial_ending, plan_upgrade_downgrade, cancellation_confirmation, subscription_confirmation, payment_method_update, refund_confirmation}` |
| "This event = money was charged" (used for wasted-spend / trend calc) | `{PAYMENT_CONFIRMED, RENEWAL}` (uppercase) | `{billing_confirmation}` (lowercase) |
| "This sub is currently in trial" (sub.email_type fallback) | `TRIAL_STARTED` | `free_trial_ending` |

`payment_method_update` and `refund_confirmation` were added to
`MEANINGFUL_EVENT_TYPES` because both reflect user-initiated activity on a
subscription. Over-counting engagement here is the safer error: it makes the
agent slightly *less* likely to flag a still-used subscription as "forgotten",
which is the more user-hostile failure mode.

`seed_demo_data.py` was updated in the same patch to write the new (production)
vocabulary so the demo seeder remains usable with the corrected agent.

`evaluation/scripts/agentic_ai_eval.py` was also updated: the eval seed now
writes events using the production vocabulary, so the evaluation faithfully
measures the agent against the data it will actually see in production.

### Lesson

The agent's tool layer touches Firestore at a string-level interface that no
type system enforces. When the source-of-truth vocabulary (the extraction
classifier's label set) and the consumer vocabulary (agent tool constants)
diverge, every layer between them — the extraction API, the Flutter Firestore
writer, the demo seeder, the agent tools — needs to agree, and there is no
compile-time check that they do. Going forward, the canonical email_type
taxonomy lives in `Extaction_host/app.py:EMAIL_TYPE_RULES`. Any code that
filters events by `email_type` must reference that list, and any change to
that list must be propagated to `agent_tools.py` and `seed_demo_data.py` in
the same PR.
