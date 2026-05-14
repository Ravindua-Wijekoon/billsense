# BillSense Agentic Notification System — Phase 2

An autonomous AI agent that reasons over a user's subscription data and decides
what notifications (if any) to send. Built on Firebase Cloud Functions (Python
3.12) with Gemini 2.5 Flash via Vertex AI and native function calling.

## What it does

Given a `user_id`, the agent:

1. Reads the user's subscriptions and event history from Firestore.
2. Reasons over the data using the **ReAct pattern** — Thought → Action →
   Observation, repeated up to 8 times.
3. Considers prior notification history to avoid duplicates.
4. Self-reflects, then produces at most **3 notifications** prioritized by
   urgency (`high` / `medium` / `low`).
5. Persists every notification to the `notifications` collection.
6. Sends a real FCM push to the user's device (if a token is registered).
7. Logs the full reasoning trace to the `agent_runs` collection.

The agent is genuinely agentic: Gemini chooses which tools to call, in what
order, and when to stop. The orchestrator only enforces hard caps and schema
validation.

---

## Phase 1 Architecture (single-user HTTP trigger)

```
                    ┌─────────────────────────┐
                    │   trigger_agent (HTTP)  │
                    │       main.py           │
                    └────────────┬────────────┘
                                 │ POST {user_id}
                                 ▼
                    ┌─────────────────────────┐
                    │   run_agent(user_id)    │
                    │ agent_orchestrator.py   │
                    └────────────┬────────────┘
                                 │
              ┌──────────────────┼─────────────────────────┐
              ▼                  ▼                         ▼
      ┌──────────────┐   ┌──────────────┐         ┌──────────────────┐
      │ Gemini 2.5   │   │ ReAct Loop   │         │  Tool Registry   │
      │  Flash (VA)  │◀──┤  (max 8 it.) │────────▶│  agent_tools.py  │
      │  (function   │   │              │         │   (8 tools)      │
      │   calling)   │──▶│ Thought      │         └──────────────────┘
      └──────────────┘   │ Action       │                   │
                         │ Observation  │                   │ Firestore
                         │   ...        │                   │ queries
                         │ Final JSON   │                   ▼
                         └──────┬───────┘         ┌──────────────────┐
                                │                 │   Firestore      │
                                ▼                 │  subscriptions   │
                ┌──────────────────────────┐      │  subscription_   │
                │ notification_sender.py   │      │     events       │
                │  - save (pending→sent)   │─────▶│  notifications   │
                │  - send_fcm_push (real)  │      │  agent_runs      │
                └──────────────────────────┘      └──────────────────┘
```

---

## Phase 2 Architecture (scheduled multi-user trigger + real FCM)

```
  Cloud Scheduler ──────────────────────────────────────────────────────────┐
  (every 6 hours)                                                            │
                                                                             ▼
  manual_trigger_scheduled_run ──► _run_for_all_users() ◄── scheduled_agent_run
  (HTTP, dev/emulator only)               │                  (scheduler_fn)
  requires secret in body                 │
                                          │ for each user_id in users/
                                          ▼
                              ┌───────────────────────┐
                              │   run_agent(user_id)  │  ←── ReAct loop (same as Phase 1)
                              └───────────┬───────────┘
                                          │
                                          ▼
                              ┌───────────────────────┐
                              │    deliver_all(...)   │
                              └───────────┬───────────┘
                                          │
                        ┌─────────────────┴──────────────────┐
                        ▼                                     ▼
              save_notification_to_firestore        send_fcm_push(user_id, n, doc_id)
              notifications/{auto-id}                         │
              status: "pending"                               │ get_user_fcm_token()
                                                              │ users/{user_id}/fcm_token
                                                              │
                                              ┌───────────────┴────────────────┐
                                              │   firebase_admin.messaging     │
                                              │   .send(Message)               │
                                              └───────────┬────────────────────┘
                                                          │
                                          ┌───────────────┼───────────────┐
                                          ▼               ▼               ▼
                                       success      UnregisteredError  other error
                                    status="sent"   clear fcm_token   status=
                                    fcm_message_id  status=           "failed_to_push"
                                    sent_at         "failed_to_push"

                          All runs → scheduled_runs/{run_id} summary document
```

---

## The 8 tools the agent can call

| Tool | Purpose |
|---|---|
| `get_upcoming_renewals(days_ahead)` | Subscriptions renewing soon |
| `get_payment_failures(days_back)` | Recent failed payments |
| `get_engagement_signal(service_name)` | active / dormant / abandoned |
| `calculate_yearly_projection()` | Annual cost projection |
| `get_spending_trend(months)` | Up / down / flat with delta_pct |
| `detect_forgotten_subscriptions(...)` | Paying but not using |
| `get_notification_history(days_back)` | What we already alerted about |
| `get_trial_endings(days_ahead)` | Trials about to convert to paid |

## Hard caps (cost & safety)

- Max **8** reasoning iterations per run
- Max **3** final notifications per run
- Title ≤ 50 chars, body ≤ 150 chars
- Notifications deduped by `(service_name, notification_type)`

---

## Authentication

The agent uses Vertex AI for Gemini — no API key required. Authentication is handled
via Application Default Credentials (ADC) in both environments:

| Environment | Credential source |
|---|---|
| Cloud Functions (production) | Function's service account (automatic) |
| Local emulator | `gcloud auth application-default login` |

The Cloud Functions service account needs the **`roles/aiplatform.user`** role:

```bash
gcloud projects add-iam-policy-binding billsense-b1f1f \
  --member="serviceAccount:billsense-b1f1f@appspot.gserviceaccount.com" \
  --role="roles/aiplatform.user"
```

---

## Local testing (emulator)

### 1. Authenticate with Google Cloud (one-time setup)

```bash
gcloud auth application-default login
```

This writes ADC credentials that both the emulator and Vertex AI SDK will pick up.

### 2. Configure `.env`

```
OBJC_DISABLE_INITIALIZE_FORK_SAFETY=YES   # macOS only
NO_PROXY=*                                 # macOS only — prevents _scproxy segfault
GRPC_DNS_RESOLVER=native                   # macOS only — use OS DNS instead of c-ares
```

No API key needed — Vertex AI uses ADC.

### 3. Install dependencies

```bash
cd functions
source venv/bin/activate
pip install -r requirements.txt
```

### 4. Start the Firebase emulator

```bash
# from project root
firebase emulators:start --only functions
```

The emulator will print URLs for all registered functions:

```
✔  functions[us-central1-trigger_agent]: http function initialized (...)
✔  functions[us-central1-manual_trigger_scheduled_run]: http function initialized (...)
```

> `scheduled_agent_run` appears in function definitions but **will not fire** in the
> emulator — Cloud Scheduler only runs on deployed functions.

### 5a. Test single-user trigger (Phase 1 endpoint — still works)

```bash
curl -X POST \
  http://127.0.0.1:5001/billsense-b1f1f/us-central1/trigger_agent \
  -H "Content-Type: application/json" \
  -d '{"user_id": "bDtR2iyCFcWHwORRjkisir0h1T32"}'
```

### 5b. Set up a fake FCM token for error-path testing

```bash
cd functions && source venv/bin/activate
python setup_test_user_fcm.py bDtR2iyCFcWHwORRjkisir0h1T32
```

FCM will reject the fake token → `UnregisteredError` → notification status becomes
`"failed_to_push"` and `users/{uid}/fcm_token` is cleared. This proves the error
handling path works before you have a real device.

### 5c. Test the scheduled run (all users)

```bash
curl -X POST \
  http://127.0.0.1:5001/billsense-b1f1f/us-central1/manual_trigger_scheduled_run \
  -H "Content-Type: application/json" \
  -d '{"secret": "BILLSENSE_DEV_TRIGGER"}'
```

The response is the `scheduled_runs` summary document:
```json
{
  "run_id": "20260513T045350Z",
  "total_users": 2,
  "successful_users": 2,
  "failed_users": [],
  "total_notifications_generated": 3,
  "duration_seconds": 245.0
}
```

### 6. Verify FCM error handling

After running step 4b then 4a (or 4c):

```bash
# Check the notification doc status in Firestore Console, or query with:
python - <<'EOF'
import firebase_admin
from firebase_admin import credentials, firestore

if not firebase_admin._apps:
    firebase_admin.initialize_app(credentials.Certificate("serviceAccount.json"))

db = firestore.client()
docs = (
    db.collection("notifications")
    .where("user_id", "==", "bDtR2iyCFcWHwORRjkisir0h1T32")
    .order_by("created_at", direction="DESCENDING")
    .limit(5)
    .stream()
)
for d in docs:
    data = d.to_dict()
    print(d.id, data.get("status"), data.get("fcm_error"))
EOF
```

Expected: `status = "failed_to_push"`, `fcm_error` contains the UnregisteredError message.

---

## Production deployment

> **Requires Firebase Blaze (pay-as-you-go) plan** for:
> - Outbound network calls from Cloud Functions (Vertex AI / Gemini)
> - Cloud Scheduler (scheduled_agent_run trigger)
> - FCM sends beyond free quota

### Pre-deploy: grant Vertex AI access to the Cloud Functions service account

```bash
gcloud projects add-iam-policy-binding billsense-b1f1f \
  --member="serviceAccount:billsense-b1f1f@appspot.gserviceaccount.com" \
  --role="roles/aiplatform.user"
```

### Deploy (exclude the dev-only endpoint)

```bash
firebase deploy --only functions:trigger_agent,functions:scheduled_agent_run
```

Cloud Scheduler will automatically register `scheduled_agent_run` to run every 6 hours.

### Auth gate before deploying

`trigger_agent` and `manual_trigger_scheduled_run` have **no Firebase Auth check**.
Add one before deploying:

```python
# In trigger_agent / manual_trigger_scheduled_run:
auth_header = req.headers.get("Authorization", "")
if not auth_header.startswith("Bearer "):
    return https_fn.Response(json.dumps({"error": "unauthorized"}), status=401, ...)
# verify token with firebase_admin.auth.verify_id_token(token)
```

---

## Firestore schemas

### `agent_runs/{auto-id}`
```
user_id, started_at, completed_at,
thoughts: [{iteration, text, ...}],
actions: [{iteration, tool, args}],
observations: [{iteration, tool, result}],
final_notifications: [...],
iteration_count, duration_ms, compute_duration_ms, wall_duration_ms,
gemini_call_count, success: bool, error: str | null
```

### `notifications/{auto-id}`
```
user_id, service_name, title, body,
priority, notification_type, reasoning, deep_link,
created_at, status, feedback,
sent_at,         # timestamp — populated on successful FCM send
fcm_message_id,  # string    — FCM response id
fcm_error        # string    — error message if push failed
```

### `scheduled_runs/{run_id}`
```
run_id,           # timestamp-based e.g. "20260513T045350Z"
started_at, completed_at,
total_users, successful_users,
failed_users: [{user_id, error}],
total_notifications_generated,
duration_seconds
```

### `users/{user_id}` (relevant fields)
```
fcm_token: string | null   # set by Flutter app on login; cleared on UnregisteredError
```

---

## Notes & caveats

- **Spark plan** restricts outbound network — Vertex AI calls from deployed functions
  require Blaze. Local emulator runs are unaffected.
- **macOS emulator crashes** — set `OBJC_DISABLE_INITIALIZE_FORK_SAFETY=YES`,
  `NO_PROXY=*`, and `GRPC_DNS_RESOLVER=native` in `.env` to avoid fork-related segfaults.
- **`serviceAccount.json`** — required for local Firestore runs. Never commit to git.
- **Vertex AI billing** — billed through Google Cloud (covered by $300 free trial credit).
  No separate AI Studio API key needed.
- **Sequential user processing** — the scheduled function runs users in series.
  With the 2s inter-iteration delay and ~6 Gemini calls per user, each user takes ~15–25s.
  Adjust `ITERATION_DELAY_SECONDS` in `agent_orchestrator.py` if your user count grows.
- **Phase 3** — Flutter app will call `FirebaseMessaging.instance.getToken()` and
  write the real token to `users/{uid}/fcm_token` on login. Once that is live,
  FCM pushes will reach real devices.
