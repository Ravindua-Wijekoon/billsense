"""
Instant (event-driven) notification layer.

This is tier 1 of BillSense's two-tier notification architecture:

  • INSTANT  (this module) — fires immediately when a single subscription_event
                              document is written by the email-processing pipeline.
                              One event in → at most one push out. No reasoning.
  • SMART    (agent_orchestrator) — fires every 6 hours, reasons over many events
                              and time windows to surface pattern-based insights.

The Cloud Functions trigger wrapper lives in main.py (on_new_subscription_event);
all the logic lives here so it can be unit-tested without the Functions runtime.

Reuses existing project infrastructure:
  • FCM tokens         — users/{user_id}.fcm_token  (via user_helpers / notification_sender)
  • Push + in-app save — notification_sender.send_fcm_push + save_notification_to_firestore
  • Dedup ledger       — notification_history collection (created here; instant-only)
"""

from __future__ import annotations

from datetime import datetime, timedelta, timezone

from google.cloud.firestore_v1 import FieldFilter

from agent_tools import _get_db
from notification_sender import save_notification_to_firestore, send_fcm_push
import audit_logger


# ─────────────────────────────────────────────────────────────────────────────
# Step 2 — email_type → instant notification mapping
#
# Each entry: title/body templates ({service_name} is substituted), the in-app
# priority, and the notification_type used for the in-app feed icon + deep link.
# email_types NOT in this map (e.g. promotional_discount, or anything unknown)
# are skipped silently — see build_notification().
# ─────────────────────────────────────────────────────────────────────────────

INSTANT_EMAIL_TYPES: dict[str, dict[str, str]] = {
    "payment_failure": {
        "title": "Payment Failed",
        "body": "Your {service_name} payment could not be processed. Tap to review.",
        "priority": "high",
        "notification_type": "payment_failed",
    },
    "subscription_confirmation": {
        "title": "New Subscription Detected",
        "body": "{service_name} has been added to your subscriptions.",
        "priority": "low",
        "notification_type": "summary",
    },
    "cancellation_confirmation": {
        "title": "Subscription Cancelled",
        "body": "Your {service_name} subscription has been cancelled.",
        "priority": "low",
        "notification_type": "summary",
    },
    "free_trial_ending": {
        "title": "Trial Ending Soon",
        "body": "Your {service_name} free trial is ending. Check renewal details.",
        "priority": "high",
        "notification_type": "trial_ending",
    },
    "plan_upgrade_downgrade": {
        "title": "Plan Changed",
        "body": "Your {service_name} plan has been updated.",
        "priority": "low",
        "notification_type": "plan_change",
    },
    "billing_confirmation": {
        "title": "Payment Received",
        "body": "Your {service_name} payment was successful.",
        "priority": "low",
        "notification_type": "summary",
    },
    # renewal_reminder: intentionally NOT handled here. Renewal notifications are
    # owned exclusively by the smart agent (scheduled_agent_run), which reasons
    # over the stored renewal date (renews within 7 days / overdue). Keeping it
    # out of the instant layer guarantees zero overlap between the two tiers.
    "payment_method_update": {
        "title": "Payment Method Updated",
        "body": "Your payment method for {service_name} has been updated.",
        "priority": "low",
        "notification_type": "summary",
    },
    "refund_confirmation": {
        "title": "Refund Processed",
        "body": "A refund for {service_name} has been processed.",
        "priority": "low",
        "notification_type": "summary",
    },
    # promotional_discount: intentionally absent → skipped silently.
}

# How long the same (user_id, service_name, email_type) is suppressed (Step 4).
DEDUP_WINDOW = timedelta(hours=2)

_HISTORY_COLLECTION = "notification_history"


def _now() -> datetime:
    return datetime.now(timezone.utc)


# ─────────────────────────────────────────────────────────────────────────────
# Step 2 — build the notification payload
# ─────────────────────────────────────────────────────────────────────────────

def build_notification(email_type: str, service_name: str, *,
                       amount=None, currency=None, failure_reason=None) -> dict | None:
    """Return a notification dict for this email_type, or None to skip silently.

    None is returned for promotional_discount and any email_type not in
    INSTANT_EMAIL_TYPES — the caller must treat None as "do not notify".
    """
    cfg = INSTANT_EMAIL_TYPES.get((email_type or "").strip().lower())
    if cfg is None:
        return None

    svc = service_name or "your subscription"

    # Reasoning string is for the in-app notification detail + audit trail only;
    # it never changes the user-facing title/body defined in the spec.
    reason_bits = [f"Instant alert from a '{email_type}' event for {svc}."]
    if amount not in (None, ""):
        reason_bits.append(f"amount={amount}{(' ' + str(currency)) if currency else ''}")
    if failure_reason:
        reason_bits.append(f"reason={failure_reason}")

    return {
        "service_name": svc,
        "title": cfg["title"].format(service_name=svc),
        "body": cfg["body"].format(service_name=svc),
        "priority": cfg["priority"],
        "notification_type": cfg["notification_type"],
        "reasoning": " ".join(reason_bits),
    }


# ─────────────────────────────────────────────────────────────────────────────
# Step 4 — duplicate suppression via notification_history
# ─────────────────────────────────────────────────────────────────────────────

def _recently_notified(user_id: str, service_name: str, email_type: str) -> bool:
    """True if an instant notification for the same (user, service, email_type)
    was recorded within DEDUP_WINDOW.

    Queries with a single equality filter (user_id) to avoid needing a composite
    index, then filters service_name / email_type / recency in Python. The
    per-user history is small, so this is cheap.
    """
    try:
        cutoff = _now() - DEDUP_WINDOW
        docs = (
            _get_db()
            .collection(_HISTORY_COLLECTION)
            .where(filter=FieldFilter("user_id", "==", user_id))
            .stream()
        )
        for d in docs:
            rec = d.to_dict() or {}
            if rec.get("service_name") != service_name:
                continue
            if rec.get("email_type") != email_type:
                continue
            sent_at = rec.get("sent_at")
            if isinstance(sent_at, datetime):
                if sent_at.tzinfo is None:
                    sent_at = sent_at.replace(tzinfo=timezone.utc)
                if sent_at >= cutoff:
                    return True
        return False
    except Exception as e:
        # On any read failure, do NOT suppress — better a possible duplicate than
        # silently dropping an urgent payment-failure alert.
        print(f"[instant] dedup check failed for {user_id}/{service_name}/{email_type}: {e}")
        return False


def _record_history(user_id: str, service_name: str, email_type: str) -> None:
    """Append a notification_history row (source='instant'). Best-effort."""
    try:
        _get_db().collection(_HISTORY_COLLECTION).add({
            "user_id": user_id,
            "service_name": service_name,
            "email_type": email_type,
            "sent_at": _now(),
            "source": "instant",
        })
    except Exception as e:
        print(f"[instant] failed to write notification_history: {e}")


# ─────────────────────────────────────────────────────────────────────────────
# Steps 1 + 2 + 4 — the core handler
# ─────────────────────────────────────────────────────────────────────────────

def handle_subscription_event(data: dict) -> dict:
    """Process one new subscription_events document and (maybe) push an instant alert.

    `data` is the raw document dict. Reads: user_id, service_name, email_type,
    amount, currency, failure_reason. Returns a small result dict describing the
    outcome (used for logging + tests). Never raises.
    """
    data = data or {}
    user_id = data.get("user_id")
    service_name = data.get("service_name")
    email_type = (data.get("email_type") or "").strip().lower()
    amount = data.get("amount")
    currency = data.get("currency")
    failure_reason = data.get("failure_reason")

    if not user_id:
        print("[instant] event has no user_id — skipping")
        return {"status": "skipped", "reason": "missing_user_id"}

    notification = build_notification(
        email_type, service_name,
        amount=amount, currency=currency, failure_reason=failure_reason,
    )
    if notification is None:
        print(f"[instant] user={user_id} email_type={email_type!r} — no instant mapping, skipping")
        return {"status": "skipped", "reason": "no_mapping", "email_type": email_type}

    svc = notification["service_name"]

    # Step 4 — duplicate suppression.
    if _recently_notified(user_id, svc, email_type):
        print(f"[instant] user={user_id} {svc}/{email_type} — duplicate within "
              f"{int(DEDUP_WINDOW.total_seconds() // 3600)}h, skipping")
        return {"status": "skipped", "reason": "duplicate", "email_type": email_type}

    # Save to the in-app feed (so it appears in Smart Alerts) + push via FCM.
    doc_id = save_notification_to_firestore(user_id, notification)
    push = send_fcm_push(user_id, notification, doc_id=doc_id)

    # Record in the instant-layer dedup ledger AFTER attempting delivery.
    _record_history(user_id, svc, email_type)

    audit_logger.log(user_id, audit_logger.NOTIFICATION_DELIVERED, {
        "service_name": svc,
        "title": notification["title"],
        "priority": notification["priority"],
        "notification_type": notification["notification_type"],
        "doc_id": doc_id,
        "source": "instant",
        "email_type": email_type,
    })

    print(f"[instant] user={user_id} {svc}/{email_type} → sent "
          f"(doc_id={doc_id}, push={push.get('sent')})")
    return {
        "status": "sent",
        "email_type": email_type,
        "service_name": svc,
        "doc_id": doc_id,
        "push": push,
    }
