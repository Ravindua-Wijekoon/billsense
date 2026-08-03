# BillSense

A cross-platform Flutter app that reads a user's Gmail inbox and turns billing emails into a live, structured view of their subscriptions — renewals, failed payments, forgotten trials — with an on-device ML pipeline for privacy and a server-side AI agent for proactive alerts.

## How it works

1. **Sign in** with Google (`gmail.readonly` scope) and Firebase Auth.
2. **Sync** pulls recent inbox messages and runs each one through an on-device pipeline:
   - **Classify** — a quantized DistilBERT ONNX model decides if the email is billing-related.
   - **Sanitize** — a NER model (+ regex) strips PII (names, emails, phone numbers, cards, addresses) before anything leaves the device.
   - **Extract** — the sanitized text is sent to a hosted BERT extraction API, which returns structured fields (service name, amount, currency, renewal date, plan type, payment status).
3. **Store** — extracted subscriptions and billing events are written to Firestore, keyed by the user's Google account id.
4. **Notify** — two independent layers watch for things worth telling the user about:
   - An **instant rule-based layer** reacts immediately to single events (e.g. a payment just failed).
   - A **reasoning AI agent** runs every 6 hours per user, calling read-only data tools (upcoming renewals, payment failures, engagement, spend trend, forgotten subscriptions, trial endings) to decide what's worth a push notification, capped at 3 alerts per run.
5. **Review** — the app shows a dashboard, per-subscription detail, a notifications inbox, and an audit log of everything the app has done on the user's behalf.

See [docs/agentic_ai_workflow.md](docs/agentic_ai_workflow.md) and [docs/agentic_ai_contributions.md](docs/agentic_ai_contributions.md) for the agent design, and [docs/evaluation_explained.md](docs/evaluation_explained.md) for measured accuracy/latency numbers across the whole pipeline.

## Architecture Overview

```
┌────────────────────────────────────────────────────────────────────────────┐
│                                Flutter App                                 │
│                    (Android · iOS · macOS · Windows · Linux · Web)         │
├────────────────────────────────────────────────────────────────────────────┤
│  Screens: Onboarding · Dashboard · Subscription Detail · Notifications ·   │
│           Sync · Settings · Audit Log · Export Summary · Pipeline Debug   │
├────────────────────────────────────────────────────────────────────────────┤
│                              On-device pipeline                            │
│   GmailService → SyncService → ClassificationService (ONNX DistilBERT)    │
│                              → SanitizationService (NER + regex)          │
│                              → ExtractionService (hosted BERT API)        │
├────────────────────────────────────────────────────────────────────────────┤
│  Support services: FirestoreService · AuditLogService · FcmTokenService · │
│                     NotificationBannerService · ExportService            │
└───────────────────────┬──────────────────────────────────┬────────────────┘
                        │                                  │
                        ▼                                  ▼
          ┌─────────────────────────┐          ┌────────────────────────────┐
          │   Google / Gmail API    │          │  Firebase (Auth, Firestore,│
          │   (OAuth, read-only)    │          │  Cloud Messaging)          │
          └─────────────────────────┘          └──────────────┬─────────────┘
                                                                │
                                                                ▼
                                              ┌───────────────────────────────┐
                                              │   Cloud Functions (Python)    │
                                              │  - Agent orchestrator (ReAct) │
                                              │  - Agent tools (8, read-only) │
                                              │  - Instant notification layer │
                                              │  - Extraction API client      │
                                              └───────────────────────────────┘
```

## Tech Stack

| Layer | Technology |
|-------|------------|
| Framework | Flutter (Dart) |
| UI Design | Material Design 3, Google Fonts (Space Grotesk / Inter) |
| Authentication | Google Sign-In + Firebase Auth (OAuth 2.0) |
| Email API | Gmail API v1 (Read-Only) |
| Local storage | SharedPreferences, flutter_secure_storage |
| Background sync | Workmanager |
| On-device ML | ONNX Runtime — DistilBERT classifier + NER sanitizer, both INT8-quantized |
| Cloud data | Firebase (Firestore, Auth, Cloud Messaging) |
| Backend | Python Cloud Functions — extraction API client, agent orchestrator, instant notifications |
| Push notifications | Firebase Cloud Messaging + flutter_local_notifications |

## Key Features

- **Gmail Integration** — read-only access to the inbox via the Gmail API, with incremental (watermark-based) and full sync.
- **On-device privacy pipeline** — classification and PII sanitization run entirely on-device; only sanitized text is sent to the extraction API.
- **Structured subscription tracking** — service name, amount, currency, renewal date, plan type, and payment status per subscription.
- **Two-tier notifications** — instant rule-based alerts for single events, plus a scheduled reasoning agent (every 6 hours) for pattern-based insights (forgotten subscriptions, spend trends, trial endings).
- **Audit log** — every sign-in, sync, and agent action is recorded and viewable in-app.
- **Dataset export** — export processed emails as raw/sanitized dataset pairs for offline analysis.
- **Cross-platform** — single Flutter codebase for 6 platforms.

## Project Structure

```
billsense/
├── lib/
│   ├── main.dart                 # App entry point, sign-in flow, Gmail service
│   ├── background_sync_task.dart # Workmanager background sync entrypoint
│   ├── email_cleaner.dart        # Email body cleanup helpers
│   ├── export_service.dart       # Dataset export (raw + sanitized)
│   ├── models/                   # Subscription, notification models
│   ├── screens/                  # Dashboard, sync, notifications, settings, audit log, ...
│   ├── services/                 # Sync, classification, sanitization, extraction, Firestore, FCM, audit log
│   └── widgets/
├── functions/                    # Python Cloud Functions
│   ├── main.py                   # HTTPS/scheduled entry points
│   ├── agent_orchestrator.py      # ReAct reasoning loop for the AI agent
│   ├── agent_tools.py             # 8 read-only data tools the agent can call
│   ├── instant_notifications.py   # Rule-based single-event alerts
│   └── notification_sender.py     # FCM delivery
├── evaluation/                   # Accuracy/latency experiments + results
├── docs/                         # Architecture, agent design, and evaluation write-ups
├── android/ ios/ macos/ windows/ linux/ web/   # Platform code
├── test/                         # Unit & widget tests
└── pubspec.yaml
```

## Getting Started

### Prerequisites

- Flutter SDK (^3.10.7)
- A Firebase project (Auth, Firestore, Cloud Messaging) — run `flutterfire configure` to generate `lib/firebase_options.dart` and place `GoogleService-Info.plist` (iOS) / `google-services.json` (Android)
- A Google Cloud project with the Gmail API enabled and OAuth 2.0 credentials
- Python 3 environment for `functions/` if working on the backend (see `functions/requirements.txt`)

### Installation

1. Clone the repository
2. Install dependencies:
   ```bash
   flutter pub get
   ```
3. Copy `.env.example` to `.env` and fill in runtime config (e.g. extraction API URL)
4. Configure Google Sign-In and Firebase for your platform
5. Run the app:
   ```bash
   flutter run
   ```

## Security & Privacy

- **Read-Only Access**: the app only requests the `gmail.readonly` scope.
- **No credential storage**: OAuth tokens are managed by platform-native Google Sign-In; Firebase Auth handles the session.
- **On-device sanitization**: PII is classified and stripped on-device before any text is sent to the extraction API — raw email content never leaves the phone.
- **Auditable**: sign-ins, syncs, and agent decisions are all logged and visible to the user in the audit log screen.
