# BillSense — Complete A-Z Workflow Story

> A narrative walkthrough of the entire system, from cold launch to AI alerts.
> Kept in sync with the code in `lib/` (Flutter app) and `functions/` (Python Cloud Functions).

---

## Chapter 1 — The App Starts

You launch BillSense. The OS calls `main()` in [lib/main.dart](../lib/main.dart). Before the first screen appears, the app initializes, in order:

1. **Native splash preserved** — the OS splash is held on screen (`FlutterNativeSplash.preserve`) so it doesn't flash by, then handed off to a responsive Flutter splash that scales the logo to the device.
2. **Runtime config** — `dotenv.load('.env')` loads optional config such as `EXTRACTION_API_URL`. Non-fatal if missing; services fall back to built-in defaults.
3. **Firebase** (`Firebase.initializeApp`) — connects Firestore, Auth, and Messaging.
4. **WorkManager** (`Workmanager().initialize`) — registers the background-sync entry point so the OS can wake the app even when it's closed.
5. **Local Notifications** (`NotificationService.initialize`) — sets up Android/iOS local-notification channels and permissions.

Only then does `runApp(BillSenseApp(...))` paint the first screen.

## Chapter 2 — The Welcome Screen

You land on `WelcomeScreen`. While the splash is still up, it silently calls `GmailService.signInSilently()` (`GoogleSignIn.signInSilently()`).

- **Returning user** — if a valid session is restored, you skip straight into the app (Chapter 5).
- **First time / expired** — the silent attempt fails quietly, the splash drops, and the hero screen with the **"Continue with Google"** button is revealed.

## Chapter 3 — Google OAuth Sign-In

You tap "Continue with Google." `GmailService.signIn()` runs:

1. Opens the Google Sign-In dialog requesting scope **`gmail.readonly`** (with a configured `serverClientId`).
2. Explicitly re-requests the Gmail scope (`requestScopes`) to avoid platform quirks.
3. Exchanges the Google token for a `GoogleAuthCredential` and calls `FirebaseAuth.signInWithCredential()` so Firestore security rules see `request.auth`. (Best-effort — Gmail access still works even if this step fails.)

**The canonical user key is the Google account id (`account.id`)** — *not* the Firebase uid. It's stable across devices and available immediately after sign-in, so every Firestore document is keyed on it consistently.

Then, still in `_goToInbox()`:

- `AuditLogService.log(signIn)` writes a `user.signed_in` event to `audit_logs`.
- **`registerBackgroundSync(accountId)`** is called *here, at sign-in* — WorkManager now has your user id and will run background sync every 15 minutes.
- `FirestoreService.hasCompletedOnboarding(accountId)` decides whether you go to onboarding or straight to the main shell.

## Chapter 4 — Onboarding (First-Time Only)

If onboarding isn't complete, you're routed to `OnboardingScreen` — three pages:

**Page 1 — What Is BillSense:** Explains it reads your Gmail to detect subscription billing emails and track renewals, failed payments, and forgotten subscriptions.

**Page 2 — Privacy Guarantee:** Explains that PII is stripped on-device before any text leaves the phone; raw email content never hits an external server.

**Page 3 — Terms & Conditions:** You must scroll within 40px of the bottom (tracked via a `ScrollController`) before the "Accept" button unlocks.

On Accept (`_acceptTerms`):

- A **`users/{accountId}`** doc is created/merged with `uid`, `email`, `display_name`, `photo_url`, `registered_at`, `terms_accepted: true`, `onboarding_completed: true`.
- A **welcome notification** is written to the `notifications` collection.
- `AuditLogService` logs `termsAccepted` (terms_version v1.0) and `onboardingCompleted`.
- You navigate to `MainShell`.

## Chapter 5 — The Main App Shell Loads

`MainShell` is the persistent scaffold for the rest of your session. Its `initState()`:

1. **Registers navigation callbacks** (`onSwitchTab`, `onPushSubscriptionDetail` in [app_keys.dart](../lib/app_keys.dart)) so services can drive tab switches and route pushes without a circular import back to `main.dart`.
2. **Registers your FCM token** — `FcmTokenService.registerToken()` requests push permission, fetches the device FCM token, and writes it to the `fcm_token` field on `users/{accountId}`. It also starts an `onTokenRefresh` listener. (Safe-fails on iOS Simulator / no-APNs — see Chapter 9.)
3. **Starts the in-app banner listener** — `NotificationBannerService.startListening()` opens a real-time Firestore listener (Chapter 9).
4. **Registers an `AppLifecycleListener`** — every time the app returns to the foreground (`onResume`), a silent sync runs.
5. **Starts a 15-minute `Timer.periodic`** — runs a silent sync while the app is open.
6. **Schedules the first sync** — after a 10-second delay (to let the UI settle), the first silent sync fires.

The bottom navigation bar has 4 tabs: **Dashboard, Inbox, Alerts, Profile**. (The Alerts icon carries an unread badge.)

## Chapter 6 — The Sync Pipeline (The Heart of the App)

There are **two ways the pipeline runs**, sharing the same `SyncService` logic:

| Mode | Method | Trigger | UI |
|---|---|---|---|
| **Silent / incremental** | `silentSync()` → `Future<SilentSyncResult>` | 10s startup, 15-min timer, app resume, background WorkManager, "Sync Now" buttons | None (snackbar on completion) |
| **Full re-sync (streaming)** | `sync()` → `Stream<SyncProgress>` | Dashboard **"Full re-sync"** button (`SyncScreen`, `fullSync: true`) | Live per-email progress log |

Both run the same stages below. Constants: up to **100** emails per sync (`_maxEmails`), fetched/processed in **chunks of 5** (`_chunkSize`).

### Stage 1 — Initialize Models

Two on-device ML assets are loaded in parallel (`ClassificationService.initialize()` + `SanitizationService.load()`):

- `assets/models/subscription_classifier.onnx` — DistilBERT INT8 email classifier (~64 MB)
- `assets/models/ner_sanitizer/ner_sanitization_model.onnx` — DistilBERT INT8 NER model for PII masking (~63 MB)
- `assets/tokenizer.json` — the classifier's WordPiece vocab (bert-base-uncased)
- `assets/models/ner_sanitizer/vocab.txt` — the NER model's WordPiece vocab

> The `.onnx` files are gitignored (GitHub blocks >100 MB); see [assets/models/README.md](../assets/models/README.md) for how to drop them in.

### Stage 2 — Fetch Gmail Email IDs

`SyncService` lists up to 100 message IDs from `INBOX`.

- **Incremental:** queries Gmail with `q=after:{epoch}`, where the epoch comes from `last_sync_timestamp` in `SharedPreferences`.
- **Full re-sync:** no date filter — the 100 most recent regardless of date.

The IDs are **reversed to oldest→newest** so repeated Firestore upserts converge on the latest state.

### Stage 3 — Skip Already-Processed Emails (Cross-Device Dedup)

Before processing, `FirestoreService.getProcessedEmailIds(userId)` reads every `raw_email_id` already stored in `subscription_events`. Any Gmail message already handled — **by this or any other device** — is skipped, so re-syncs never create duplicate records.

### Stage 4 — Download & Clean Email Bodies

For each chunk of 5 IDs, the full message is downloaded. For each email:

- The `Subject` header is extracted.
- The body is found recursively through MIME parts (`text/plain` preferred, `text/html` fallback), Base64-URL decoded.
- The body is **cleaned** by `preprocessEmailBody()` (`SyncService._cleanBody`) — this matches the `body_sanitized` shape the extraction model was trained on. It strips HTML/`<style>`/`<script>`/comments, decodes HTML entities and quoted-printable artifacts, removes zero-width / invisible Unicode (e.g. U+034F spacers that senders stuff into preheaders to waste BERT tokens), drops URLs, and peels off forwarded headers, quoted replies, signatures, and unsubscribe/footer boilerplate.
- Combined model input: **`"SUBJECT: {subject}\n{cleanedBody}"`**.

### Stage 5 — Classification

`ClassificationService.isSubscription()`:

1. **Tokenize** the cleaned model input with `TokenizerService` (new to tokenization? see [Appendix A](#appendix-a--what-is-tokenization-plain-english); exact algorithm in [Appendix B](#appendix-b--tokenization-preprocessing)) → `input_ids` + `attention_mask`, fixed at **256 tokens**.
2. Run the ONNX DistilBERT classifier → logits for 2 classes `[non_subscription, subscription]`.
3. The email proceeds iff `logit_subscription > logit_non_subscription`. (The detailed debug path also computes softmax confidence, but the gate is a direct logit comparison.)

Most emails — newsletters, personal mail, promotions — are discarded here.

### Stage 6 — Sanitization (Two-Layer PII Scrubbing)

Before any text leaves the device, `SanitizationService.sanitize()` runs:

**6a — Regex masking:** email addresses → `[EMAIL]`, URLs → `[URL]`, 16-digit cards → `[CARD]`, partial-card refs ("ending in 1234") → `[CARD_LAST4]`, phone numbers → `[PHONE]`, UK postcodes & US ZIPs → `[POSTCODE]`.

**6b — NER model masking:** the regex-cleaned text is tokenized the same way (same `TokenizerService`, but loading the NER model's own `vocab.txt` — see [Appendix B](#appendix-b--tokenization-preprocessing)), keeping the **character offset mapping** per token. It goes through the ONNX INT8 NER model, which emits per-token logits of shape `[1, 256, 11]` over 11 BIO labels (`O`, `B/I-PERSON`, `B/I-EMAIL`, `B/I-PHONE`, `B/I-CARD`, `B/I-ADDRESS`). Argmax → per-token label; BIO spans are reconstructed from the offset mapping, then replaced **end-to-start** (to keep offsets valid): `PERSON→[NAME]`, `EMAIL→[EMAIL]`, `PHONE→[PHONE]`, `CARD→[CARD]`, `ADDRESS→[ADDRESS]`.

> "Hi John, your Netflix payment of $15.49 was charged to Mastercard ending 4242 at 123 Main St" becomes "Hi [NAME], your Netflix payment of $15.49 was charged to [CARD_LAST4] at [ADDRESS]." The service name, amount, currency, and dates — the fields the app needs — are preserved.

### Stage 7 — Field Extraction (Cloud Run BERT Service)

`ExtractionService.extract()` POSTs the **sanitized** text to **`{EXTRACTION_API_URL}/extract`** — a fine-tuned BERT extraction service on **Google Cloud Run** (default `https://billsense-extraction-…run.app`, overridable via `.env`). A 30-second timeout absorbs Cloud Run cold starts (~7–10 s).

It returns structured fields, preferring normalized variants:

- `SERVICE_NAME`, `PLAN_TYPE` (and `OLD_PLAN` / `NEW_PLAN` for plan changes)
- `AMOUNT_normalized` (a number) / `CURRENCY_normalized` / `RENEWAL_DATE_normalized` / `LAST_ACCESS_DATE_normalized`
- `EMAIL_TYPE`, `PAYMENT_STATUS`, optional `FAILURE_REASON`

**`EMAIL_TYPE` uses a snake_case taxonomy** (the canonical vocabulary shared with the server): `payment_failure`, `billing_confirmation`, `renewal_reminder`, `free_trial_ending`, `cancellation_confirmation`, `subscription_confirmation`, `plan_upgrade_downgrade`, `payment_method_update`, `refund_confirmation`, `promotional_discount`.

If the server omits `EMAIL_TYPE` or `PAYMENT_STATUS`, a small **local inference layer** fills them in by keyword-matching the subject + sanitized text (`declined`, `trial`, `cancel`, `renew`, `invoice`, …), emitting the *same* snake_case values so downstream layers behave identically.

If the API is unreachable or returns non-200, an `ApiUnavailableException` is thrown and that email is **skipped** (surfaced in the UI on a full re-sync). There is no local extraction fallback — the API is required.

### Stage 8 — Save to Firestore

If `SERVICE_NAME` is non-empty, two writes happen in parallel:

**Write 1 — Upsert the Subscription** (`subscriptions/{userSlug}_{serviceSlug}`): a transaction reads the current `email_count`, then merges fields (`SetOptions(merge: true)` so an email that omits a field doesn't erase it). It increments `email_count`. A **`manually_marked_paid` guard** prevents an old re-processed `payment_failure` from reverting a status the user manually marked as paid.

**Write 2 — Append the Event** (`subscription_events/{userSlug}_{emailIdSlug}`): the same fields plus `raw_email_id` and `processed_at`. The **deterministic doc id (built from the Gmail message id)** is what makes the cross-device dedup in Stage 3 work. Creating this doc is also what fires the **instant notification layer** (Chapter 9).

### Stage 9 — Complete

`last_sync_timestamp` is written to `SharedPreferences`. A streaming sync yields a final `SyncProgress(isComplete: true)` with counts and the detected list; a silent sync returns a `SilentSyncResult`, and if it found anything, `MainShell` shows a "*N* new subscription(s) detected" snackbar next time you're in the app.

## Chapter 7 — The Dashboard

`DashboardScreen` reads `FirestoreService.subscriptionsStream(userId)` in real time, so it updates the instant a subscription is upserted — no reload.

What you see:

- **Monthly Spend** — totalled per currency (primary currency highlighted).
- **Upcoming Renewals** — `next_renewal_date` within 7 days.
- **Failed Payments** — `payment_status == 'failed'` (and not manually marked paid).
- **Subscription cards** — service, plan, amount, currency, renewal date, colored status badge.
- **"Full re-sync"** button → opens `SyncScreen` (streaming pipeline with the live per-email log). **"Sync Now"** runs a silent incremental sync.

Tapping a card opens `SubscriptionDetailScreen` — all extracted fields, the full chronological event history, and a **"Mark as paid"** action that flips a failed payment to success, sets the sticky `manually_marked_paid` guard, and injects a user-authored `billing_confirmation` event into the timeline.

## Chapter 8 — The Inbox Tab

`EmailListScreen` is a read-only Gmail viewer. It lazy-loads your inbox **20 emails at a time** (infinite scroll, up to ~500), shows sender / subject / snippet / relative time, and auto-refreshes every 60 seconds (merging new mail at the top).

Tapping an email opens `EmailDetailScreen`, which renders the original HTML body in a self-sizing WebView (just like a mail client; links open in the system browser). The header also offers **Export Dataset** (`ExportService`) which packages emails as ML-training datasets to your Downloads folder.

## Chapter 9 — The Alerts Tab (Two-Tier AI Notifications)

BillSense has a **two-tier notification architecture**, both implemented as Firebase Cloud Functions in [functions/](../functions/) (region `us-central1`).

### Tier 1 — Instant Layer (event-driven, zero reasoning)

`on_new_subscription_event` ([functions/main.py](../functions/main.py)) is a **Firestore trigger** that fires the moment a `subscription_events` doc is created. [instant_notifications.py](../functions/instant_notifications.py) maps that single email's `email_type` to **at most one push, immediately**:

| email_type | Instant alert | Priority |
|---|---|---|
| `payment_failure` | "Payment Failed" | high |
| `free_trial_ending` | "Trial Ending Soon" | high |
| `subscription_confirmation` | "New Subscription Detected" | low |
| `cancellation_confirmation` | "Subscription Cancelled" | low |
| `plan_upgrade_downgrade` | "Plan Changed" | low |
| `billing_confirmation` | "Payment Received" | low |
| `payment_method_update` / `refund_confirmation` | corresponding low alert | low |
| `renewal_reminder` | *(intentionally NOT here — owned by the smart agent)* | — |
| `promotional_discount` / unknown | *(skipped silently)* | — |

A 2-hour dedup window (`notification_history` collection) suppresses repeats of the same `(user, service, email_type)`.

### Tier 2 — Smart Agent (scheduled, reasoning over patterns)

`scheduled_agent_run` runs **every 6 hours** via Cloud Scheduler across all users (also triggerable on demand via HTTPS endpoints `trigger_agent` / `manual_trigger_scheduled_run`). [agent_orchestrator.py](../functions/agent_orchestrator.py) drives a **ReAct loop** with **Gemini 2.5 Flash via Vertex AI** and **8 Firestore tool functions** ([agent_tools.py](../functions/agent_tools.py)): `get_upcoming_renewals`, `get_payment_failures`, `get_engagement_signal`, `calculate_yearly_projection`, `get_spending_trend`, `detect_forgotten_subscriptions`, `get_notification_history`, `get_trial_endings`.

Caps: **max 8 reasoning iterations**, **max 3 final notifications** (deduped by service + type, sorted by priority). It always calls `get_notification_history` early to avoid duplicating what the instant layer already sent, and surfaces only **pattern-based insights**: renewals within 7 days, overdue renewals, forgotten subscriptions (dormant 30/60/90+ days *and* still charging), and **spending alerts** — but only when the user has set a `monthly_spend_limit` (in Settings) and it's exceeded.

Notification types written by the agent: `renewal_reminder`, `payment_failed`, `trial_ending`, `forgotten_subscription`, `spending_alert`, `plan_change`, `summary`.

### Delivery — push + in-app

[notification_sender.py](../functions/notification_sender.py) does both: it **saves the notification doc** to `notifications` (status `pending`, with a `deep_link`) and **sends an FCM push** (`android priority=high` for high-priority alerts; clears the stored token on `UnregisteredError`).

In the app, `NotificationBannerService` listens on `notifications` for docs created in the last **60 seconds** and surfaces a floating banner anywhere in the app:

- **HIGH:** red accent, 8s, "View" + "Dismiss".
- **MEDIUM:** blue accent, 5s, both buttons.
- **LOW:** slate accent, 3s, no action buttons.

Tapping "View" routes by deep link: `subscription:{docId}` → `SubscriptionDetailScreen`; `billsense://dashboard` / `tab:dashboard` → Dashboard; `tab:settings` → Profile; anything else (incl. `billsense://notifications`) → the Alerts tab.

In the **Alerts tab** (`NotificationsScreen`), all **unread** alerts are shown at once under "New" (live stream), while **read** ones page in 20-at-a-time under "Earlier". Opening one marks it read.

> **Platform note:** FCM push when the app is closed requires APNs on iOS, which needs a paid Apple Developer account. In-app banner delivery via Firestore listeners works without APNs; Android push works on a configured device.

## Chapter 10 — Background Sync (While You Sleep)

`registerBackgroundSync()` ([lib/background_sync_task.dart](../lib/background_sync_task.dart)) schedules a WorkManager periodic task every **15 minutes** with a network-connected constraint. On iOS the OS may defer it (battery, usage), so real intervals range from 15 min to hours.

`callbackDispatcher()` runs in a **separate Dart isolate**. It re-loads `.env`, re-inits Firebase, restores the cached Google account (`signInSilently`), re-auths Firebase if needed, and calls `SyncService.silentSync()` — the exact same pipeline, headless.

## Chapter 11 — Profile (Settings) & Sign Out

The Profile tab (`SettingsScreen`) offers:

- **Manual Sync** + **Last Synced** timestamp.
- **Monthly spend limit** — sets `monthly_spend_limit` on `users/{uid}`; this is the opt-in that enables the agent's spending alerts.
- **Pipeline Debug** (`PipelineDebugScreen`) — raw classifier confidence, NER spans, logits, and the live extraction endpoint.
- **Audit Logs** (`AuditLogScreen`) — chronological log of every action.
- **Export Dataset**.

**Sign Out** logs the event, then in parallel: signs out of Google + Firebase, `cancelBackgroundSync()` (stops the WorkManager task and clears the stored user id), and `FcmTokenService.clearToken()` (nulls `fcm_token` so the agent can no longer reach you) — then returns to `WelcomeScreen`.

---

## The Complete Flow in One Picture

```
LAUNCH
  └── dotenv + Firebase + WorkManager + LocalNotifications init
        └── WelcomeScreen
              ├── (returning) signInSilently() ─────────────────┐
              └── (new) Google OAuth (gmail.readonly)            │
                    └── Firebase Auth · audit log · registerBgSync · userId = account.id
                          └── OnboardingScreen (scroll-to-unlock Terms)
                                └── create users/{accountId} · welcome notif
                                      └────────────────────────► MainShell ◄──┘
                                            ├── register FCM token (+refresh)
                                            ├── start in-app banner listener
                                            ├── AppLifecycleListener (resume → sync)
                                            ├── 15-min periodic silent sync
                                            └── first silent sync (10s delay)
                                                  │
        SyncService  (silentSync = incremental · sync() = full re-sync UI)
          ├── Stage 1 — load DistilBERT classifier + NER models
          ├── Stage 2 — fetch ≤100 Gmail IDs (incremental: after:last_sync)
          ├── Stage 3 — skip already-processed (subscription_events dedup)
          ├── Stage 4 — download + clean bodies  ("SUBJECT: …\n<cleaned>")
          │   [per email]
          ├── Stage 5 — classify (ONNX DistilBERT, 256 tok)  ─ skip if not a bill
          │   [per surviving email]
          ├── Stage 6 — sanitize  (6a regex → 6b DistilBERT NER)
          ├── Stage 7 — extract  (HTTP → Cloud Run BERT /extract)
          ├── Stage 8 — upsert subscriptions/{user}_{service}
          │             append subscription_events/{user}_{emailId}
          │                   │
          │                   └──► INSTANT layer (on_new_subscription_event)
          │                          email_type → 1 push (2h dedup)
          └── Stage 9 — complete (write last_sync_timestamp)
                  │
                  └──► Dashboard updates live
                        │
   SMART agent (scheduled_agent_run, every 6h · Gemini 2.5 Flash / Vertex AI)
     ReAct loop · 8 tools · ≤8 iters · ≤3 notifs
        └── writes notification docs
              ├── FCM push (background)
              └── in-app banner (foreground, 60s window)
                    └── "View" → deep link → SubscriptionDetailScreen / tab
```

---

## The Core in Three Stages

The entire value proposition lives in Stages 5–7 of the sync pipeline:

- **Stage 5 — On-device classification** screens emails privately; no raw content leaves the device during filtering.
- **Stage 6 — Two-layer NER sanitization** (regex + fine-tuned DistilBERT INT8) strips every personal identifier before any text is transmitted.
- **Stage 7 — Cloud Run BERT extraction** turns the anonymized billing text into structured subscription records.

Everything else — auth, Firestore, the dedup ledger, FCM, the dashboard, and the two-tier AI notification system — is infrastructure built around that on-device privacy boundary.

---

## Appendix A — What Is Tokenization? (Plain English)

*A from-scratch explanation for readers with no machine-learning background. The exact algorithm BillSense implements is in [Appendix B](#appendix-b--tokenization-preprocessing); this section is the intuition behind it.*

**The problem.** A neural network (like the DistilBERT classifier in this app) is just math — it multiplies numbers together. It cannot read the word "Netflix"; it only understands **numbers**. So before any text can enter a model, the text must be converted into a list of numbers. **Tokenization is that conversion: text → numbers.**

**Step 1 — break text into "tokens."** A *token* is a chunk of text, usually a word or a piece of a word:

```
"Your Netflix payment failed"
        ↓ split into tokens
["your", "netflix", "payment", "failed"]
```

**Step 2 — look up each token's ID.** Every model ships with a fixed **vocabulary** — a dictionary mapping each known token to a number. In this app that's `assets/tokenizer.json` (classifier) and `vocab.txt` (NER model). Tokenizing looks each chunk up:

```
"your" → 2115    "netflix" → 17404    "payment" → 7909    "failed" → 3478
```

Now the model has `[2115, 17404, 7909, 3478]` — numbers it can do math on. That's the whole idea.

**The wrinkle — sub-word pieces (WordPiece).** No vocabulary can list every word ever written. So when a word is missing, BillSense's tokenizer (a method called **WordPiece**) breaks it into smaller *known* pieces, marking continuations with `##`:

```
"unsubscribing" → ["un", "##subscrib", "##ing"]
```

`##` means "glue this onto the previous piece." If nothing matches at all, the piece becomes a special `[UNK]` ("unknown") token. This is why we say **tokens** rather than "words" — a token can be a whole word *or* a fragment.

**The housekeeping extras** (the items listed in Appendix B):

- **`[CLS]` / `[SEP]`** — special marker tokens placed at the very start and end, like bookends, so the model knows where the text begins and ends.
- **Padding to 256** — the model wants every input the *exact same length*. Short emails get filler `[PAD]` tokens; long emails are cut off at 256 tokens.
- **Attention mask** — a parallel list of 1s and 0s telling the model "these are real words (1), ignore the padding (0)."
- **Offset mapping** — a note of *where each token came from* in the original text (character positions). The NER sanitizer needs this: when the model flags a token as a person's name, the app uses the offsets to know *which exact characters* to replace with `[NAME]`.

**Putting it together.** By the time an email reaches the classifier, this has happened:

```
"SUBJECT: Your payment failed\nHi John, your Netflix..."
        ↓  tokenize
input_ids:       [101, 7035, 2115, 7909, 3478, ...,  0,  0,  0]   ← numbers the model reads
attention_mask:  [  1,    1,    1,    1,    1, ...,  0,  0,  0]   ← 1 = real, 0 = padding
                   ↑                                 ↑
                 [CLS]                            padding
```

That list of numbers is what actually gets fed into the model. In one line: **tokenization is the translation layer that turns human text into the numbered form a neural network requires** — like converting words into dictionary page numbers before handing them to someone who can only count, not read.

## Appendix B — Tokenization Preprocessing

Both on-device models receive their text through the shared `TokenizerService.tokenize()` ([lib/services/tokenizer_service.dart](../lib/services/tokenizer_service.dart)) — a from-scratch BERT **WordPiece** tokenizer. The classifier loads its vocab from `assets/tokenizer.json` (`bert-base-uncased`); the NER model loads its own `vocab.txt`. The steps are identical:

1. **Lowercase** the full string (but *not* trimmed — character positions must stay intact so the NER offset mapping lines up with the original text).
2. **Whitespace split** into words.
3. **Punctuation split** — each word is further split on punctuation, each punctuation char becoming its own piece, while recording each piece's `(start, end)` **character offsets** in the source string.
4. **Greedy longest-match WordPiece** — each piece is decomposed against the vocab; continuation subwords are prefixed `##`. A piece that can't be decomposed becomes `[UNK]` (id 100).
5. **Special tokens** — `[CLS]` (id 101) is prepended and `[SEP]` (id 102) appended; their offsets are `(-1, -1)`.
6. **Truncate / pad to exactly 256 tokens** — tokenization stops early once the 256-token budget is reached; shorter sequences are padded with `[PAD]` (id 0).
7. **Outputs:** `input_ids`, an `attention_mask` (1 for real tokens, 0 for padding), and the per-token `offset_mapping`.

The classifier uses `input_ids` + `attention_mask` only. The NER sanitizer additionally uses `offset_mapping` to map predicted entity tokens back to character spans for replacement (Stage 6b).

## Appendix C — Preprocessing Chain Before Each Model

There are **three** models in the pipeline; each gets a different amount of preprocessing applied to the raw Gmail message:

| # | Model | Where | Preprocessing applied before it |
|---|---|---|---|
| 1 | **DistilBERT classifier** (on-device, ONNX) | Stage 5 | raw body → **`_cleanBody()`** (HTML strip, entity/quoted-printable decode, zero-width-char removal, URL strip, footer/reply/forwarded removal, whitespace normalize) → prepend `SUBJECT: …\n` → **WordPiece tokenize (Appendix B)** |
| 2 | **DistilBERT NER sanitizer** (on-device, ONNX INT8) | Stage 6 | the same cleaned `SUBJECT: …\n<body>` string → **Stage 6a regex masking** (`[EMAIL]`, `[URL]`, `[CARD]`, `[CARD_LAST4]`, `[PHONE]`, `[POSTCODE]`) → **WordPiece tokenize with offset mapping (Appendix B)** |
| 3 | **BERT extraction service** (Cloud Run, server-side) | Stage 7 | the **fully sanitized** text (cleaned + regex-masked + NER-masked) is sent as JSON; the server does its own tokenization. The client sends no token ids — only the anonymized string crosses the network. |

> The single `_cleanBody()` output is the shared starting point for models 1 and 2 (`modelInput = "SUBJECT: {subject}\n{cleanedBody}"`), which is why the classifier and the sanitizer see the same text. Model 3 only ever sees the output of model 2's masking — the privacy boundary.
