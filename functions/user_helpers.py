"""User profile helpers — reads from users/{user_id} in Firestore."""

from __future__ import annotations

from agent_tools import _get_db


def get_user_fcm_token(user_id: str) -> str | None:
    """Return the FCM registration token for a user, or None if absent/invalid.

    Returns None when:
    - users/{user_id} document does not exist
    - fcm_token field is missing, null, or not a string
    - Any Firestore read error
    """
    try:
        doc = _get_db().collection("users").document(user_id).get()
        if not doc.exists:
            print(f"[user_helpers] users/{user_id} not found")
            return None
        token = doc.to_dict().get("fcm_token")
        if not token or not isinstance(token, str):
            return None
        return token
    except Exception as e:
        print(f"[user_helpers] failed to read fcm_token for {user_id}: {e}")
        return None


def get_all_user_ids() -> list[str]:
    """Return all document IDs from the users collection.

    Used by the scheduled function to fan out agent runs across all users.
    Returns an empty list on any error rather than crashing the caller.
    """
    try:
        docs = _get_db().collection("users").stream()
        return [doc.id for doc in docs]
    except Exception as e:
        print(f"[user_helpers] failed to list users: {e}")
        return []
