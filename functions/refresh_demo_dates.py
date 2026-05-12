"""
Refresh subscription renewal dates for user bDtR2iyCFcWHwORRjkisir0h1T32
so they are relative to today. Makes the agent's reasoning produce
realistic results based on current dates.
"""

import firebase_admin
from firebase_admin import credentials, firestore
from datetime import datetime, timedelta, timezone

cred = credentials.Certificate("serviceAccount.json")
if not firebase_admin._apps:
    firebase_admin.initialize_app(cred)

db = firestore.client()

USER_ID = "bDtR2iyCFcWHwORRjkisir0h1T32"
NOW = datetime.now(timezone.utc)


def days_ahead(n):
    return (NOW + timedelta(days=n)).strftime("%Y-%m-%d")


# Date refresh plan — each service gets a meaningful scenario
DATE_UPDATES = {
    "Netflix": {
        "next_renewal_date": days_ahead(1),  # Renews tomorrow — renewal reminder
        "payment_status": "success",
    },
    "Spotify": {
        "next_renewal_date": days_ahead(25),  # Future renewal but currently failed
        "payment_status": "failed",  # Keep payment failure
    },
    "Adobe Creative Cloud": {
        "next_renewal_date": days_ahead(2),  # Trial ends in 2 days — urgent
        "payment_status": "trial",
    },
    "Audible": {
        "next_renewal_date": days_ahead(8),  # Renews next week — not urgent
        "payment_status": "success",
    },
    "GitHub Copilot": {
        "next_renewal_date": days_ahead(20),  # Healthy
        "payment_status": "success",
    },
    "Notion": {
        "next_renewal_date": days_ahead(15),  # Healthy
        "payment_status": "success",
    },
    "Slack": {
        "next_renewal_date": days_ahead(12),  # Healthy
        "payment_status": "success",
    },
}


def refresh():
    print(f"Refreshing subscriptions for user: {USER_ID}")
    print(f"Today's date: {NOW.strftime('%Y-%m-%d')}")
    print("─" * 60)

    subs = db.collection("subscriptions").where(
        "user_id", "==", USER_ID
    ).stream()

    updated_count = 0
    skipped = []

    for sub_doc in subs:
        sub = sub_doc.to_dict()
        service = sub.get("service_name")

        if service in DATE_UPDATES:
            update = DATE_UPDATES[service]
            update["last_updated"] = NOW
            db.collection("subscriptions").document(sub_doc.id).update(update)
            print(
                f"✓ {service} ({sub.get('plan_type', 'N/A')}) → "
                f"renewal={update['next_renewal_date']}, "
                f"status={update['payment_status']}"
            )
            updated_count += 1
        else:
            skipped.append((service, sub_doc.id))

    print("─" * 60)
    print(f"Updated {updated_count} subscriptions.")

    if skipped:
        print(f"\nSkipped (not in update plan):")
        for service, doc_id in skipped:
            print(f"  - {service} (doc: {doc_id})")
        print("\nThese were left alone — likely the old Netflix duplicate or cancelled subs.")


if __name__ == "__main__":
    response = input("Type 'YES' to refresh subscription dates: ").strip()
    if response != "YES":
        print("Aborted.")
    else:
        refresh()
