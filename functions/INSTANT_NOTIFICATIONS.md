# Two-Tier Notification Architecture

BillSense delivers user notifications through **two independent layers** that
never overlap. Each has a distinct trigger and a distinct responsibility.

```
                          ┌──────────────────────────────────────────┐
                          │            Email processing                │
                          │  (extraction API → Firestore writer)       │
                          └───────────────────┬────────────────────────┘
                                              │ writes ONE doc
                                              ▼
                          subscription_events/{event_id}
                                              │
                 ┌────────────────────────────┴───────────────────────────┐
                 │ (Firestore onCreate)                       (read every 6h)│
                 ▼                                                          ▼
   ┌─────────────────────────────┐                      ┌─────────────────────────────┐
   │  TIER 1 — INSTANT            │                      │  TIER 2 — SMART             │
   │  on_new_subscription_event  │                      │  scheduled_agent_run        │
   │                             │                      │  (Gemini 2.5 Flash, ReAct)  │
   │  Trigger: a single event    │                      │  Trigger: Cloud Scheduler   │
   │           document written  │                      │           "every 6 hours"   │
   │  Latency: seconds           │                      │  Latency: up to 6 hours     │
   │  Logic:   1 event → 1 push  │                      │  Logic: reason over MANY    │
   │           (no reasoning)    │                      │         events + time spans │
   └──────────────┬──────────────┘                      └──────────────┬──────────────┘
                  │                                                     │
                  ▼                                                     ▼
        notification_history                                   notifications feed
        (instant dedup ledger)                                 (agent dedup source)
                  │                                                     │
                  └──────────────────────┬──────────────────────────────┘
                                         ▼
                              FCM push  +  in-app `notifications` feed
                                         ▼
                                   Flutter app (Smart Alerts screen)
```

- **INSTANT** = event-driven, fires immediately from email processing. Tells the
  user *"this specific thing just happened"*.
- **SMART** = pattern-based, fires every 6 hours. Tells the user *"here's an
  insight from looking across your subscriptions over time"*.

---

## Tier 1 — INSTANT (`on_new_subscription_event`)

A Firestore `onCreate` trigger on `subscription_events/{event_id}`. The handler
lives in [`instant_notifications.py`](instant_notifications.py); the Cloud
Functions wrapper is in [`main.py`](main.py).

It reads these fields from the new event document:
`user_id`, `service_name`, `email_type`, `amount`, `currency`, `failure_reason`.

### email_types that trigger an instant notification

| `email_type`                | Title                      | Body                                                          | Priority |
|-----------------------------|----------------------------|--------------------------------------------------------------|----------|
| `payment_failure`           | Payment Failed             | Your {service} payment could not be processed. Tap to review.| high     |
| `subscription_confirmation` | New Subscription Detected  | {service} has been added to your subscriptions.              | low      |
| `cancellation_confirmation` | Subscription Cancelled     | Your {service} subscription has been cancelled.              | low      |
| `free_trial_ending`         | Trial Ending Soon          | Your {service} free trial is ending. Check renewal details.  | high     |
| `plan_upgrade_downgrade`    | Plan Changed               | Your {service} plan has been updated.                        | low      |
| `billing_confirmation`      | Payment Received           | Your {service} payment was successful.                       | low      |
| `payment_method_update`     | Payment Method Updated     | Your payment method for {service} has been updated.          | low      |
| `refund_confirmation`       | Refund Processed           | A refund for {service} has been processed.                   | low      |
| `renewal_reminder`          | — **owned by smart agent** —| (not sent by the instant layer)                             | —        |
| `promotional_discount`      | — **skipped silently** —   | (no notification)                                            | —        |

Any `email_type` not in this table (including `promotional_discount` and
`renewal_reminder`) is skipped by the instant layer. The mapping is defined in
`INSTANT_EMAIL_TYPES` in `instant_notifications.py` — it is the single source of
truth. **`renewal_reminder` is deliberately excluded** so the smart agent owns
all renewal notifications exclusively (see "Why there is no overlap" below).

---

## Tier 2 — SMART (`scheduled_agent_run`)

The Gemini agent ([`agent_orchestrator.py`](agent_orchestrator.py)) runs every 6
hours and reasons over each user's full subscription history. Per its system
prompt (the "Two-tier separation" rule), it is **explicitly forbidden** from
notifying about individual billing events and only produces pattern-based
insights:

| Scenario handled by the smart agent  | Why it needs the agent (not instant)                              |
|--------------------------------------|-------------------------------------------------------------------|
| Renewal reminders (renews ≤ 7 days)  | Requires reading the stored `next_renewal_date` and comparing to *now* — a time-window calculation, not a single email event. |
| Overdue renewals                     | Same: derived from dates across the subscription record.          |
| Forgotten subscriptions (>30 days idle) | Requires correlating engagement events vs. continued charges across months. |
| Spending-trend alerts                | Requires aggregating `billing_confirmation` amounts across months and computing a delta. |

These cannot be produced from one event document — they only exist as a *pattern*
over many events / time. That is the dividing line between the two tiers.

---

## FCM token storage & retrieval

**A collection already exists — instant notifications reuse it.** FCM tokens are
stored on the **`users/{user_id}`** document in a **`fcm_token`** (string) field.
No `user_tokens` collection was created; that would have duplicated existing
infrastructure.

- **Server reads** the token via `user_helpers.get_user_fcm_token(user_id)`,
  which both notification tiers call through `notification_sender.send_fcm_push`.
- **Invalid tokens self-heal**: on an FCM `UnregisteredError`, `send_fcm_push`
  clears `users/{user_id}.fcm_token` so dead tokens aren't retried.

### What the Flutter app must do (already implemented)

The app registers and maintains the token via
[`lib/services/fcm_token_service.dart`](../lib/services/fcm_token_service.dart):

1. **On login / first run** — call `FcmTokenService.registerToken(userId)`:
   requests notification permission, calls `FirebaseMessaging.getToken()`, and
   writes it to `users/{userId}.fcm_token` (merge).
2. **On token refresh** — `FcmTokenService.listenForTokenRefresh(userId)` (called
   once from `MainShell.initState`) listens to `onTokenRefresh` and re-writes the
   new token. Cancel the subscription in `dispose`.
3. **On sign-out** — `FcmTokenService.clearToken(userId)` sets the field to
   `null` so stale tokens don't accumulate.

> If you ever migrate token storage, update **only** `get_user_fcm_token` and
> `FcmTokenService._writeToken` — every other caller goes through those.

To receive **instant** pushes, the Flutter client must also have an Android
notification channel named **`billsense_alerts`** (matches the `channel_id` set
in `send_fcm_push`) and, on iOS, a valid APNs entitlement.

---

## Duplicate suppression (instant layer)

Before sending, the instant layer checks the **`notification_history`**
collection for a record with the **same `user_id` + `service_name` +
`email_type` within the last 2 hours**. If found, it skips silently.

After a successful send it appends a record:

```json
{
  "user_id":      "<uid>",
  "service_name": "Netflix",
  "email_type":   "payment_failure",
  "sent_at":      <server timestamp>,
  "source":       "instant"
}
```

Notes:
- The dedup read uses a **single** `user_id` equality filter and filters the rest
  in Python, so **no composite Firestore index** is required.
- On any read error the layer **fails open** (sends rather than suppresses) — a
  possible duplicate is preferable to dropping an urgent payment-failure alert.
- `notification_history` is **separate** from the `notifications` feed. The smart
  agent dedups against `notifications` (via `get_notification_history`), so the
  two ledgers never interfere.

The instant layer ALSO writes the notification into the `notifications` feed (via
`save_notification_to_firestore`) so it appears on the in-app Smart Alerts screen
and so the smart agent can *see* it and avoid re-alerting — a second, belt-and-
suspenders guard against overlap.

---

## Testing both layers

### Instant layer
1. Deploy: `firebase deploy --only functions:on_new_subscription_event`
2. Create a test event document in Firestore:
   ```
   subscription_events/<auto-id>
     user_id:       "<a user with a registered fcm_token>"
     service_name:  "Netflix"
     email_type:    "payment_failure"
     amount:        15.99
     currency:      "USD"
     failure_reason:"card_declined"
   ```
3. Tail logs:
   ```
   firebase functions:log --only on_new_subscription_event
   ```
   Expect: `new event ... email_type=payment_failure` → `→ sent (doc_id=..., push=...)`.
4. Re-create the **same** event within 2 hours → expect `duplicate ... skipping`.
5. Create one with `email_type="promotional_discount"` → expect
   `no instant mapping, skipping` and **no** push.

### Smart layer
1. Deploy: `firebase deploy --only functions:scheduled_agent_run`
2. Trigger a run without waiting 6 hours — POST to the dev simulator:
   ```
   curl -X POST <manual_trigger_scheduled_run-url> \
        -H "Content-Type: application/json" \
        -d '{"secret":"BILLSENSE_DEV_TRIGGER"}'
   ```
   (Local emulator only; not deployed to prod.)
3. Inspect the returned summary / `scheduled_runs/{run_id}` and confirm the agent
   produced **only** pattern-based notifications (renewal/forgotten/spending) and
   **no** payment-failure / new-subscription / cancellation alerts.

---

## Why there is no overlap

| Concern              | Instant layer                         | Smart layer                              |
|----------------------|---------------------------------------|------------------------------------------|
| Trigger              | one `subscription_events` write       | Cloud Scheduler, every 6h                |
| Input                | a single event document               | all of a user's events + subscriptions   |
| Billing events       | **owns** them (failure, refund, etc.) | **forbidden** (prompt rule)              |
| Pattern insights     | never produces them                   | **owns** them (renewal/forgotten/spend)  |
| Dedup ledger         | `notification_history` (2h window)    | `notifications` (7-day window)           |

> **Renewals are owned exclusively by the smart agent.** `renewal_reminder` was
> removed from `INSTANT_EMAIL_TYPES`, so the instant layer never sends a renewal
> notification. The smart agent is the single owner — it fires renewal reminders
> by reasoning over the stored renewal date (renews within 7 days / overdue).
> Result: there is no email_type handled by both layers — zero overlap.
