"""
Set a placeholder FCM token on a test user to exercise the Phase 2 push path.

Usage:
    python setup_test_user_fcm.py [user_id]

Default user_id: bDtR2iyCFcWHwORRjkisir0h1T32

What this proves:
    1. get_user_fcm_token() successfully reads the token.
    2. send_fcm_push() builds and attempts to send a real FCM message.
    3. FCM rejects the fake token with UnregisteredError.
    4. The handler clears users/{user_id}/fcm_token → None.
    5. The notification doc is updated to status="failed_to_push".

This is the intended test path — we want to see the error handling work,
not a successful delivery (which requires a real device token from the app).
"""

import sys
import firebase_admin
from firebase_admin import credentials, firestore

DEFAULT_USER_ID = "bDtR2iyCFcWHwORRjkisir0h1T32"
FAKE_TOKEN = "TEST_TOKEN_NO_REAL_DEVICE"


def main() -> None:
    user_id = sys.argv[1] if len(sys.argv) > 1 else DEFAULT_USER_ID

    if not firebase_admin._apps:
        cred = credentials.Certificate("serviceAccount.json")
        firebase_admin.initialize_app(cred)

    db = firestore.client()
    db.collection("users").document(user_id).set(
        {"fcm_token": FAKE_TOKEN},
        merge=True,   # preserve all other fields on the document
    )

    print(f"✓ Set users/{user_id}/fcm_token = {FAKE_TOKEN!r}")
    print()
    print("Expected behaviour when trigger_agent runs next:")
    print("  1. FCM rejects the token → UnregisteredError")
    print("  2. users/{user_id}/fcm_token is set to None")
    print("  3. notification status → 'failed_to_push'")
    print("  4. delivery result: {'sent': false, 'reason': 'invalid_token'}")
    print()
    print("To reset the token for another test run:")
    print(f"  python setup_test_user_fcm.py {user_id}")


if __name__ == "__main__":
    main()
