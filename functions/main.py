"""
BillSense Cloud Functions entry point.

Phase 1: trigger_agent — HTTP endpoint for manual per-user testing.
Phase 2: scheduled_agent_run — runs every 6 hours across all users.
         manual_trigger_scheduled_run — HTTP simulation of the above for local testing.
"""

import json
import os
from datetime import datetime, timezone

from firebase_admin import credentials, initialize_app
from firebase_functions import firestore_fn, https_fn, scheduler_fn
from firebase_functions.options import set_global_options

from agent_orchestrator import run_agent
from notification_sender import deliver_all
from agent_tools import _get_db
from instant_notifications import handle_subscription_event
from user_helpers import get_all_user_ids

# Initialize Firebase Admin once at cold start.
# Prefer serviceAccount.json when present (local emulator); fall back to ADC in prod.
try:
    _cred_path = os.path.join(os.path.dirname(__file__), "serviceAccount.json")
    if os.path.exists(_cred_path):
        initialize_app(credentials.Certificate(_cred_path))
    else:
        initialize_app()
except ValueError:
    # Already initialized (happens on warm reloads in the emulator).
    pass

set_global_options(max_instances=10)

# Secret that protects the manual scheduled-run trigger in dev.
# Not a real security boundary — the emulator is localhost-only.
_MANUAL_TRIGGER_SECRET = "BILLSENSE_DEV_TRIGGER"


# ─────────────────────────────────────────────────────────────────────────────
# Shared helpers
# ─────────────────────────────────────────────────────────────────────────────

def _json_default(obj):
    if isinstance(obj, datetime):
        return obj.isoformat()
    return str(obj)


def _run_for_all_users() -> dict:
    """Core logic shared by the scheduled trigger and its manual HTTP simulation.

    Iterates every user_id in the users collection, runs the agent, delivers
    notifications, and writes a summary document to scheduled_runs/.

    Returns the summary dict (also written to Firestore).
    """
    started_at = datetime.now(timezone.utc)
    t0 = started_at.timestamp()

    user_ids = get_all_user_ids()
    print(f"[scheduled_run] starting — {len(user_ids)} user(s) found")

    successful_users: list[str] = []
    failed_users: list[dict] = []
    total_notifications = 0

    for uid in user_ids:
        try:
            trace = run_agent(uid)
            notifs = trace.get("final_notifications") or []
            if trace.get("success") and notifs:
                deliver_all(uid, notifs)
                total_notifications += len(notifs)
            successful_users.append(uid)
            print(
                f"[scheduled_run] user={uid} success=True "
                f"notifications={len(notifs)}"
            )
        except Exception as e:
            failed_users.append({"user_id": uid, "error": str(e)})
            print(f"[scheduled_run] user={uid} FAILED: {e}")

    completed_at = datetime.now(timezone.utc)
    duration_seconds = round(completed_at.timestamp() - t0, 1)

    run_id = started_at.strftime("%Y%m%dT%H%M%SZ")
    summary = {
        "run_id":                     run_id,
        "started_at":                 started_at,
        "completed_at":               completed_at,
        "total_users":                len(user_ids),
        "successful_users":           len(successful_users),
        "failed_users":               failed_users,
        "total_notifications_generated": total_notifications,
        "duration_seconds":           duration_seconds,
    }

    try:
        _get_db().collection("scheduled_runs").document(run_id).set(summary)
        print(f"[scheduled_run] summary written to scheduled_runs/{run_id}")
    except Exception as e:
        print(f"[scheduled_run] failed to write summary: {e}")

    print(
        f"[scheduled_run] done — {len(successful_users)}/{len(user_ids)} users OK, "
        f"{total_notifications} notifications, {duration_seconds}s"
    )
    return summary


# ─────────────────────────────────────────────────────────────────────────────
# INSTANT layer: Firestore-triggered function (production — fires on every write)
#
# Tier 1 of the two-tier notification architecture. Triggers the moment the
# email-processing pipeline writes a new subscription_events document, mapping a
# single event to an immediate push. Pattern-based reasoning is intentionally NOT
# done here — that is the smart agent's job (scheduled_agent_run, every 6 hours).
# See instant_notifications.py and INSTANT_NOTIFICATIONS.md.
# ─────────────────────────────────────────────────────────────────────────────

@firestore_fn.on_document_created(
    document="subscription_events/{event_id}",
    timeout_sec=60,
    memory=256,
)
def on_new_subscription_event(
    event: firestore_fn.Event[firestore_fn.DocumentSnapshot | None],
) -> None:
    """Fire an instant notification when a new subscription_events doc is created.

    Reads user_id, service_name, email_type, amount, currency, failure_reason
    from the new document and delegates to instant_notifications. Never raises —
    a failure here must not block the email-processing pipeline.
    """
    snapshot = event.data
    if snapshot is None:
        print("[on_new_subscription_event] no snapshot in event — skipping")
        return

    data = snapshot.to_dict() or {}
    event_id = (getattr(event, "params", None) or {}).get("event_id")
    print(
        f"[on_new_subscription_event] new event doc={event_id} "
        f"user={data.get('user_id')} service={data.get('service_name')} "
        f"email_type={data.get('email_type')}"
    )
    try:
        result = handle_subscription_event(data)
        print(f"[on_new_subscription_event] result={result}")
    except Exception as e:
        print(f"[on_new_subscription_event] handler crashed: {e}")


# ─────────────────────────────────────────────────────────────────────────────
# Phase 2: Scheduled function (production — Cloud Scheduler)
# ─────────────────────────────────────────────────────────────────────────────

@scheduler_fn.on_schedule(
    schedule="every 6 hours",
    timezone=scheduler_fn.Timezone("UTC"),
    timeout_sec=540,
    memory=512,
)
def scheduled_agent_run(event: scheduler_fn.ScheduledEvent) -> None:
    """Runs the BillSense agent for every user every 6 hours.

    NOTE: Cloud Scheduler only fires on deployed functions, not the local
    emulator. Use manual_trigger_scheduled_run for local testing.
    """
    _run_for_all_users()


# ─────────────────────────────────────────────────────────────────────────────
# Phase 2: Manual simulation of the scheduled run (dev / emulator)
# ─────────────────────────────────────────────────────────────────────────────

@https_fn.on_request(timeout_sec=540, memory=512)
def manual_trigger_scheduled_run(req: https_fn.Request) -> https_fn.Response:
    """DEV ONLY — local emulator testing for the scheduled_agent_run function.

    DO NOT DEPLOY TO PRODUCTION. The hardcoded secret is not a real security boundary.
    This function should be excluded from production deploys via:

      firebase deploy --only functions:trigger_agent,functions:scheduled_agent_run

    In production, scheduled_agent_run fires automatically every 6 hours via Cloud Scheduler.

    POST /manual_trigger_scheduled_run  body: {"secret": "BILLSENSE_DEV_TRIGGER"}
    """
    if req.method != "POST":
        return https_fn.Response(
            json.dumps({"error": "POST only"}),
            status=405,
            mimetype="application/json",
        )

    try:
        body = req.get_json(silent=True) or {}
    except Exception:
        body = {}

    if body.get("secret") != _MANUAL_TRIGGER_SECRET:
        return https_fn.Response(
            json.dumps({"error": "invalid or missing secret"}),
            status=403,
            mimetype="application/json",
        )

    summary = _run_for_all_users()

    return https_fn.Response(
        json.dumps(summary, default=_json_default, indent=2),
        status=200,
        mimetype="application/json",
    )


# ─────────────────────────────────────────────────────────────────────────────
# Phase 1: Manual per-user trigger (kept for targeted testing)
# ─────────────────────────────────────────────────────────────────────────────

@https_fn.on_request(timeout_sec=300, memory=512)
def trigger_agent(req: https_fn.Request) -> https_fn.Response:
    """POST /trigger_agent  body: {"user_id": "<uid>"}

    Runs the ReAct agent for a single user and returns the full execution
    trace + delivery status. Kept for targeted per-user testing.
    """
    if req.method != "POST":
        return https_fn.Response(
            json.dumps({"error": "POST only"}),
            status=405,
            mimetype="application/json",
        )

    try:
        body = req.get_json(silent=True) or {}
    except Exception:
        body = {}

    user_id = body.get("user_id")
    if not user_id:
        return https_fn.Response(
            json.dumps({"error": "missing 'user_id' in JSON body"}),
            status=400,
            mimetype="application/json",
        )

    trace = run_agent(user_id)

    delivery = []
    if trace.get("success") and trace.get("final_notifications"):
        delivery = deliver_all(user_id, trace["final_notifications"])

    payload = {
        "user_id":            user_id,
        "iteration_count":    trace.get("iteration_count"),
        "duration_ms":        trace.get("duration_ms"),
        "success":            trace.get("success"),
        "error":              trace.get("error"),
        "thoughts":           trace.get("thoughts"),
        "actions":            trace.get("actions"),
        "observations":       trace.get("observations"),
        "final_notifications": trace.get("final_notifications"),
        "delivery":           delivery,
    }

    return https_fn.Response(
        json.dumps(payload, default=_json_default, indent=2),
        status=200,
        mimetype="application/json",
    )
