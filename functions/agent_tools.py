"""
Deterministic Firestore-backed tools the agent can call.

Each tool:
- Takes user_id as the first argument
- Returns JSON-serializable output
- Catches all exceptions and returns {"error": "..."} instead of raising
- Uses timezone-aware UTC datetimes throughout
"""

from __future__ import annotations

import os
import re
from collections import defaultdict
from datetime import datetime, timedelta, timezone
from typing import Any

import firebase_admin
from firebase_admin import credentials, firestore
from google.cloud.firestore_v1 import FieldFilter


# ----------------------------------------------------------------------------
# Lazy Firebase Admin init — safe to import this module in any context.
# ----------------------------------------------------------------------------

_db = None


def _get_db():
    global _db
    if _db is not None:
        return _db
    if not firebase_admin._apps:
        cred_path = os.path.join(os.path.dirname(__file__), "serviceAccount.json")
        if os.path.exists(cred_path):
            firebase_admin.initialize_app(credentials.Certificate(cred_path))
        else:
            firebase_admin.initialize_app()
    _db = firestore.client()
    return _db


# ----------------------------------------------------------------------------
# Helpers
# ----------------------------------------------------------------------------

NOW = lambda: datetime.now(timezone.utc)

# Events that are "meaningful" signal of engagement (not pure billing noise).
# NOTE: Values here MUST match the email_type values produced by the production
# extraction API (Extaction_host/app.py:EMAIL_TYPE_RULES) — these are the strings
# that actually end up in subscription_events.email_type after the sync pipeline
# writes them via firestore_service.dart:addEvent. See BUG-002 in
# AGENT_BUGFIX_LOG.md for the prior values and the rationale for this taxonomy.
MEANINGFUL_EVENT_TYPES = {
    "free_trial_ending",
    "plan_upgrade_downgrade",
    "cancellation_confirmation",
    "subscription_confirmation",
    "payment_method_update",
    "refund_confirmation",
}

BILLING_EVENT_TYPES = {"billing_confirmation", "payment_failure"}


def _parse_amount(amount: Any) -> float:
    """Parse '$15.99' / '15.99' / '£10' / None -> float. Returns 0.0 on failure."""
    if amount is None:
        return 0.0
    if isinstance(amount, (int, float)):
        return float(amount)
    s = str(amount).strip()
    m = re.search(r"(-?\d+(?:\.\d+)?)", s.replace(",", ""))
    return float(m.group(1)) if m else 0.0


def _to_utc(dt: Any) -> datetime | None:
    """Coerce Firestore datetimes to UTC-aware. Returns None if not a datetime."""
    if dt is None:
        return None
    if not isinstance(dt, datetime):
        return None
    if dt.tzinfo is None:
        return dt.replace(tzinfo=timezone.utc)
    return dt.astimezone(timezone.utc)


def _parse_renewal_date(date_str: str | None) -> datetime | None:
    if not date_str:
        return None
    try:
        return datetime.strptime(date_str, "%Y-%m-%d").replace(tzinfo=timezone.utc)
    except (ValueError, TypeError):
        return None


def _fetch_user_subscriptions(user_id: str) -> list[dict]:
    db = _get_db()
    docs = db.collection("subscriptions").where(filter=FieldFilter("user_id", "==", user_id)).stream()
    return [{**d.to_dict(), "_doc_id": d.id} for d in docs]


def _fetch_user_events(user_id: str, service_name: str | None = None) -> list[dict]:
    db = _get_db()
    q = db.collection("subscription_events").where(filter=FieldFilter("user_id", "==", user_id))
    if service_name:
        q = q.where(filter=FieldFilter("service_name", "==", service_name))
    return [d.to_dict() for d in q.stream()]


# ============================================================================
# TOOL 1: get_upcoming_renewals
# ============================================================================

def get_upcoming_renewals(user_id: str, days_ahead: int = 7) -> dict:
    """Find subscriptions renewing within the next `days_ahead` days."""
    try:
        cutoff = NOW() + timedelta(days=days_ahead)
        results = []
        for sub in _fetch_user_subscriptions(user_id):
            renewal = _parse_renewal_date(sub.get("next_renewal_date"))
            if renewal is None:
                continue
            if NOW() <= renewal <= cutoff:
                results.append({
                    "service_name": sub.get("service_name"),
                    "plan_type": sub.get("plan_type"),
                    "amount": sub.get("amount"),
                    "currency": sub.get("currency"),
                    "next_renewal_date": sub.get("next_renewal_date"),
                    "days_until_renewal": (renewal - NOW()).days,
                    "payment_status": sub.get("payment_status"),
                })
        results.sort(key=lambda r: r["days_until_renewal"])
        return {"count": len(results), "renewals": results}
    except Exception as e:
        return {"error": f"get_upcoming_renewals failed: {e}"}


# ============================================================================
# TOOL 2: get_payment_failures
# ============================================================================

def get_payment_failures(user_id: str, days_back: int = 7) -> dict:
    """Find subscriptions whose payment_status is 'failed'.

    Failure date is sourced from the most recent payment_failure event in
    subscription_events, which carries the original email's processed_at
    timestamp. Falls back to the subscription document's last_updated only
    when no matching event exists (e.g. data imported without events).

    Using last_updated would give the wrong date when a refresh script or
    admin write bumps the document after the actual failure occurred.
    """
    try:
        cutoff = NOW() - timedelta(days=days_back)
        results = []
        for sub in _fetch_user_subscriptions(user_id):
            if (sub.get("payment_status") or "").lower() != "failed":
                continue

            service_name = sub.get("service_name")

            # Primary: find the most recent payment_failure event for this service.
            failure_dt = None
            if service_name:
                payment_failed_events = [
                    _to_utc(e.get("processed_at"))
                    for e in _fetch_user_events(user_id, service_name)
                    if (e.get("email_type") or "").lower() == "payment_failure"
                ]
                valid = [d for d in payment_failed_events if d is not None]
                if valid:
                    failure_dt = max(valid)

            # Fallback: use the subscription document's last_updated timestamp.
            if failure_dt is None:
                failure_dt = _to_utc(sub.get("last_updated"))

            if failure_dt is None or failure_dt < cutoff:
                continue

            results.append({
                "service_name": service_name,
                "plan_type": sub.get("plan_type"),
                "amount": sub.get("amount"),
                "currency": sub.get("currency"),
                "failure_reason": sub.get("failure_reason"),
                "failure_date": failure_dt.isoformat(),
                "days_since_failure": (NOW() - failure_dt).days,
            })
        results.sort(key=lambda r: r["days_since_failure"])
        return {"count": len(results), "failures": results}
    except Exception as e:
        return {"error": f"get_payment_failures failed: {e}"}


# ============================================================================
# TOOL 3: get_engagement_signal
# ============================================================================

def get_engagement_signal(user_id: str, service_name: str) -> dict:
    """Days since the last *meaningful* (non-billing) event for a service.

    Categorizes engagement as: active (<30d), dormant (30-90d), abandoned (>90d).
    """
    try:
        events = _fetch_user_events(user_id, service_name)
        if not events:
            return {
                "service_name": service_name,
                "status": "unknown",
                "days_since_meaningful_event": None,
                "reason": "no events found",
            }

        meaningful = [
            _to_utc(e.get("processed_at"))
            for e in events
            if e.get("email_type") in MEANINGFUL_EVENT_TYPES
        ]
        meaningful = [d for d in meaningful if d is not None]

        if not meaningful:
            # Fall back to most recent event (still gives signal of when activity stopped)
            all_dates = [_to_utc(e.get("processed_at")) for e in events]
            all_dates = [d for d in all_dates if d is not None]
            last_any = max(all_dates) if all_dates else None
            days = (NOW() - last_any).days if last_any else None
            status = _classify_engagement(days) if days is not None else "unknown"
            return {
                "service_name": service_name,
                "status": status,
                "days_since_meaningful_event": days,
                "reason": "only billing events recorded",
            }

        last_meaningful = max(meaningful)
        days = (NOW() - last_meaningful).days
        return {
            "service_name": service_name,
            "status": _classify_engagement(days),
            "days_since_meaningful_event": days,
            "last_meaningful_event_at": last_meaningful.isoformat(),
        }
    except Exception as e:
        return {"error": f"get_engagement_signal failed: {e}"}


def _classify_engagement(days: int) -> str:
    if days < 30:
        return "active"
    if days <= 90:
        return "dormant"
    return "abandoned"


# ============================================================================
# TOOL 4: calculate_yearly_projection
# ============================================================================

def calculate_yearly_projection(user_id: str) -> dict:
    """Sum monthly cost of active subscriptions and project to a year."""
    try:
        by_service: dict[str, dict] = {}
        monthly_total = 0.0
        currency = None

        for sub in _fetch_user_subscriptions(user_id):
            status = (sub.get("payment_status") or "").lower()
            if status in ("cancelled", "trial"):
                continue
            monthly = _parse_amount(sub.get("amount"))
            if monthly <= 0:
                continue
            currency = currency or sub.get("currency")
            name = sub.get("service_name", "Unknown")
            by_service[name] = {
                "monthly": round(monthly, 2),
                "yearly": round(monthly * 12, 2),
                "plan_type": sub.get("plan_type"),
            }
            monthly_total += monthly

        # User-configured monthly spend limit, set in the app's Settings screen
        # and stored on the users/{uid} doc as `monthly_spend_limit`. When the
        # user has not set one (None / <=0), we surface spend_limit=None and the
        # agent must NOT emit a spending alert — no limit means no opt-in.
        spend_limit = None
        try:
            user_doc = _get_db().collection("users").document(user_id).get()
            if user_doc.exists:
                raw_limit = (user_doc.to_dict() or {}).get("monthly_spend_limit")
                if raw_limit is not None:
                    parsed_limit = _parse_amount(raw_limit)
                    spend_limit = parsed_limit if parsed_limit > 0 else None
        except Exception:
            spend_limit = None

        return {
            "currency": currency or "USD",
            "monthly_total": round(monthly_total, 2),
            "yearly_projection": round(monthly_total * 12, 2),
            "active_subscription_count": len(by_service),
            "by_service": by_service,
            "spend_limit": spend_limit,
            "exceeds_spend_limit": (
                spend_limit is not None and monthly_total > spend_limit
            ),
        }
    except Exception as e:
        return {"error": f"calculate_yearly_projection failed: {e}"}


# ============================================================================
# TOOL 5: get_spending_trend
# ============================================================================

def get_spending_trend(user_id: str, months: int = 3) -> dict:
    """Compare recent months of spending. Returns delta_pct + trend direction."""
    try:
        events = _fetch_user_events(user_id)
        # Bucket by YYYY-MM
        buckets: dict[str, float] = defaultdict(float)
        for e in events:
            if e.get("email_type") not in ("billing_confirmation",):
                continue
            dt = _to_utc(e.get("processed_at"))
            if dt is None:
                continue
            key = dt.strftime("%Y-%m")
            buckets[key] += _parse_amount(e.get("amount"))

        # Sort months descending and pick the first `months`
        sorted_months = sorted(buckets.keys(), reverse=True)[:months]
        if len(sorted_months) < 2:
            return {
                "months_analyzed": len(sorted_months),
                "trend": "insufficient_data",
                "delta_pct": 0.0,
                "by_month": {m: round(buckets[m], 2) for m in sorted_months},
            }

        recent = buckets[sorted_months[0]]
        prior = buckets[sorted_months[1]]
        if prior == 0:
            delta_pct = 100.0 if recent > 0 else 0.0
        else:
            delta_pct = ((recent - prior) / prior) * 100.0

        if abs(delta_pct) < 5:
            direction = "flat"
        elif delta_pct > 0:
            direction = "up"
        else:
            direction = "down"

        return {
            "months_analyzed": len(sorted_months),
            "trend": direction,
            "delta_pct": round(delta_pct, 1),
            "recent_month": sorted_months[0],
            "recent_total": round(recent, 2),
            "prior_month": sorted_months[1],
            "prior_total": round(prior, 2),
            "by_month": {m: round(buckets[m], 2) for m in sorted_months},
        }
    except Exception as e:
        return {"error": f"get_spending_trend failed: {e}"}


# ============================================================================
# TOOL 6: detect_forgotten_subscriptions
# ============================================================================

def detect_forgotten_subscriptions(
    user_id: str, dormant_days: int = 60, min_wasted: float = 10.0
) -> dict:
    """Find subscriptions where engagement is dormant/abandoned AND money was spent."""
    try:
        results = []
        for sub in _fetch_user_subscriptions(user_id):
            status = (sub.get("payment_status") or "").lower()
            if status in ("cancelled", "trial"):
                continue
            service = sub.get("service_name")
            if not service:
                continue

            engagement = get_engagement_signal(user_id, service)
            days = engagement.get("days_since_meaningful_event")
            if days is None or days < dormant_days:
                continue

            # How much money has been spent during the dormant window?
            cutoff = NOW() - timedelta(days=days)
            wasted = 0.0
            for e in _fetch_user_events(user_id, service):
                if e.get("email_type") not in ("billing_confirmation",):
                    continue
                dt = _to_utc(e.get("processed_at"))
                if dt and dt >= cutoff:
                    wasted += _parse_amount(e.get("amount"))

            if wasted < min_wasted:
                continue

            results.append({
                "service_name": service,
                "plan_type": sub.get("plan_type"),
                "monthly_amount": sub.get("amount"),
                "engagement_status": engagement.get("status"),
                "days_dormant": days,
                "estimated_wasted": round(wasted, 2),
                "currency": sub.get("currency"),
            })

        results.sort(key=lambda r: r["estimated_wasted"], reverse=True)
        return {"count": len(results), "forgotten": results}
    except Exception as e:
        return {"error": f"detect_forgotten_subscriptions failed: {e}"}


# ============================================================================
# TOOL 7: get_notification_history
# ============================================================================

def get_notification_history(user_id: str, days_back: int = 30) -> dict:
    """Read past notifications so the agent can avoid duplicates."""
    try:
        db = _get_db()
        cutoff = NOW() - timedelta(days=days_back)
        try:
            docs = (
                db.collection("notifications")
                .where(filter=FieldFilter("user_id", "==", user_id))
                .stream()
            )
        except Exception:
            return {"count": 0, "notifications": []}

        results = []
        for d in docs:
            n = d.to_dict()
            created = _to_utc(n.get("created_at"))
            if created is None or created < cutoff:
                continue
            results.append({
                "service_name": n.get("service_name"),
                "title": n.get("title"),
                "notification_type": n.get("notification_type"),
                "priority": n.get("priority"),
                "created_at": created.isoformat(),
                "status": n.get("status"),
            })
        results.sort(key=lambda r: r["created_at"], reverse=True)
        return {"count": len(results), "notifications": results}
    except Exception as e:
        return {"error": f"get_notification_history failed: {e}"}


# ============================================================================
# TOOL 8: get_trial_endings
# ============================================================================

def get_trial_endings(user_id: str, days_ahead: int = 5) -> dict:
    """Find trial subscriptions that convert to paid within `days_ahead` days."""
    try:
        cutoff = NOW() + timedelta(days=days_ahead)
        results = []
        for sub in _fetch_user_subscriptions(user_id):
            status = (sub.get("payment_status") or "").lower()
            email_type = (sub.get("email_type") or "").lower()
            is_trial = status == "trial" or email_type == "free_trial_ending"
            if not is_trial:
                continue
            renewal = _parse_renewal_date(sub.get("next_renewal_date"))
            if renewal is None or not (NOW() <= renewal <= cutoff):
                continue
            results.append({
                "service_name": sub.get("service_name"),
                "plan_type": sub.get("plan_type"),
                "trial_ends_on": sub.get("next_renewal_date"),
                "days_until_charge": (renewal - NOW()).days,
                "amount_after_trial": sub.get("amount"),
                "currency": sub.get("currency"),
            })
        results.sort(key=lambda r: r["days_until_charge"])
        return {"count": len(results), "trials": results}
    except Exception as e:
        return {"error": f"get_trial_endings failed: {e}"}


# ============================================================================
# Tool registry — used by the orchestrator to dispatch function calls.
# ============================================================================

TOOL_REGISTRY = {
    "get_upcoming_renewals": get_upcoming_renewals,
    "get_payment_failures": get_payment_failures,
    "get_engagement_signal": get_engagement_signal,
    "calculate_yearly_projection": calculate_yearly_projection,
    "get_spending_trend": get_spending_trend,
    "detect_forgotten_subscriptions": detect_forgotten_subscriptions,
    "get_notification_history": get_notification_history,
    "get_trial_endings": get_trial_endings,
}
