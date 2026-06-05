# BillSense — Complete A-Z Workflow Story

## Chapter 1 — The App Starts

You launch BillSense on your phone. The OS hands control to main.dart's main() function. Before anything else, three things are initialized in sequence:

- Firebase (Firebase.initializeApp) — connects to Firestore, Auth, and Messaging
- WorkManager — registers the background sync task so the OS knows to wake the app every 15 minutes even when closed
- Local Notifications — sets up iOS local notification permissions

Only after all three succeed does the first screen appear.

## Chapter 2 — The Welcome Screen

You land on the WelcomeScreen (in main.dart). It is a hero screen with animated feature highlights (encryption, AI detection, renewal alerts). Before you even see the "Continue with Google" button, the app silently tries _attemptSilentSignIn() in the background.

This is a returning user check. It calls GoogleSignIn.signInSilently(). If you have signed in before and the session is still valid, it restores your credentials without any dialog, and you skip straight to Chapter 4.

If this is your first time (or the session expired), the sign-in attempt fails silently, and the "Continue with Google" button becomes active.

## Chapter 3 — Google OAuth Sign-In

You tap "Continue with Google." The GmailService.signIn() method runs:

1. Opens the Google Sign-In dialog requesting scope gmail.readonly
2. Google returns an OAuth token
3. That token is exchanged for a GoogleAuthCredential
4. FirebaseAuth.signInWithCredential() creates/restores your Firebase user account
5. AuditLogService.log() writes a user.signed_in event to the audit_logs Firestore collection — your email, timestamp, platform, and app version are recorded

You are now authenticated with both Google (for Gmail) and Firebase (for data storage).

## Chapter 4 — Onboarding (First-Time Only)

The app checks FirestoreService.hasCompletedOnboarding(userId). If false, you are routed to OnboardingScreen.

**Page 1 — What Is BillSense:** Explains that the app reads your Gmail inbox to detect subscription billing emails and tracks renewals, failed payments, and forgotten subscriptions.

**Page 2 — Privacy Guarantee:** Explains that PII (names, email addresses, phone numbers, card numbers) is stripped from emails before any text leaves your device. The raw email content never hits any external server — only sanitized, anonymized text does.

**Page 3 — Terms & Conditions:** You must scroll all the way to the bottom to unlock the "Accept" button. This is deliberate — the scroll position is tracked via a ScrollController, and the button only becomes tappable once you have scrolled within 40px of the bottom of the terms text.

When you tap Accept:

- A users/{uid} document is created in Firestore with your email, display name, onboarding_completed: true, terms_accepted: true, and the timestamp
- A welcome notification is written to the notifications collection
- registerBackgroundSync(userId) is called — WorkManager now has your user ID and will call silentSync() every 15 minutes regardless of whether the app is open
- You navigate to the main app shell

## Chapter 5 — The Main App Shell Loads

MainShell is the persistent scaffold that lives for the rest of your session. Its initState() does four things immediately:

1. **Registers your FCM token** — FcmTokenService.registerToken() requests push notification permission, fetches your device FCM token, and writes it to users/{userId}/fcm_token in Firestore. The Python AI agent uses this token to send push notifications.

2. **Starts the notification banner listener** — NotificationBannerService.startListening() opens a real-time Firestore listener on the notifications collection, filtered to docs created in the last 60 seconds. Any new notification that appears immediately surfaces as a floating banner on screen.

3. **Sets up the 15-minute auto-sync timer** — even while the app is open, a Timer.periodic ensures sync runs regularly.

4. **Schedules the first sync** — after a 10-second delay (to let the UI fully settle), the first sync pipeline kicks off.

The bottom navigation bar shows 4 tabs: Dashboard, Inbox, Alerts, and Settings.

## Chapter 6 — The Sync Pipeline (The Heart of the App)

Sync is triggered by: the 10-second startup timer, the 15-minute periodic timer, the user tapping "Sync Now", or the OS waking the app in the background. All roads lead to SyncService.

### Stage 1 — Initialize Models (5–10 seconds)

Before touching Gmail, three ML assets are loaded from the app bundle into memory:

- assets/models/subscription_classifier.onnx — the binary email classifier
- assets/models/ner_sanitizer/ner_sanitization_model.onnx — the NER model for PII masking
- assets/tokenizer.json and assets/models/ner_sanitizer/vocab.txt — BERT vocabularies

ClassificationService.initialize(), NerSanitizationService.load(), and TokenizerService.load() run. The UI shows "Initialising classifier…"

### Stage 2 — Fetch Gmail Email IDs (2–5 seconds)

SyncService calls the Gmail API to list up to 100 message IDs from your INBOX. On incremental syncs it only fetches emails newer than the last_sync_timestamp stored in SharedPreferences. On the very first sync it fetches the 100 most recent regardless of date. The UI shows "Fetching emails…"

### Stage 3 — Download Email Bodies (3–10 seconds, batched in groups of 5)

For each chunk of 5 message IDs, the Gmail API downloads the full message. For each email:

- The Subject header is extracted
- The body is traversed recursively through all MIME parts
- Base64-URL encoded content is decoded
- Subject and body are combined: "SUBJECT: {subject}\n{body}"

You now have the raw text of each email in memory.

### Stage 4 — Classification (0.5–1 second per email)

For each email, ClassificationService.isSubscription() runs:

1. The combined text is tokenized using BERT WordPiece from TokenizerService — split into subwords, [CLS] and [SEP] tokens added, padded/truncated to exactly 256 tokens with an attention mask.

2. The ONNX DistilBERT classifier runs inference. It outputs logits for 2 classes: [non_subscription_score, subscription_score].

3. Softmax converts logits to probabilities. If P(subscription) > P(non_subscription), the email proceeds. Otherwise it is silently skipped.

Most emails — newsletters, personal emails, promotions — are discarded here. Only billing-related subscription emails survive.

### Stage 5 — Sanitization (0.5 seconds per surviving email)

Before any text leaves the device, SanitizationService runs a two-stage PII scrubbing process:

**Stage 5a — Regex Masking:** Regular expressions scan the text and replace:

- Email addresses → [EMAIL]
- URLs → [URL]
- Full 16-digit card numbers → [CARD]
- Partial card references ("ending in XXXX", "last 4 digits XXXX") → [CARD_LAST4]
- Phone numbers (international formats) → [PHONE]
- UK postcodes (e.g. SW1A 1AA) → [POSTCODE]
- US ZIP codes (e.g. 90210) → [POSTCODE]

**Stage 5b — NER Model Masking:** The already-regex-cleaned text goes into NerSanitizationService.sanitize():

1. Text is tokenized using the NER model's own vocab (vocab.txt, DistilBERT WordPiece)
2. The ONNX INT8 quantized NER model runs inference, producing logits of shape [1, 256, 11] — one label probability per token per class
3. Argmax gives the predicted label for each token: O, B-PERSON, I-PERSON, B-EMAIL, I-EMAIL, B-PHONE, B-CARD, B-ADDRESS, etc.
4. BIO entity spans are reconstructed using character-level offset mapping — consecutive B-X and I-X tokens are grouped into a single entity span
5. Entity spans are replaced: PERSON → [NAME], EMAIL → [EMAIL], PHONE → [PHONE], CARD → [CARD], ADDRESS → [ADDRESS]
6. Replacements are applied end-to-start to preserve character offsets

A real email that said "Hi John, your Netflix Premium payment of $15.49 was charged to Mastercard ending 4242 at 123 Main St" now reads "Hi [NAME], your Netflix Premium payment of $15.49 was charged to [CARD_LAST4] at [ADDRESS]."

The service name, amount, currency, and renewal date — the fields the app actually needs — are preserved. Everything else is stripped.

The NER model was fine-tuned from dslim/distilbert-NER on 1,280 subscription emails (augmented to include realistic PII patterns), achieving overall F1 = 0.97 on a held-out test set. It was exported to ONNX INT8 format (63 MB, 75% size reduction from FP32) with no measurable accuracy loss.

### Stage 6 — Field Extraction (2–3 seconds per surviving email)

ExtractionService.extract() makes an HTTP POST to http://127.0.0.1:8001/extract with the sanitized text as JSON. This is a locally-running Python server (the spaCy NER extraction API). It responds with structured fields:

- SERVICE_NAME — e.g., "Netflix"
- PLAN_TYPE — e.g., "Premium"
- AMOUNT — e.g., "15.49"
- CURRENCY — e.g., "USD"
- RENEWAL_DATE — e.g., "2024-06-15"
- EMAIL_TYPE — e.g., "RENEWAL", "PAYMENT_FAILED", "PLAN_CHANGE", "TRIAL_STARTED", "CANCELLATION"
- PAYMENT_STATUS — e.g., "success", "failed", "pending", "trial", "cancelled"
- Optional: FAILURE_REASON, OLD_PLAN, NEW_PLAN, LAST_ACCESS_DATE

If the extraction API is completely unreachable, an ApiUnavailableException is thrown and the email is skipped — no local fallback exists for API unavailability. However, if the API responds successfully but omits EMAIL_TYPE or PAYMENT_STATUS, a local inference layer fills in the missing fields by analyzing the subject line and sanitized text for keywords such as "declined", "trial", "cancel", "renew", and "invoice".

If the API returns a non-200 status, an ApiUnavailableException is thrown and this email is skipped with an error state surfaced to the UI. The sync continues with the next email.

The UI shows "Extracting fields… {email subject}."

### Stage 7 — Save to Firestore (1–2 seconds per surviving email)

If SERVICE_NAME is non-empty, two Firestore writes happen:

**Write 1 — Upsert the Subscription doc:** The doc ID is built deterministically as {userId_slug}_{serviceName_slug}_{planSlug}. A Firestore transaction reads the existing doc to get the current email_count, then writes/merges all fields. SetOptions(merge: true) means fields not present in this email do not overwrite existing data.

**Write 2 — Append the Event doc:** The same fields are written to the subscription_events collection with an auto-generated ID, plus raw_email_id and processed_at. This is an immutable audit trail.

### Stage 8 — Complete

After all emails are processed, the stream yields a final SyncProgress with isComplete: true, counts of emails checked and subscriptions found, and the full list of DetectedSubscription objects. The last_sync_timestamp is written to SharedPreferences.

## Chapter 7 — The Dashboard

DashboardScreen reads from Firestore in real-time via FirestoreService.subscriptionsStream(userId). As subscriptions are upserted during sync, the dashboard updates instantly without a page reload.

What you see:

- Total Monthly Spend: Sum of all amount fields
- Upcoming Renewals: All subscriptions where next_renewal_date is within 7 days
- Failed Payments: All subscriptions where payment_status == 'failed'
- Subscription cards with service name, plan, amount, currency, next renewal date, and a colored status badge

Tapping any subscription card navigates to SubscriptionDetailScreen, which shows all extracted fields plus the full chronological event history.

## Chapter 8 — The Inbox Tab

EmailListScreen is a read-only Gmail inbox viewer. It shows your 100 most recent emails with sender, subject, snippet, and relative timestamp. Auto-refreshes every 60 seconds.

Tapping an email opens EmailDetailScreen, which shows the full decoded email body. A "Model Input" panel shows the exact JSON that would be sent through the classification pipeline — useful for debugging why an email was or was not classified as a subscription.

## Chapter 9 — The Alerts Tab (AI Notifications)

NotificationsScreen shows a chronological list of AI-generated alerts. These are written to the notifications Firestore collection by a Python AI agent deployed to Firebase Cloud Functions (us-central1). The agent runs automatically every 6 hours via Cloud Scheduler, and can also be triggered on demand via an HTTPS endpoint. It uses a ReAct reasoning loop with Gemini 2.5 Flash (accessed via Vertex AI) and 8 Firestore tool functions to analyze subscription data and decide which notifications to generate.

The agent generates notifications for:

| Type | Example |
|---|---|
| payment_failed | "Your Netflix payment was declined" |
| trial_ending | "Your Spotify trial ends in 3 days" |
| renewal_reminder | "Adobe Creative Cloud renews tomorrow" |
| forgotten_subscription | "You haven't used Dropbox in 90+ days" |
| spending_alert | "Your monthly spend exceeded $200" |
| plan_change | "Your GitHub plan changed from Free to Pro" |

The NotificationBannerService is always listening. When a notification doc is created with created_at in the last 60 seconds, a floating card appears on screen no matter which tab you are on:

- **HIGH priority:** Red accent, persistent until dismissed, shows "View" and "Dismiss" buttons
- **MEDIUM priority:** Blue accent, 5-second display, shows both buttons
- **LOW priority:** Slate accent, 3-second display, no action buttons

Tapping "View" triggers deep link routing:

- subscription:{docId} → navigates to SubscriptionDetailScreen for that subscription
- tab:dashboard → switches to Dashboard tab
- tab:notifications → switches to Alerts tab
- Null/unrecognized → falls back to Alerts tab

Notifications also arrive as FCM push notifications when the app is closed, using the token registered at startup. On iOS Simulator, FCM push delivery requires APNs (Apple Push Notification service), which requires an Apple Developer account. In-app banner delivery via Firestore listeners works without APNs.

## Chapter 10 — Background Sync (While You Sleep)

WorkManager is configured to fire every 15 minutes when the device has network connectivity. On iOS, the actual execution frequency is managed by the operating system — iOS may defer background tasks based on battery level, device usage patterns, and system conditions, so actual intervals may range from 15 minutes to several hours.

The callbackDispatcher() runs in an isolated Dart context (not the main UI thread). It calls SyncService.silentSync(), which runs the exact same 8-stage pipeline but returns a Future<SilentSyncResult> instead of a UI stream.

When silentSync() finds subscriptions, it shows a snackbar when you next open the app: "N new subscription(s) detected."

## Chapter 11 — Settings & Sign Out

SettingsScreen gives you:

- **Manual Sync** — triggers the full 8-stage pipeline immediately
- **Last Synced timestamp** — relative ("5 min ago")
- **Pipeline Debug (PipelineDebugScreen)** — shows raw model confidence scores, NER entity spans, logit values
- **Audit Logs (AuditLogScreen)** — full chronological log of every action the app has taken
- **Export Dataset** — ExportService packages your email and classification data for ML training feedback

Sign Out does five things in order:

1. Writes `null` to `users/{userId}/fcm_token` — the Python agent can no longer reach you
2. Calls `cancelBackgroundSync()` — WorkManager stops the 15-minute task
3. Signs out from Firebase Auth
4. Signs out from Google Sign-In
5. Navigates back to WelcomeScreen

---

## The Complete Flow in One Picture

```
LAUNCH
  └── Firebase + WorkManager + Notifications init
        └── WelcomeScreen
              ├── (returning) signInSilently() ──→ MainShell
              └── (new) Google OAuth → Firebase Auth
                    └── OnboardingScreen
                          └── scroll-to-unlock Terms → Create users/{uid} doc
                                └── MainShell
                                      ├── Register FCM token
                                      ├── Start notification banner listener
                                      ├── Start 15-min periodic timer
                                      └── Trigger sync (10 sec delay)
                                            └── SyncService.sync()
                                                  ├── Stage 1 — Init 3 ML models
                                                  ├── Stage 2 — Fetch Gmail IDs
                                                  ├── Stage 3 — Download email bodies
                                                  │
                                                  │   [Per email]
                                                  ├── Stage 4 — Classify (ONNX DistilBERT)
                                                  │             skip if not subscription
                                                  │
                                                  │   [Per surviving email]
                                                  ├── Stage 5 — Sanitize
                                                  │             5a: Regex (EMAIL, PHONE, CARD...)
                                                  │             5b: NER model (PERSON, ADDRESS...)
                                                  │
                                                  ├── Stage 6 — Extract (HTTP → localhost:8001)
                                                  │             fallback: local keyword inference
                                                  │
                                                  ├── Stage 7 — Upsert subscription doc
                                                  │             Append subscription_events doc
                                                  │
                                                  └── Stage 8 — Complete
                                                        └── Dashboard updates in real-time
                                                              └── Firebase Cloud Functions
                                                                    AI agent (every 6 hours)
                                                                    └── Writes notification docs
                                                                          ├── FCM push (background)
                                                                          └── In-app banner (foreground)
                                                                                └── User taps "View"
                                                                                      └── SubscriptionDetailScreen
```

---

The entire value proposition of BillSense is in Stages 4–6 of Chapter 6:

- **Stage 4** — On-device ONNX classification ensures emails are screened privately, with no raw content leaving the device during filtering
- **Stage 5** — Two-layer NER sanitization (regex + fine-tuned DistilBERT INT8) strips all personal identifiers before any text is transmitted
- **Stage 6** — The spaCy extraction API converts anonymized billing text into structured subscription records

Everything else — authentication, Firestore, FCM, dashboard, AI agent — is infrastructure built around that core on-device ML pipeline.