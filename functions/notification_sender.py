"""
Notification persistence + delivery.

Phase 1: write to Firestore `notifications` collection (status="pending").
Phase 2 (later): send_fcm_push will deliver via Firebase Cloud Messaging.
"""

from __future__ import annotations

from datetime import datetime, timezone

from agent_tools import _get_db
import audit_logger


def save_notification_to_firestore(user_id: str, notification: dict) -> str | None:
    """Persist one notification document with status='pending'. Returns doc id or None."""
    try:
        db = _get_db()
        doc = {
            "user_id": user_id,
            "service_name": notification.get("service_name", ""),
            "title": notification.get("title", ""),
            "body": notification.get("body", ""),
            "priority": notification.get("priority", "low"),
            "notification_type": notification.get("notification_type", "summary"),
            "reasoning": notification.get("reasoning", ""),
            "created_at": datetime.now(timezone.utc),
            "status": "pending",
            "feedback": None,
        }
        ref = db.collection("notifications").add(doc)
        # add() returns (timestamp, DocumentReference) in admin SDK.
        try:
            return ref[1].id
        except Exception:
            return None
    except Exception as e:
        print(f"[notification_sender] failed to save notification: {e}")
        return None


def send_fcm_push(user_id: str, notification: dict) -> dict:
    """Phase 1 stub. Phase 2 will resolve user_id -> FCM token and dispatch."""
    print(
        f"[FCM stub] user={user_id} priority={notification.get('priority')} "
        f"title={notification.get('title')!r}"
    )
    return {"sent": False, "phase": 1, "reason": "FCM not implemented yet"}


def deliver_all(user_id: str, notifications: list[dict]) -> list[dict]:
    """Save + (stub) send each notification. Returns per-notification status."""
    results = []
    for n in notifications:
        doc_id = save_notification_to_firestore(user_id, n)
        push = send_fcm_push(user_id, n)
        audit_logger.log(user_id, audit_logger.NOTIFICATION_DELIVERED, {
            "service_name": n.get("service_name"),
            "title": n.get("title"),
            "priority": n.get("priority"),
            "notification_type": n.get("notification_type"),
            "doc_id": doc_id,
        })
        results.append({
            "service_name": n.get("service_name"),
            "title": n.get("title"),
            "doc_id": doc_id,
            "saved": doc_id is not None,
            "push": push,
        })
    return results
