"""
Audit logging for the Python backend.
Writes to the same `audit_logs` Firestore collection the Flutter app uses.
Never raises — a logging failure must never break agent execution.
"""

from __future__ import annotations

from datetime import datetime, timezone

from agent_tools import _get_db

APP_VERSION = "1.0.0"
PLATFORM = "cloud_function"


def log(user_id: str, action: str, metadata: dict | None = None) -> None:
    """Write one audit log entry. Silently swallows all errors."""
    try:
        db = _get_db()
        db.collection("audit_logs").add({
            "user_id": user_id,
            "action": action,
            "metadata": metadata or {},
            "timestamp": datetime.now(timezone.utc),
            "app_version": APP_VERSION,
            "platform": PLATFORM,
            "firebase_uid": user_id,
        })
    except Exception as e:
        print(f"[audit_logger] failed to write '{action}': {e}")


# ── Action constants (mirrors AuditAction in Dart) ────────────────────────────

AGENT_RUN_STARTED    = "agent.run_started"
AGENT_RUN_COMPLETED  = "agent.run_completed"
AGENT_RUN_FAILED     = "agent.run_failed"
NOTIFICATION_DELIVERED = "notification.delivered"
