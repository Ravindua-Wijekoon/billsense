"""
BillSense Cloud Functions entry point.

Phase 1: HTTP-triggered agent run for development testing only.
"""

import json
import os
from datetime import datetime

from firebase_admin import credentials, initialize_app
from firebase_functions import https_fn
from firebase_functions.options import set_global_options

from agent_orchestrator import run_agent
from notification_sender import deliver_all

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


def _json_default(obj):
    if isinstance(obj, datetime):
        return obj.isoformat()
    return str(obj)


@https_fn.on_request(timeout_sec=300, memory=512)
def trigger_agent(req: https_fn.Request) -> https_fn.Response:
    """POST /trigger_agent  body: {"user_id": "demo_user_001"}

    Runs the ReAct agent and returns the full execution trace + delivery status.
    Dev-only; Phase 2 will replace with a scheduled trigger.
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
        "user_id": user_id,
        "iteration_count": trace.get("iteration_count"),
        "duration_ms": trace.get("duration_ms"),
        "success": trace.get("success"),
        "error": trace.get("error"),
        "thoughts": trace.get("thoughts"),
        "actions": trace.get("actions"),
        "observations": trace.get("observations"),
        "final_notifications": trace.get("final_notifications"),
        "delivery": delivery,
    }

    return https_fn.Response(
        json.dumps(payload, default=_json_default, indent=2),
        status=200,
        mimetype="application/json",
    )
