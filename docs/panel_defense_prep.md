# BillSense — Panel Defense Prep (Anticipated Questions & Answers)

> Rehearsal material for the research presentation/viva. Answers are grounded in the
> actual implementation (see [app_workflow_story.md](app_workflow_story.md)).
>
> **⚠️ Placeholders marked `[INSERT: …]` need your real measured numbers.** Do not
> present a number you haven't measured — if you don't have it, say "we report
> aggregate F1; per-class recall is future work" rather than inventing a figure. A
> panel will catch a fabricated metric instantly.

---

## 0. The one-sentence contribution (memorize this)

> *"BillSense is an end-to-end, **privacy-preserving on-device ML pipeline** that classifies and **de-identifies subscription billing emails before any text leaves the phone**, feeding a **two-tier notification system** — a reactive event-driven layer and a deliberative LLM agent — that turns raw inbox noise into actionable financial alerts."*

The novelty is **the integrated system and its privacy boundary**, not any single model. Each component (DistilBERT, ONNX, ReAct, FCM) is known; the contribution is composing them so that **raw personal email content never reaches a server**, while still delivering agentic, reasoning-based alerts.

---

## 1. Privacy & Threat Model

### Q1.1 — "What exactly is your threat model? Who are you protecting against?"
**Answer.** We protect the **raw content of the user's emails** from exposure to any server — including ours. The on-device classifier and NER sanitizer guarantee that the only text that ever crosses the network is **anonymized**: PII-masked and reduced to billing fields. The threat we mitigate is a **server-side or in-transit breach of raw inbox content** — the most sensitive asset, since inboxes contain far more than billing data. We are *not* claiming to hide the existence of a user's subscriptions from ourselves as the data controller; the extracted fields (service, amount, date) are stored in Firestore under the user's account by design, because the app's function requires them.

### Q1.2 — "F1 = 0.97 means 3% leaks. For privacy, recall matters more than F1. What's your per-entity recall, especially CARD and PERSON?"
**Answer.** Correct — for sanitization, a **false negative is a privacy leak**, so recall is the safety-critical metric. Our per-entity recall is: `[INSERT: PERSON recall, EMAIL recall, PHONE recall, CARD recall, ADDRESS recall]`. We also run a **deterministic regex layer *before* the model** (Stage 6a) that independently catches structured PII — emails, 16-digit cards, "ending in 1234", phones, postcodes — so CARD/EMAIL/PHONE have **two independent chances** to be masked. A leak requires *both* layers to miss the same entity.
> **Have ready:** the per-class recall table, and the count of leaks found in a manual audit of the held-out set (`docs/SANITIZATION_AUDIT.md`).

### Q1.3 — "Why both regex AND a NER model? Isn't that redundant?"
**Answer.** It's **defense-in-depth**, and the two are complementary. Regex is deterministic and perfect on *structured* PII (card numbers, emails, postcodes) but blind to free-form PII. The NER model catches what regex can't pattern-match — **names and street addresses** in arbitrary phrasing. Running regex first also simplifies the text the model sees.

### Q1.4 — "You trained on 1,280 emails with synthetically augmented PII. Does synthetic PII generalize to real PII?"
**Answer.** This is a genuine limitation we acknowledge. We augmented real subscription emails with realistic PII patterns (names, addresses, card fragments) to get labeled entity spans at scale. The risk is a **domain gap** between synthetic and naturally occurring PII. We mitigated it by `[INSERT: e.g. sampling names/addresses from realistic distributions / using varied templates]`, and we validate on `[INSERT: held-out real or realistic test set]`. Closing this gap with more real labeled data is stated future work.

### Q1.5 — "The agent sends financial data to Google Vertex AI. Isn't that inconsistent with your privacy story?"
**Answer.** No — the boundary is **raw email vs. derived fields**. The agent never sees email text. It reasons only over the **already-extracted, de-identified** subscription records (service, amount, date, status) via Firestore tools. Those records live in our GCP project, and Vertex AI runs **inside that same project** under our control — no third-party data sharing. The expensive on-device work specifically protects the *raw inbox*, which the agent never touches.

---

## 2. ML Methodology & the 3-Model Cascade

### Q2.1 — "You gate classification on argmax with no tuned threshold. What's your operating point and why no threshold?"
**Answer.** Currently the classifier accepts the email when `logit_subscription > logit_non_subscription` (argmax). On our test set this gives precision `[INSERT]` / recall `[INSERT]`. We chose argmax because `[INSERT honest reason: the model was well-calibrated and the default operating point met our precision target / time constraints]`. Threshold tuning to trade precision for recall is a straightforward, valuable next step — a higher bar reduces junk subscriptions (FP), a lower bar catches more bills (FN). The downstream "no service name → skip" check in extraction also removes some false positives for free.

### Q2.2 — "256-token truncation — do you lose billing signal in long HTML emails?"
**Answer.** Possibly, which is exactly why we **don't tokenize the raw email**. The `_cleanBody()` preprocessing aggressively removes the bulk of non-billing text — HTML/CSS/scripts, tracking URLs, footers, unsubscribe boilerplate, quoted replies, and zero-width characters that some senders stuff into preheaders to waste tokens. This concentrates the actual billing content near the front, well within 256 tokens. We chose 256 as a **latency/accuracy tradeoff** for on-device inference. `[INSERT: if measured, the % of emails whose cleaned length exceeds 256 tokens.]`

### Q2.3 — "Three chained models — errors cascade. What's your end-to-end accuracy?"
**Answer.** Agreed — a classifier miss means the email is never sanitized or extracted, so per-stage metrics overstate real performance. Our **end-to-end** detection accuracy (correct subscription record produced from a billing email) is `[INSERT]`. We treat the classifier as the recall-critical stage (don't drop real bills) and extraction's "no service name → skip" as a final precision guard.

### Q2.4 — "INT8 quantization with 'no measurable accuracy loss' — measured how?"
**Answer.** We compared the FP32 and INT8 models on the same held-out test set. Classifier: FP32 F1 `[INSERT]` vs INT8 F1 `[INSERT]`. NER: FP32 F1 `[INSERT]` vs INT8 F1 `[INSERT]`. The size reduction was ~75% (FP32 → ~63–64 MB INT8), which is what makes bundling two transformers in a mobile app viable. "No measurable loss" means the delta was within `[INSERT: e.g. ±0.5 F1]`.

### Q2.5 — "1,280 samples is small. Split? Class balance? Leakage between augmented variants?"
**Answer.** Split: `[INSERT: e.g. 80/10/10 train/val/test]`, class balance `[INSERT]`. Critically, we ensured **augmented variants of the same source email never appear in both train and test** — the split is on the *source email*, not the augmented row, so there's no leakage inflating our numbers. `[CONFIRM this is actually true in your pipeline before claiming it — it's the #1 thing a panel checks.]`

### Q2.6 — "Why DistilBERT over MobileBERT / TinyBERT / a classical model?"
**Answer.** DistilBERT gives ~97% of BERT's accuracy at ~60% of the size/latency, and INT8 quantization brings it to a mobile-deployable footprint. We selected it after comparing `[INSERT: candidates you actually tried]` on the accuracy/latency/size tradeoff (see `docs/` model-selection rationale). On-device inference latency is `[INSERT: ms per email]`.

---

## 3. The Agentic AI (ReAct + Gemini)

### Q3.1 — "How do you evaluate the agent? Useful vs noise, and missed alerts?"
**Answer.** We evaluate the agent on `[INSERT: dataset]` measuring **notification precision** (fraction of alerts that were genuinely actionable) = `[INSERT]` and **recall** (fraction of real issues it surfaced) = `[INSERT]`. See `evaluation/results/10_agentic_ai_evaluation.json`. We also cap output (≤3 notifications, deduped by service+type) to bound noise structurally, independent of model behavior.

### Q3.2 — "LLMs hallucinate. Does the agent invent subscriptions/alerts not in the data?"
**Answer.** It's constrained on three levels. (1) **Grounding:** the agent has no free-form data access — it can only read the user's records through 8 deterministic Firestore tools that return real documents. (2) **Schema:** the final output must be JSON matching a fixed schema; `_validate_notifications()` drops anything malformed, enforces field length caps, dedups by `(service, type)`, and hard-caps at 3. (3) **History check:** it must call `get_notification_history` and suppress duplicates. So even if the model phrases something oddly, it can't alert about a service that isn't in the user's data.

### Q3.3 — "Why a cloud LLM, and isn't that inconsistent with on-device privacy?"
**Answer.** (See Q1.5 — the agent only sees de-identified derived fields, in our own GCP project.) We use a cloud LLM because **multi-step financial reasoning over many records** needs a capable model that won't fit on-device, whereas the *privacy-critical* step (reading raw email) is exactly the part we kept on-device. The split is deliberate: heavy reasoning in the cloud on safe data, sensitive parsing on the phone.

### Q3.4 — "Your dedup windows (2h instant, 7-day agent history) — tuned or arbitrary?"
**Answer.** They encode the two tiers' roles. The instant layer's **2-hour** window suppresses near-duplicate webhook fires for the *same billing event*. The agent's **7-day** history check prevents re-nagging about the same standing issue (a renewal, a forgotten sub). They were set from `[INSERT: reasoning / observation]`; tuning them empirically against a labeled "appropriate cadence" is future work.

### Q3.5 — "Why two tiers instead of just the agent?"
**Answer.** They solve different problems. The **instant layer** is reactive: a single event in → at most one push out, **immediately**, with no LLM cost or latency — critical for time-sensitive events like a payment failure. The **agent** is deliberative: it reasons over *patterns across many events and time* (forgotten subscriptions, spending trends, upcoming renewals) every 6 hours. Putting per-event alerts through a 6-hourly LLM batch would add latency and cost; putting pattern reasoning in the event trigger is impossible (it needs the whole history). The tiers are designed for **zero overlap** — e.g. renewal reminders are owned exclusively by the agent, never the instant layer.

---

## 4. Contribution & Novelty

### Q4.1 — "What's the research contribution vs. an engineering integration?"
**Answer.** (Use the §0 statement.) The contribution is a **demonstrated architecture** for privacy-preserving personal-finance intelligence: keeping the sensitive NLP (classification + de-identification) on-device so raw email never leaves the phone, while still enabling **deliberative agentic alerts** on the de-identified output. We show this is feasible within mobile constraints (two quantized transformers on-device, ~127 MB, real-time) and we characterize the accuracy/privacy/latency tradeoffs. The *system design and its empirical evaluation* is the contribution.

### Q4.2 — "What baselines did you compare against?"
**Answer.** `[INSERT what you actually did. Strong options: (a) regex-only extraction vs. the ML pipeline; (b) a single LLM doing classify+extract+sanitize end-to-end vs. the staged on-device approach; (c) qualitative comparison to commercial apps like Rocket Money that use bank-account linking rather than email + on-device privacy.]` If you have none, say so honestly and frame it as the clearest next step.

### Q4.3 — "Why is email-based detection better/worse than bank-linking (Plaid etc.)?"
**Answer.** Bank-linking sees charges but not **context** — it can't tell a trial from a renewal, can't read a "your trial ends in 3 days" warning, and requires handing a third party your banking credentials. Email-based detection captures **intent and lead time** (trial endings, plan changes, upcoming renewals) and, in our design, does it **without sending inbox content anywhere**. The tradeoff is dependence on email parsing accuracy.

---

## 5. Systems, Scale & Cost

### Q5.1 — "Why on-device inference at all? Why not server-side?"
**Answer.** Purely for the privacy guarantee — server-side classification would require sending raw email to a server, which is exactly what we're avoiding. The cost is ~127 MB of bundled models and a 5–10 s one-time model-load per sync; we judged that acceptable for the privacy benefit, and inference itself is `[INSERT: ms]` per email.

### Q5.2 — "The agent runs sequentially for all users every 6h with rate-limit sleeps. Does this scale?"
**Answer.** Not as-is — it's a **per-user sequential batch**, fine for a research deployment and our user count, but at large scale it would need fan-out (parallel per-user function invocations / a task queue) and a paid LLM tier without rate-limit sleeps. This is an acknowledged engineering limitation, not a design flaw in the architecture — each user's run is independent and trivially parallelizable.

### Q5.3 — "iOS background sync is best-effort. How reliable is detection in practice?"
**Answer.** Correct — iOS may defer the 15-minute WorkManager task by battery/usage. We mitigate with **multiple triggers**: app launch, a 15-min in-app timer, app-resume (lifecycle listener), the "Sync Now" button, and the background task. So an active user is synced frequently regardless of OS deferral; a fully-closed app on iOS may lag, which is an OS constraint we can't fully remove. The **instant push layer** is unaffected — it's server-side.

### Q5.4 — "Per-user cost?"
**Answer.** `[INSERT: rough Cloud Run + Vertex AI + Firestore cost per user per month.]` The instant layer is near-free (event-triggered, no LLM); the dominant cost is the agent's LLM calls, bounded by ≤8 iterations every 6 hours.

---

## 6. Generalization & Dataset

### Q6.1 — "Which providers/services/locales? Does it work on non-English or non-US/UK billing?"
**Answer.** Trained/evaluated on `[INSERT: which services, which languages]`. We note a **geographic bias**: the regex layer has UK-postcode and US-ZIP patterns, and training data skews `[INSERT]`. Non-English and other-locale billing formats are **out of current scope** and clear future work — though the on-device transformer would only need re-training, not architectural change.

### Q6.2 — "What happens with a service the model has never seen?"
**Answer.** The classifier generalizes from *billing language patterns*, not memorized brand names, so a novel service with typical billing phrasing still classifies correctly. Extraction pulls `SERVICE_NAME` as a span, so unseen services are still named. The failure mode is an unusually-formatted email, which we handle by skipping (no false record) rather than guessing.

---

## 7. Quick-Fire Round (one-liners to have ready)

- **"Biggest limitation?"** → Synthetic-PII domain gap + small dataset; both addressable with more real labeled data.
- **"What would you do with 6 more months?"** → Threshold tuning, per-class recall hardening, real-PII dataset, agent cadence tuning, multi-locale support, baseline comparisons.
- **"Most surprising finding?"** → `[INSERT: e.g. how much zero-width/preheader junk dominated raw emails and hurt classification until cleaning]`.
- **"Why should we trust the 'raw email never leaves the device' claim?"** → It's verifiable in code: classification and sanitization run on-device (ONNX), and the only network call with email-derived text (`ExtractionService`) sends the **post-sanitization** string — auditable in `lib/services/`.
- **"Single point of failure?"** → The extraction API; if unreachable, emails are skipped (no data loss, just deferred) rather than processed insecurely.

---

### Top 3 things to rehearse hardest
1. **Per-class NER recall** (Q1.2) and the **no-leakage split** (Q2.5) — the two questions most likely to expose a weakness if fumbled.
2. The **one-sentence contribution** (§0) and your **baselines** (Q4.2).
3. **Agent evaluation numbers** (Q3.1) — useful-vs-noise and missed alerts.
