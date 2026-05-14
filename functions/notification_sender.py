"""
Notification persistence + delivery.

Phase 2: real FCM push via firebase_admin.messaging.
         Falls back to stub behaviour if messaging import fails.

Firestore notification document schema:
    user_id, service_name, title, body, priority, notification_type,
    reasoning, created_at, status, feedback,
    deep_link,                  # target screen URI  (Phase 2)
    sent_at,                    # timestamp          (Phase 2, null until sent)
    fcm_message_id,             # string             (Phase 2, null until sent)
    fcm_error,                  # string             (Phase 2, null unless failed)
"""

from __future__ import annotations

import traceback
from datetime import datetime, timezone

try:
    from firebase_admin import messaging as _messaging
    _FCM_AVAILABLE = True
except ImportError:
    _FCM_AVAILABLE = False

from agent_tools import _get_db
from user_helpers import get_user_fcm_token
import audit_logger


# Deep-link URI per notification type (Flutter app handles billsense:// scheme).
_DEEP_LINKS: dict[str, str] = {
    "payment_failed":           "billsense://notifications",
    "trial_ending":             "billsense://notifications",
    "renewal_reminder":         "billsense://notifications",
    "forgotten_subscription":   "billsense://notifications",
    "spending_alert":           "billsense://dashboard",
    "plan_change":              "billsense://notifications",
    "summary":                  "billsense://dashboard",
}


# ─────────────────────────────────────────────────────────────────────────────
# Helpers
# ─────────────────────────────────────────────────────────────────────────────

def _update_notification_status(doc_id: str | None, status: str, **kwargs) -> None:
    """Patch a notification doc's status + any extra fields. Best-effort."""
    if not doc_id:
        return
    try:
        update = {"status": status, **kwargs}
        _get_db().collection("notifications").document(doc_id).update(update)
    except Exception as e:
        print(f"[notification_sender] failed to update {doc_id}: {e}")


# ─────────────────────────────────────────────────────────────────────────────
# Save
# ─────────────────────────────────────────────────────────────────────────────

def save_notification_to_firestore(user_id: str, notification: dict) -> str | None:
    """Persist one notification document with status='pending'. Returns doc id or None."""
    try:
        db = _get_db()
        ntype = notification.get("notification_type", "summary")
        doc = {
            "user_id":           user_id,
            "service_name":      notification.get("service_name", ""),
            "title":             notification.get("title", ""),
            "body":              notification.get("body", ""),
            "priority":          notification.get("priority", "low"),
            "notification_type": ntype,
            "reasoning":         notification.get("reasoning", ""),
            "created_at":        datetime.now(timezone.utc),
            "status":            "pending",
            "feedback":          None,
            # Phase 2 fields — populated after FCM delivery attempt.
            "deep_link":         _DEEP_LINKS.get(ntype, "billsense://notifications"),
            "sent_at":           None,
            "fcm_message_id":    None,
            "fcm_error":         None,
        }
        ref = db.collection("notifications").add(doc)
        try:
            return ref[1].id
        except Exception:
            return None
    except Exception as e:
        print(f"[notification_sender] failed to save notification: {e}")
        return None


# ─────────────────────────────────────────────────────────────────────────────
# FCM push
# ─────────────────────────────────────────────────────────────────────────────

def _send_fcm_stub(user_id: str, notification: dict) -> dict:
    """Fallback stub used only when firebase_admin.messaging is unavailable."""
    print(
        f"[FCM stub] user={user_id} priority={notification.get('priority')} "
        f"title={notification.get('title')!r}"
    )
    return {"sent": False, "phase": 1, "reason": "FCM not implemented yet"}


def send_fcm_push(
    user_id: str,
    notification: dict,
    doc_id: str | None = None,
) -> dict:
    """Send a real FCM push notification.

    On any error the function logs, updates the notification doc, and returns
    a dict describing the outcome — it never raises.

    Falls back to the Phase 1 stub if firebase_admin.messaging failed to import.
    """
    if not _FCM_AVAILABLE:
        return _send_fcm_stub(user_id, notification)

    token = get_user_fcm_token(user_id)
    if not token:
        print(f"[FCM] user={user_id} — no FCM token, skipping push")
        return {"sent": False, "reason": "no_token"}

    priority    = notification.get("priority", "low")
    ntype       = notification.get("notification_type", "summary")
    deep_link   = _DEEP_LINKS.get(ntype, "billsense://notifications")

    message = _messaging.Message(
        notification=_messaging.Notification(
            title=notification.get("title", ""),
            body=notification.get("body", ""),
        ),
        data={
            "notification_id":   doc_id or "",
            "notification_type": ntype,
            "priority":          priority,
            "service_name":      notification.get("service_name", ""),
            "deep_link":         deep_link,
        },
        android=_messaging.AndroidConfig(
            # "high" wakes the device even in Doze; use for payment failures / trials.
            priority="high" if priority == "high" else "normal",
            notification=_messaging.AndroidNotification(
                channel_id="billsense_alerts",
            ),
        ),
        apns=_messaging.APNSConfig(
            payload=_messaging.APNSPayload(
                aps=_messaging.Aps(sound="default", badge=1),
            ),
        ),
        token=token,
    )

    try:
        msg_id = _messaging.send(message)
        print(
            f"[FCM] sent user={user_id} msg_id={msg_id} "
            f"title={notification.get('title')!r}"
        )
        _update_notification_status(
            doc_id, "sent",
            sent_at=datetime.now(timezone.utc),
            fcm_message_id=msg_id,
        )
        return {"sent": True, "fcm_message_id": msg_id}

    except _messaging.UnregisteredError as e:
        # Token expired or app uninstalled — clear it so we don't retry.
        print(f"[FCM] invalid token for user={user_id} — clearing fcm_token in Firestore")
        try:
            _get_db().collection("users").document(user_id).update({"fcm_token": None})
        except Exception as clear_err:
            print(f"[FCM] failed to clear token: {clear_err}")
        _update_notification_status(doc_id, "failed_to_push", fcm_error=str(e))
        return {"sent": False, "reason": "invalid_token", "error": str(e)}

    except _messaging.QuotaExceededError as e:
        print(f"[FCM] quota exceeded for user={user_id}: {e}")
        _update_notification_status(doc_id, "failed_to_push", fcm_error=str(e))
        return {"sent": False, "reason": "quota_exceeded", "error": str(e)}

    except Exception as e:
        print(f"[FCM] unexpected error for user={user_id}:\n{traceback.format_exc()}")
        _update_notification_status(doc_id, "failed_to_push", fcm_error=str(e))
        return {"sent": False, "reason": "error", "error": str(e)}


# ─────────────────────────────────────────────────────────────────────────────
# Orchestrate save + push
# ─────────────────────────────────────────────────────────────────────────────

def deliver_all(user_id: str, notifications: list[dict]) -> list[dict]:
    """Save + push each notification. Returns per-notification status list."""
    results = []
    for n in notifications:
        doc_id = save_notification_to_firestore(user_id, n)
        push   = send_fcm_push(user_id, n, doc_id=doc_id)
        audit_logger.log(user_id, audit_logger.NOTIFICATION_DELIVERED, {
            "service_name":      n.get("service_name"),
            "title":             n.get("title"),
            "priority":          n.get("priority"),
            "notification_type": n.get("notification_type"),
            "doc_id":            doc_id,
        })
        results.append({
            "service_name": n.get("service_name"),
            "title":        n.get("title"),
            "doc_id":       doc_id,
            "saved":        doc_id is not None,
            "push":         push,
        })
    return results
