# BillSense Agentic Notification System — Phase 1

An autonomous AI agent that reasons over a user's subscription data and decides
what notifications (if any) to send. Built on Firebase Cloud Functions (Python
3.12) with Gemini 2.5 Flash and native function calling.

## What it does

Given a `user_id`, the agent:

1. Reads the user's subscriptions and event history from Firestore.
2. Reasons over the data using the **ReAct pattern** — Thought → Action →
   Observation, repeated up to 8 times.
3. Considers prior notification history to avoid duplicates.
4. Self-reflects, then produces at most **3 notifications** prioritized by
   urgency (`high` / `medium` / `low`).
5. Persists every notification to the `notifications` collection
   (`status="pending"`).
6. Logs the full reasoning trace to the `agent_runs` collection.

The agent is genuinely agentic: Gemini chooses which tools to call, in what
order, and when to stop. The orchestrator only enforces hard caps and schema
validation.

## Architecture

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
      │   Flash      │◀──┤  (max 8 it.) │────────▶│  agent_tools.py  │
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
                │  - save (pending)        │─────▶│  notifications   │
                │  - send_fcm_push (stub)  │      │  agent_runs      │
                └──────────────────────────┘      └──────────────────┘
```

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

## Local testing

### 1. Add your Gemini API key

Edit `functions/.env`:

```
GEMINI_API_KEY=your-actual-key-here
```

Get a key at <https://aistudio.google.com/apikey>.

### 2. Install dependencies

```bash
cd functions
source venv/bin/activate
pip install -r requirements.txt
```

### 3. Start the Firebase emulator

```bash
# from project root
firebase emulators:start --only functions
```

Watch for the line printing the function URL, typically:

```
http://127.0.0.1:5001/billsense-b1f1f/us-central1/trigger_agent
```

### 4. Trigger the agent

```bash
curl -X POST \
  http://127.0.0.1:5001/billsense-b1f1f/us-central1/trigger_agent \
  -H "Content-Type: application/json" \
  -d '{"user_id": "demo_user_001"}'
```

The response includes the full ReAct trace: `thoughts`, `actions`,
`observations`, `final_notifications`, `iteration_count`, `duration_ms`.

### 5. Inspect persisted state

In the Firebase Console:
- `agent_runs/` — one document per run with the full trace
- `notifications/` — pending notifications produced by the run

## Firestore schemas this code writes

### `agent_runs/{auto-id}`
```
user_id, started_at, completed_at,
thoughts: [{iteration, text, ...}],
actions: [{iteration, tool, args}],
observations: [{iteration, tool, result}],
final_notifications: [...],
iteration_count, duration_ms,
success: bool, error: str | null
```

### `notifications/{auto-id}`
```
user_id, service_name, title, body,
priority, notification_type, reasoning,
created_at, status: "pending", feedback: null
```

## Phase 2 (planned, NOT in this code)

- Replace HTTP trigger with `pubsub.schedule("every day 09:00")`
- Implement real FCM delivery in `send_fcm_push` (resolve user_id → device token, dispatch)
- Auth gate on the HTTP endpoint (currently open — emulator-only)
- Notification feedback loop (mark `clicked` / `dismissed`, learn from it)

## Notes & caveats

- Firebase **Spark plan** restricts outbound network calls in some contexts. The
  Gemini API call from inside a Cloud Function may require the Blaze plan to
  succeed in production — local emulator runs are unaffected.
- The HTTP endpoint has no auth in Phase 1. Do **not** deploy as-is.
- `serviceAccount.json` is required for tools to access Firestore from outside
  the Firebase runtime (e.g., during local emulator runs that bypass admin auto-init).
