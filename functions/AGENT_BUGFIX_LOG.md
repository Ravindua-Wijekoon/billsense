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
