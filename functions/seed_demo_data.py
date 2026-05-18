"""
Seed BillSense Firestore with realistic demo subscription data.
Creates 8 subscriptions with event histories that exercise every agent feature.

Schema matches the real app output:
  - amount: "15.99"  (no currency symbol)
  - email_type: lowercase strings matching production classifier output
    (billing_confirmation, payment_failure, free_trial_ending, etc.) — see
    Extaction_host/app.py:EMAIL_TYPE_RULES for the canonical list.
  - events include: renewal_date ("January 15, 2025"), currency, all nullable fields
"""

import firebase_admin
from firebase_admin import credentials, firestore
from datetime import datetime, timedelta, timezone
import sys

cred = credentials.Certificate("serviceAccount.json")
firebase_admin.initialize_app(cred)

db = firestore.client()

DEMO_USER_ID = "bDtR2iyCFcWHwORRjkisir0h1T32"

NOW = datetime.now(timezone.utc)


def days_ago(n):
    return NOW - timedelta(days=n)


def days_ahead(n):
    return NOW + timedelta(days=n)


def date_str(dt):
    """YYYY-MM-DD — used for next_renewal_date in subscription docs."""
    return dt.strftime("%Y-%m-%d")


def renewal_label(dt):
    """'January 15, 2025' — used for renewal_date in event docs."""
    return dt.strftime("%B %-d, %Y")


def event(email_type, amount, processed_at, renewal_dt=None, **kwargs):
    """Build an event dict matching the real Firestore schema."""
    return {
        "email_type": email_type,
        "amount": amount,
        "currency": "USD",
        "processed_at": processed_at,
        "raw_email_id": "demo_seed",
        "renewal_date": renewal_label(renewal_dt) if renewal_dt else None,
        "failure_reason": kwargs.get("failure_reason", None),
        "last_access_date": kwargs.get("last_access_date", None),
        "old_plan": kwargs.get("old_plan", None),
        "new_plan": kwargs.get("new_plan", None),
    }


SCENARIOS = [
    # ─── 1. NETFLIX — Active, renews tomorrow ───
    {
        "doc_id": f"{DEMO_USER_ID}_netflix_premium",
        "subscription": {
            "user_id": DEMO_USER_ID,
            "service_name": "Netflix",
            "plan_type": "Premium",
            "amount": "15.99",
            "currency": "USD",
            "next_renewal_date": date_str(days_ahead(1)),
            "payment_status": "success",
            "email_type": "billing_confirmation",
            "last_updated": days_ago(1),
            "email_count": 6,
            "failure_reason": None,
            "old_plan": None,
            "new_plan": None,
            "last_access_date": None,
        },
        "events": [
            event("billing_confirmation", "15.99", days_ago(31), days_ahead(1)),
            event("billing_confirmation", "15.99", days_ago(61), days_ahead(1)),
            event("billing_confirmation", "15.99", days_ago(91), days_ahead(1)),
            event("renewal",              "15.99", days_ago(1),  days_ahead(1)),
        ],
    },
    # ─── 2. SPOTIFY — Payment FAILED yesterday ───
    {
        "doc_id": f"{DEMO_USER_ID}_spotify_family",
        "subscription": {
            "user_id": DEMO_USER_ID,
            "service_name": "Spotify",
            "plan_type": "Family",
            "amount": "16.99",
            "currency": "USD",
            "next_renewal_date": date_str(days_ahead(28)),
            "payment_status": "failed",
            "email_type": "payment_failure",
            "last_updated": days_ago(1),
            "email_count": 5,
            "failure_reason": "Card declined - insufficient funds",
            "old_plan": None,
            "new_plan": None,
            "last_access_date": None,
        },
        "events": [
            event("billing_confirmation", "16.99", days_ago(32), days_ahead(28)),
            event("billing_confirmation", "16.99", days_ago(62), days_ahead(28)),
            event("payment_failure",       "16.99", days_ago(1),  days_ahead(28),
                  failure_reason="Card declined - insufficient funds"),
        ],
    },
    # ─── 3. AUDIBLE — Forgotten (no use for 90+ days) ───
    {
        "doc_id": f"{DEMO_USER_ID}_audible_premiumplus",
        "subscription": {
            "user_id": DEMO_USER_ID,
            "service_name": "Audible",
            "plan_type": "Premium Plus",
            "amount": "14.95",
            "currency": "USD",
            "next_renewal_date": date_str(days_ahead(12)),
            "payment_status": "success",
            "email_type": "billing_confirmation",
            "last_updated": days_ago(18),
            "email_count": 8,
            "failure_reason": None,
            "old_plan": None,
            "new_plan": None,
            "last_access_date": None,
        },
        "events": [
            event("billing_confirmation", "14.95", days_ago(108), days_ahead(12)),
            event("billing_confirmation", "14.95", days_ago(78),  days_ahead(12)),
            event("billing_confirmation", "14.95", days_ago(48),  days_ahead(12)),
            event("billing_confirmation", "14.95", days_ago(18),  days_ahead(12)),
        ],
    },
    # ─── 4. ADOBE CC — Free trial ending in 3 days ───
    {
        "doc_id": f"{DEMO_USER_ID}_adobecreativecloud_trial",
        "subscription": {
            "user_id": DEMO_USER_ID,
            "service_name": "Adobe Creative Cloud",
            "plan_type": "Trial → Photography",
            "amount": "19.99",
            "currency": "USD",
            "next_renewal_date": date_str(days_ahead(3)),
            "payment_status": "trial",
            "email_type": "free_trial_ending",
            "last_updated": days_ago(11),
            "email_count": 2,
            "failure_reason": None,
            "old_plan": None,
            "new_plan": None,
            "last_access_date": None,
        },
        "events": [
            event("free_trial_ending", "0.00",  days_ago(11), days_ahead(3)),
            event("renewal",       "19.99", days_ago(2),  days_ahead(3)),
        ],
    },
    # ─── 5. SLACK — Recent plan upgrade ───
    {
        "doc_id": f"{DEMO_USER_ID}_slack_businessplus",
        "subscription": {
            "user_id": DEMO_USER_ID,
            "service_name": "Slack",
            "plan_type": "Business+",
            "amount": "15.00",
            "currency": "USD",
            "next_renewal_date": date_str(days_ahead(15)),
            "payment_status": "success",
            "email_type": "plan_upgrade_downgrade",
            "last_updated": days_ago(5),
            "email_count": 4,
            "failure_reason": None,
            "old_plan": "Pro",
            "new_plan": "Business+",
            "last_access_date": None,
        },
        "events": [
            event("billing_confirmation", "8.75",  days_ago(45), days_ahead(15)),
            event("billing_confirmation", "8.75",  days_ago(15), days_ahead(15)),
            event("plan_upgrade_downgrade",          "15.00", days_ago(5),  days_ahead(15),
                  old_plan="Pro", new_plan="Business+"),
        ],
    },
    # ─── 6. NOTION — Healthy, active ───
    {
        "doc_id": f"{DEMO_USER_ID}_notion_plus",
        "subscription": {
            "user_id": DEMO_USER_ID,
            "service_name": "Notion",
            "plan_type": "Plus",
            "amount": "10.00",
            "currency": "USD",
            "next_renewal_date": date_str(days_ahead(20)),
            "payment_status": "success",
            "email_type": "billing_confirmation",
            "last_updated": days_ago(10),
            "email_count": 7,
            "failure_reason": None,
            "old_plan": None,
            "new_plan": None,
            "last_access_date": None,
        },
        "events": [
            event("billing_confirmation", "10.00", days_ago(70), days_ahead(20)),
            event("billing_confirmation", "10.00", days_ago(40), days_ahead(20)),
            event("billing_confirmation", "10.00", days_ago(10), days_ahead(20)),
        ],
    },
    # ─── 7. GITHUB COPILOT — Healthy, recent renewal ───
    {
        "doc_id": f"{DEMO_USER_ID}_githubcopilot_individual",
        "subscription": {
            "user_id": DEMO_USER_ID,
            "service_name": "GitHub Copilot",
            "plan_type": "Individual",
            "amount": "10.00",
            "currency": "USD",
            "next_renewal_date": date_str(days_ahead(25)),
            "payment_status": "success",
            "email_type": "billing_confirmation",
            "last_updated": days_ago(5),
            "email_count": 4,
            "failure_reason": None,
            "old_plan": None,
            "new_plan": None,
            "last_access_date": None,
        },
        "events": [
            event("billing_confirmation", "10.00", days_ago(65), days_ahead(25)),
            event("billing_confirmation", "10.00", days_ago(35), days_ahead(25)),
            event("billing_confirmation", "10.00", days_ago(5),  days_ahead(25)),
        ],
    },
    # ─── 8. LINKEDIN LEARNING — Cancelled ───
    {
        "doc_id": f"{DEMO_USER_ID}_linkedinlearning_premiumcareer",
        "subscription": {
            "user_id": DEMO_USER_ID,
            "service_name": "LinkedIn Learning",
            "plan_type": "Premium Career",
            "amount": "39.99",
            "currency": "USD",
            "next_renewal_date": None,
            "payment_status": "cancelled",
            "email_type": "cancellation_confirmation",
            "last_updated": days_ago(7),
            "email_count": 5,
            "failure_reason": None,
            "old_plan": None,
            "new_plan": None,
            "last_access_date": date_str(days_ago(45)),
        },
        "events": [
            event("billing_confirmation", "39.99", days_ago(67), days_ahead(0)),
            event("billing_confirmation", "39.99", days_ago(37), days_ahead(0)),
            event("cancellation_confirmation",         "0.00",  days_ago(7),  None,
                  last_access_date=date_str(days_ago(45))),
        ],
    },
]


def write_data():
    print(f"Seeding Firestore for user: {DEMO_USER_ID}")
    print(f"Project: billsense-b1f1f")
    print(f"Time: {NOW.isoformat()}")
    print("─" * 60)

    sub_count = 0
    event_count = 0

    for scenario in SCENARIOS:
        doc_id = scenario["doc_id"]
        sub = scenario["subscription"]
        events = scenario["events"]

        db.collection("subscriptions").document(doc_id).set(sub)
        sub_count += 1
        print(f"✓ {sub['service_name']} ({sub['plan_type']}) — {sub['payment_status']}")

        for ev in events:
            db.collection("subscription_events").add({
                "user_id": DEMO_USER_ID,
                "service_name": sub["service_name"],
                **ev,
            })
            event_count += 1

    print("─" * 60)
    print(f"Done. {sub_count} subscriptions, {event_count} events.")
    print(f"\nUser ID: {DEMO_USER_ID}")
    print("View: https://console.firebase.google.com/project/billsense-b1f1f/firestore")


if __name__ == "__main__":
    if input("Type 'YES' to write demo data: ").strip() != "YES":
        print("Aborted.")
        sys.exit(0)
    write_data()
