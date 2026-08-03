"""
Agent orchestrator — ReAct loop driving Gemini 2.5 Flash with native function calling.
Uses the unified google-genai SDK (google.genai) in Vertex AI mode.

Authentication:
    Production (Cloud Functions): uses the function's service account via ADC.
    Local development: uses `gcloud auth application-default login` via ADC.
    No API key required.

Loop body:
    1. Send latest message(s) to Gemini.
    2. If the response contains function_call parts:
         - dispatch each call to the local TOOL_REGISTRY
         - wrap results as types.Part.from_function_response
         - feed back as the next turn
    3. Else (model produced a text-only response): parse as final JSON and exit.

Hard caps:
    - max 8 reasoning iterations (cost + safety)
    - max 3 final notifications (deduped by service_name + notification_type)
"""

from __future__ import annotations

import json
import os
import time
from datetime import datetime, timezone
from typing import Any

import google.auth
import google.auth.transport.requests
from dotenv import load_dotenv
from google import genai
from google.genai import types

from agent_tools import TOOL_REGISTRY, _get_db
import audit_logger

load_dotenv()

# Dev: gemini-2.5-flash-lite (free tier: 15 RPM, 1000 RPD) — high iteration headroom.
# Paper evaluation: switch back to "gemini-2.5-flash" (5 RPM, 250 RPD) for reported results.
# Override per-environment via GEMINI_MODEL in functions/.env (loaded above).
GEMINI_MODEL = os.environ.get("GEMINI_MODEL", "gemini-2.5-flash")
MAX_ITERATIONS = 8
MAX_NOTIFICATIONS = 3

# Rate limit delay between Gemini iterations.
# - Free tier gemini-2.5-flash:    5 RPM    → use 13s
# - Paid tier gemini-2.5-flash:    1000 RPM → use 0-2s
# - Project is now on Blaze plan with $300 credit (paid tier)
ITERATION_DELAY_SECONDS = 2

# On a 429 from Gemini, wait this long and retry exactly once before giving up.
RATE_LIMIT_BACKOFF_SECONDS = 30


class RateLimitExceeded(Exception):
    """Raised when Gemini returns 429 or 503 even after the single backoff retry."""


# ============================================================================
# SYSTEM PROMPT
# ============================================================================

AGENT_SYSTEM_PROMPT = """You are BillSense's autonomous financial guardian agent.

# Your goal
Help the user save money, prevent surprise charges, and surface forgotten
subscriptions. You will reason about a user's subscription data and decide
what (if anything) is worth notifying them about.

# How you operate — the ReAct pattern
You have access to function-calling tools that query the user's Firestore data.
Use them like this:

  Thought  → reason about what you need to know next
  Action   → call ONE tool with appropriate arguments
  Observation → read the tool's JSON result
  ... repeat until you have enough evidence ...
  Final    → produce a short list of notifications

Do not call tools you do not need. A typical run uses 3–6 tool calls.

# Important behaviors

1. ALWAYS call get_notification_history early. If you've already alerted the
   user about something within the past 7 days, do NOT alert again unless the
   situation has materially worsened.

2. Prioritize urgency:
   - high   = action required in <48h (failed payment, trial ending in 1–2 days)
   - medium = action recommended this week (renewal in 3–7 days, forgotten sub)
   - low    = informational (spending trend, healthy summary)

3. Be specific. "Your Spotify Family payment failed yesterday — card declined"
   beats "You have a payment issue".

4. Self-reflection before final output:
   Before producing notifications, mentally ask:
     - Is this notification actually useful, or am I just generating noise?
     - Does the user already know this from a recent notification?
     - Is the priority justified by the actual urgency?
   Cut anything that fails these tests.

5. Hard limit: at most 3 final notifications. If more than 3 issues exist,
   keep only the highest-priority ones.

6. If nothing important is happening, return an empty notifications list.
   It is correct and helpful to send zero notifications when warranted.

7. Spending limit alerts: call calculate_yearly_projection. If it returns
   exceeds_spend_limit = true, emit ONE spending_alert notification
   (priority low) stating the user's monthly_total against their configured
   spend_limit. If spend_limit is null, the user has NOT set a limit — do not
   emit any spending alert in that case. This is independent of renewals: emit
   the spending_alert in addition to any renewal/trial notifications, subject
   to the 3-notification cap.

# Two-tier separation (CRITICAL — do not DUPLICATE the instant layer)
Individual billing events (payment failures, new subscriptions, cancellations, plan changes, refunds, payment method updates) are normally delivered by the instant notification layer. The rule is to avoid DUPLICATING that layer, NOT to stay silent on un-alerted problems. So:
  - ALWAYS check get_notification_history first. If the user was already alerted about a billing event within the last 7 days, do NOT send it again.
  - But if such an event is present in the data and has NOT yet appeared in notification history, you SHOULD surface it. A recent payment failure the user has not been notified about is high priority and must not be dropped.
Beyond billing events, also send pattern-based insights that require reasoning over multiple events or time periods: renewal reminders for subscriptions renewing within the next 7 days, overdue renewals, forgotten subscriptions where the user has not engaged in over 30 days, and spending alerts when total monthly spend exceeds the user's configured limit. The goal is to never duplicate what the instant layer already delivered — never to withhold an issue that has not yet been communicated.

# Output format
After you have gathered enough information, stop calling tools and respond with
ONLY a JSON object matching this schema (no markdown, no commentary):

{
  "notifications": [
    {
      "service_name": "string",
      "title": "string (<=50 chars)",
      "body": "string (<=150 chars)",
      "priority": "high" | "medium" | "low",
      "notification_type": "renewal_reminder" | "payment_failed" | "trial_ending" | "forgotten_subscription" | "spending_alert" | "plan_change" | "summary",
      "reasoning": "string explaining WHY you sent this"
    }
  ]
}
"""


# ============================================================================
# TOOL DECLARATIONS — google.genai types
# ============================================================================

TOOL_DECLARATIONS = [
    types.Tool(function_declarations=[
        types.FunctionDeclaration(
            name="get_upcoming_renewals",
            description="Find subscriptions renewing within the next N days. Use this to detect renewal reminders the user should know about.",
            parameters={
                "type": "object",
                "properties": {
                    "days_ahead": {
                        "type": "integer",
                        "description": "Look for renewals within this many days from now. Default 7.",
                    }
                },
            },
        ),
        types.FunctionDeclaration(
            name="get_payment_failures",
            description="Find subscriptions whose latest payment failed within the past N days. Use this to detect urgent billing problems.",
            parameters={
                "type": "object",
                "properties": {
                    "days_back": {
                        "type": "integer",
                        "description": "How many days back to consider a failure 'recent'. Default 7.",
                    }
                },
            },
        ),
        types.FunctionDeclaration(
            name="get_engagement_signal",
            description="Check whether the user is actually using a specific subscription. Returns active/dormant/abandoned classification based on time since last meaningful (non-billing) event.",
            parameters={
                "type": "object",
                "properties": {
                    "service_name": {
                        "type": "string",
                        "description": "Service to check, e.g. 'Netflix' or 'Audible'.",
                    }
                },
                "required": ["service_name"],
            },
        ),
        types.FunctionDeclaration(
            name="calculate_yearly_projection",
            description="Sum all active subscription monthly costs and project to a year. Returns monthly_total, yearly_projection, per-service breakdown, the user's configured spend_limit (null if unset), and exceeds_spend_limit (true when monthly_total is above that limit). Use exceeds_spend_limit to decide whether to emit a spending_alert.",
            parameters={"type": "object", "properties": {}},
        ),
        types.FunctionDeclaration(
            name="get_spending_trend",
            description="Compare recent months of subscription spending. Returns whether spending is trending up, down, or flat, with percentage delta.",
            parameters={
                "type": "object",
                "properties": {
                    "months": {
                        "type": "integer",
                        "description": "How many recent months to analyze. Default 3.",
                    }
                },
            },
        ),
        types.FunctionDeclaration(
            name="detect_forgotten_subscriptions",
            description="Find subscriptions the user is paying for but no longer engaging with. Returns services that are dormant/abandoned AND have continued to charge money.",
            parameters={
                "type": "object",
                "properties": {
                    "dormant_days": {
                        "type": "integer",
                        "description": "Minimum days dormant to count. Default 60.",
                    },
                    "min_wasted": {
                        "type": "number",
                        "description": "Minimum currency amount wasted to surface. Default 10.",
                    },
                },
            },
        ),
        types.FunctionDeclaration(
            name="get_notification_history",
            description="Retrieve notifications previously sent to this user. ALWAYS call this early so you can avoid sending duplicate alerts.",
            parameters={
                "type": "object",
                "properties": {
                    "days_back": {
                        "type": "integer",
                        "description": "How many days of history to fetch. Default 30.",
                    }
                },
            },
        ),
        types.FunctionDeclaration(
            name="get_trial_endings",
            description="Find free-trial subscriptions that will convert to paid charges within N days. High urgency if days_until_charge <= 2.",
            parameters={
                "type": "object",
                "properties": {
                    "days_ahead": {
                        "type": "integer",
                        "description": "Look ahead window in days. Default 5.",
                    }
                },
            },
        ),
    ])
]


# ============================================================================
# HELPERS
# ============================================================================

def _now() -> datetime:
    return datetime.now(timezone.utc)


def _is_retriable_error(err: Exception) -> bool:
    """True for transient Gemini API errors that warrant a single backoff retry."""
    msg = str(err)
    return (
        "429" in msg or "RESOURCE_EXHAUSTED" in msg   # rate limit
        or "503" in msg or "UNAVAILABLE" in msg        # service temporarily overloaded
    )


def _send_with_retry(chat, message):
    """Send a message. On 429 or 503, wait RATE_LIMIT_BACKOFF_SECONDS and retry exactly once.

    If the retry also fails with a retriable error, raise RateLimitExceeded so
    the caller can return partial results. Non-retriable errors propagate immediately.
    """
    try:
        return chat.send_message(message)
    except Exception as e:
        if not _is_retriable_error(e):
            raise
        msg = str(e)
        code = "503/UNAVAILABLE" if ("503" in msg or "UNAVAILABLE" in msg) else "429"
        print(
            f"[transient error] {code} received — waiting {RATE_LIMIT_BACKOFF_SECONDS}s "
            f"and retrying once..."
        )
        time.sleep(RATE_LIMIT_BACKOFF_SECONDS)
        try:
            return chat.send_message(message)
        except Exception as e2:
            if _is_retriable_error(e2):
                raise RateLimitExceeded(str(e2)) from e2
            raise


def _extract_text(response) -> str:
    """Safely pull all text parts out of a Gemini response."""
    chunks = []
    try:
        for part in response.candidates[0].content.parts:
            if hasattr(part, "text") and part.text:
                chunks.append(part.text)
    except Exception:
        pass
    return "\n".join(chunks).strip()


def _extract_function_calls(response) -> list:
    """Pull all function_call parts out of a Gemini response."""
    calls = []
    try:
        for part in response.candidates[0].content.parts:
            fc = getattr(part, "function_call", None)
            if fc and getattr(fc, "name", None):
                calls.append(fc)
    except Exception:
        pass
    return calls


def _dispatch_tool(name: str, args: dict, user_id: str) -> dict:
    """Execute a tool by name. Always returns a dict."""
    fn = TOOL_REGISTRY.get(name)
    if fn is None:
        return {"error": f"unknown tool: {name}"}
    try:
        return fn(user_id, **(args or {}))
    except TypeError as e:
        return {"error": f"bad arguments for {name}: {e}"}
    except Exception as e:
        return {"error": f"{name} crashed: {e}"}


def _parse_final_json(text: str) -> list[dict]:
    """Extract a JSON object with `notifications` list from the model's final output."""
    if not text:
        return []
    s = text.strip()
    # Strip markdown code fences
    if s.startswith("```"):
        lines = s.split("\n")
        lines = [l for l in lines if not l.strip().startswith("```")]
        s = "\n".join(lines).strip()
    try:
        obj = json.loads(s)
    except json.JSONDecodeError:
        start = s.find("{")
        end = s.rfind("}")
        if start == -1 or end == -1:
            return []
        try:
            obj = json.loads(s[start: end + 1])
        except json.JSONDecodeError:
            return []
    notifs = obj.get("notifications") if isinstance(obj, dict) else None
    return notifs if isinstance(notifs, list) else []


def _validate_notifications(raw: list[dict]) -> list[dict]:
    """Enforce schema, length caps, dedupe, and MAX_NOTIFICATIONS limit."""
    valid_priorities = {"high", "medium", "low"}
    priority_rank = {"high": 0, "medium": 1, "low": 2}
    seen = set()
    cleaned = []
    for n in raw:
        if not isinstance(n, dict):
            continue
        service = (n.get("service_name") or "").strip()
        title = (n.get("title") or "").strip()[:50]
        body = (n.get("body") or "").strip()[:150]
        priority = (n.get("priority") or "low").lower()
        if priority not in valid_priorities:
            priority = "low"
        ntype = (n.get("notification_type") or "summary").strip()
        reasoning = (n.get("reasoning") or "").strip()
        if not title or not body:
            continue
        key = (service.lower(), ntype)
        if key in seen:
            continue
        seen.add(key)
        cleaned.append({
            "service_name": service,
            "title": title,
            "body": body,
            "priority": priority,
            "notification_type": ntype,
            "reasoning": reasoning,
        })
    cleaned.sort(key=lambda n: priority_rank.get(n["priority"], 3))
    return cleaned[:MAX_NOTIFICATIONS]


# ============================================================================
# AGENT RUN
# ============================================================================

def run_agent(user_id: str) -> dict:
    """Execute the ReAct loop for one user. Returns full trace + final notifications."""
    started_at = _now()
    t0 = time.time()
    total_delay_seconds = 0.0  # accumulated rate-limit sleep time (excluded from compute)
    gemini_call_count = 0

    trace = {
        "user_id": user_id,
        "started_at": started_at,
        "completed_at": None,
        "thoughts": [],
        "actions": [],
        "observations": [],
        "final_notifications": [],
        "iteration_count": 0,
        "duration_ms": 0,         # back-compat: equals compute_duration_ms
        "compute_duration_ms": 0, # actual API + tool execution time
        "wall_duration_ms": 0,    # includes rate-limit delays
        "gemini_call_count": 0,
        "success": False,
        "error": None,
    }

    audit_logger.log(user_id, audit_logger.AGENT_RUN_STARTED, {"model": GEMINI_MODEL})

    try:
        # Explicitly scope credentials to Cloud Platform so Firebase Admin's
        # serviceAccount credentials don't bleed into the Vertex AI credential chain.
        _creds, _project = google.auth.default(
            scopes=["https://www.googleapis.com/auth/cloud-platform"]
        )
        _creds.refresh(google.auth.transport.requests.Request())
        client = genai.Client(
            vertexai=True,
            project=os.environ.get("GCLOUD_PROJECT", "billsense-b1f1f"),
            location=os.environ.get("GCLOUD_LOCATION", "us-central1"),
            credentials=_creds,
        )

        chat = client.chats.create(
            model=GEMINI_MODEL,
            config=types.GenerateContentConfig(
                tools=TOOL_DECLARATIONS,
                system_instruction=AGENT_SYSTEM_PROMPT,
            ),
        )

        next_message: Any = (
            f"Analyze the subscription data for user_id='{user_id}'. "
            f"Decide what notifications (if any) to send. Today is {_now().date().isoformat()}."
        )

        for iteration in range(1, MAX_ITERATIONS + 1):
            trace["iteration_count"] = iteration

            # Throttle every call after the first to stay under 5 RPM on free tier.
            if gemini_call_count > 0 and ITERATION_DELAY_SECONDS > 0:
                print(
                    f"[Iteration {iteration}] Waiting "
                    f"{ITERATION_DELAY_SECONDS}s for rate limit..."
                )
                time.sleep(ITERATION_DELAY_SECONDS)
                total_delay_seconds += ITERATION_DELAY_SECONDS

            try:
                response = _send_with_retry(chat, next_message)
            except RateLimitExceeded as e:
                # Backoff retry also failed (429/503) — return whatever we have.
                print(
                    f"[transient error] retry exhausted at iteration {iteration}: {e}. "
                    f"Returning partial results."
                )
                total_delay_seconds += RATE_LIMIT_BACKOFF_SECONDS
                trace["error"] = f"rate_limit_exceeded: {e}"
                break
            gemini_call_count += 1

            text = _extract_text(response)
            if text:
                trace["thoughts"].append({"iteration": iteration, "text": text})

            calls = _extract_function_calls(response)

            if not calls:
                # No function calls — model is done reasoning.
                final_notifs = _parse_final_json(text)
                if not final_notifs and iteration < MAX_ITERATIONS:
                    # Model rambled — nudge for clean JSON.
                    next_message = (
                        "Now produce ONLY the final JSON object with the `notifications` "
                        "array. No prose, no markdown fences."
                    )
                    continue
                trace["final_notifications"] = _validate_notifications(final_notifs)
                trace["success"] = True
                break

            # Execute all tool calls this turn, bundle responses for next message.
            response_parts = []
            for fc in calls:
                args = dict(fc.args) if fc.args else {}
                trace["actions"].append({
                    "iteration": iteration,
                    "tool": fc.name,
                    "args": args,
                })
                result = _dispatch_tool(fc.name, args, user_id)
                trace["observations"].append({
                    "iteration": iteration,
                    "tool": fc.name,
                    "result": result,
                })
                response_parts.append(
                    types.Part.from_function_response(
                        name=fc.name,
                        response={"result": result},
                    )
                )
            next_message = response_parts

        else:
            # Exhausted iterations — force one final turn.
            try:
                if gemini_call_count > 0 and ITERATION_DELAY_SECONDS > 0:
                    print(
                        f"[Iteration {MAX_ITERATIONS + 1}] Waiting "
                        f"{ITERATION_DELAY_SECONDS}s for rate limit..."
                    )
                    time.sleep(ITERATION_DELAY_SECONDS)
                    total_delay_seconds += ITERATION_DELAY_SECONDS
                final_response = _send_with_retry(chat,
                    "You have reached the max reasoning budget. Produce ONLY the final "
                    "JSON object with the `notifications` array now. No more tool calls."
                )
                gemini_call_count += 1
                final_text = _extract_text(final_response)
                trace["thoughts"].append({
                    "iteration": MAX_ITERATIONS + 1,
                    "text": final_text,
                    "forced_final": True,
                })
                trace["final_notifications"] = _validate_notifications(
                    _parse_final_json(final_text)
                )
                trace["success"] = True
            except RateLimitExceeded as e:
                total_delay_seconds += RATE_LIMIT_BACKOFF_SECONDS
                trace["error"] = f"rate_limit_exceeded on forced final: {e}"  # covers 503 too
            except Exception as e:
                trace["error"] = f"forced final turn failed: {e}"

    except Exception as e:
        trace["error"] = f"agent crashed: {type(e).__name__}: {e}"

    trace["completed_at"] = _now()
    wall_ms = int((time.time() - t0) * 1000)
    compute_ms = max(0, wall_ms - int(total_delay_seconds * 1000))
    trace["wall_duration_ms"] = wall_ms
    trace["compute_duration_ms"] = compute_ms
    trace["duration_ms"] = compute_ms  # back-compat: reasoning time only
    trace["gemini_call_count"] = gemini_call_count

    print(
        f"[Agent run complete] Made {gemini_call_count} Gemini API calls, "
        f"total wall time: {wall_ms / 1000:.1f}s "
        f"(compute: {compute_ms / 1000:.1f}s, delay: {total_delay_seconds:.1f}s)"
    )

    if trace["success"]:
        audit_logger.log(user_id, audit_logger.AGENT_RUN_COMPLETED, {
            "notifications_count": len(trace["final_notifications"]),
            "iteration_count": trace["iteration_count"],
            "compute_duration_ms": compute_ms,
            "wall_duration_ms": wall_ms,
            "gemini_call_count": gemini_call_count,
        })
    else:
        audit_logger.log(user_id, audit_logger.AGENT_RUN_FAILED, {
            "error": trace["error"],
            "iteration_count": trace["iteration_count"],
            "compute_duration_ms": compute_ms,
            "wall_duration_ms": wall_ms,
            "gemini_call_count": gemini_call_count,
        })

    _persist_run(trace)
    return trace


# ============================================================================
# PERSISTENCE
# ============================================================================

def _persist_run(trace: dict) -> None:
    """Write the agent_runs document. Best-effort — never raises."""
    try:
        db = _get_db()
        db.collection("agent_runs").add({
            "user_id": trace["user_id"],
            "started_at": trace["started_at"],
            "completed_at": trace["completed_at"],
            "thoughts": trace["thoughts"],
            "actions": trace["actions"],
            "observations": trace["observations"],
            "final_notifications": trace["final_notifications"],
            "iteration_count": trace["iteration_count"],
            "duration_ms": trace["duration_ms"],
            "compute_duration_ms": trace.get("compute_duration_ms", 0),
            "wall_duration_ms": trace.get("wall_duration_ms", 0),
            "gemini_call_count": trace.get("gemini_call_count", 0),
            "success": trace["success"],
            "error": trace["error"],
        })
    except Exception as e:
        print(f"[agent_orchestrator] failed to persist agent_run: {e}")
