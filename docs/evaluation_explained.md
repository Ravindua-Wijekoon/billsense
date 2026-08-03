# BillSense — Evaluations Explained

> Plain-English guide to every experiment in [`evaluation/`](../evaluation/), what it
> measures, the real numbers, and the honest caveats to state before a panel does.
>
> **Source of truth:** the machine-collected results live in
> [`evaluation/results/*.json`](../evaluation/results/); the long-form write-up is
> [`evaluation/reports/EVALUATION_SUMMARY.md`](../evaluation/reports/EVALUATION_SUMMARY.md).
> This file is the digestible tour. All numbers below are copied from those JSONs.

---

## 0. At a glance

| # | Evaluation | What it proves | Headline result | Status |
|---|---|---|---|---|
| 01 | Email classification | Emails are correctly filtered as subscription vs not | **F1 = 0.9914** (deployed INT8) | ✅ Done |
| 01b | Classifier INT8 quantization | Shrinking the classifier doesn't hurt accuracy | 0 / 213 disagreements, **−87% size** | ✅ Done |
| 03 | Extraction API — end-to-end | The deployed API's real field accuracy | Token F1 = **0.7077** (n=200) | ✅ Done |
| 04 | Sanitization NER (training) | The PII model learns to tag entities | Val F1 = **0.9644** @ epoch 5 | ✅ Done |
| 05 | Sanitization NER (test set) | PII detection on held-out data | Micro F1 = **0.97** (n=128) | ✅ Done |
| 06 | Sanitizer INT8 quantization | Shrinking the PII model is safe | FP32 0.97 → INT8 0.9722, **−75% size** | ✅ Done |
| 07 | Privacy–utility tradeoff | Removing PII doesn't break extraction | **+0.0032 F1** (no degradation) | ✅ Done |
| 08 | NER vs regex baseline | Why we need *both* PII layers | Regex F1=0 on names; NER **0.96** | ✅ Done |
| 09 | Pipeline latency | The system is fast enough | Extraction **~4.3 ms median** | 🟡 Partial |
| 10 | Agentic AI vs rule baseline | The agent alerts correctly | **P/R/F1 = 1.0** (25 runs) | ✅ Done |
| 11 | User study | Real users find it usable/private | — | 🔴 Pending |

The evaluations map onto the four subsystems: **classification** (01, 01b), **sanitization** (04–08), **extraction** (03 — the deployed API), **agent** (10), plus cross-cutting **latency** (09) and **user study** (11).

> An earlier spaCy NER extraction prototype was evaluated separately but has been **superseded by the deployed BERT extraction API** and is not part of the shipped system, so it is omitted here.

---

## ⚠️ The one thing that will trip you up: "which F1?"

Several components have **multiple F1 numbers that describe different artefacts**. Cite the wrong one and the panel will call it misleading. Rules of thumb:

- **Classifier:** lead with **0.9914** — the *deployed* INT8 ONNX model. `0.9957` is the *PyTorch training checkpoint*; only quote it when explicitly discussing training. (The 0.0043 gap is one extra false negative from ONNX-export precision, **not** quantization.)
- **Extraction:** cite **0.7077** — *token-level* F1 on the **deployed** extraction API (n=200). Don't cite the older spaCy prototype's entity-level number; it isn't the shipped model.

---

## 01 — Email Classification
**Question:** does the on-device model correctly separate subscription-billing emails from everything else?
**Setup:** DistilBERT-base-uncased, 2-class, 256 tokens. Dataset 2,125 emails (1,164 subscription / 961 not); held-out test **213 emails** (stratified, `random_state=42`).
**Result (deployed INT8 ONNX):** F1 **0.9914**, accuracy 0.9906, **precision 1.000**, recall 0.983, AUC 0.9997. Confusion matrix `[TN 96, FP 0, FN 2, TP 115]` — i.e. **zero false positives**, only 2 missed bills.
**Read it as:** the classifier essentially never flags junk as a subscription, and misses ~1.7% of real bills.
**Caveat:** 213 test emails is small — F1 deltas under ~0.005 are noise.

## 01b — Classifier INT8 Quantization
**Question:** does compressing the classifier for mobile cost accuracy?
**Result:** FP32 and INT8 ONNX give **identical** F1 (0.991379) with **0 / 213 prediction disagreements**. Size **510 MB → 64 MiB (−87.45%, ~8×)**.
**Read it as:** quantization is **lossless** on this test set — the mobile model is the same brain, 8× smaller.
**Caveat:** on macOS ARM64 onnxruntime, INT8 was actually *slower* (66 ms vs 33 ms) because that build lacks optimized INT8 kernels; on a real ARM phone with NEON INT8 the relationship should reverse. Don't claim an INT8 *speedup* from this data.

## 03 — Extraction API, End-to-End
**Question:** how accurate is the *deployed* extraction endpoint on real fields?
**Setup:** 200 emails through the API, **token-level** F1 per field.
**Result:** overall **0.7077**. Per field: RENEWAL_DATE 0.99, SERVICE_NAME 0.83, PLAN_TYPE 0.67, PAYMENT_STATUS 0.58, AMOUNT 0.47.
**Read it as:** dates and service names are reliable; AMOUNT and PAYMENT_STATUS are the weak spots.
**Caveat:** PLAN_TYPE has token-F1 0.67 but exact-match only 0.08 — a **normalization gap** (right tokens, wrong exact string), not a recall failure.

## 04 — Sanitization NER, Training
**Question:** does the PII model learn to tag the 5 entity types (PERSON, EMAIL, PHONE, CARD, ADDRESS)?
**Setup:** fine-tuned from `dslim/distilbert-NER`, 11 BIO labels, 5 epochs.
**Result:** validation F1 climbs 0.843 → 0.936 → 0.959 → 0.962 → **0.9644**. Model size FP32 249.7 MB → INT8 63.4 MB (−74.6%).
**Caveat:** val F1 was still rising at epoch 5 — more epochs might help (no early-stopping evidence). ADDRESS had only 66 spans total.

## 05 — Sanitization NER, Test Set (the privacy-critical one)
**Question:** on held-out data, how well is PII caught? **For privacy, recall is what matters** (a miss = a leak).
**Setup:** entity-level seqeval, 128 emails / 211 entities.
**Result:** micro **F1 0.97**, micro **recall 0.995**. Per entity:

| Entity | Precision | **Recall** | F1 | Support |
|---|---|---|---|---|
| PERSON | 0.922 | **1.000** | 0.960 | 95 |
| EMAIL | 0.909 | 0.952 | 0.930 | 21 |
| PHONE | 0.944 | **1.000** | 0.971 | 17 |
| CARD | 0.986 | **1.000** | 0.993 | 70 |
| ADDRESS | 1.000 | **1.000** | 1.000 | 8 |

**Read it as:** recall is **1.0 for PERSON, PHONE, CARD, ADDRESS** — the model missed *no* names, phones, cards, or addresses in the test set; only a couple of EMAIL tokens slipped (and regex catches those anyway).
**Caveat (state this yourself):** the test set is drawn from the **same synthetic distribution** as training; the labelling rules are deterministic, so the model has partly *memorized the patterns*. Real-world PII may be harder — this is the honest limitation to raise.

## 06 — Sanitizer INT8 Quantization
**Question:** is the compressed PII model safe to ship?
**Result:** FP32 F1 0.97 vs INT8 **0.9722** (Δ +0.0022 — within noise; PHONE flipped one borderline token). Size **249.7 MB → 63.4 MB (−74.6%)**.
**Read it as:** **no degradation** from quantization (don't call +0.0022 an "improvement").

## 07 — Privacy–Utility Tradeoff (the money slide)
**Question:** does stripping PII *before* extraction hurt extraction accuracy? (The core tension of the whole thesis.)
**Setup:** 200 emails sent to the extractor **twice** — raw vs. fully sanitized (regex + NER) — token-F1 across 5 fields. Benchmarked against **Pal et al. (2024)'s 2.2% degradation threshold**.
**Result:** raw 0.7077 → sanitized 0.7109 = **+0.0032 F1 (0.45%)**, i.e. **within threshold** → PII removal is **utility-preserving**.
**Read it as:** you get the privacy guarantee *for free* — sanitizing doesn't measurably cost extraction accuracy.
**Caveat:** the +0.0032 is within run-to-run variance — the correct framing is **"no measurable degradation"**, not "improvement". Also: the redacted fields (names, emails) aren't the fields being extracted, so loss is bounded by design — a point worth conceding before they raise it.

## 08 — NER vs Regex Baseline (why two layers)
**Question:** why not just use regex for PII?
**Result:** per-entity F1 — regex vs NER:

| Entity | Regex | NER |
|---|---|---|
| PERSON | **0.00** | 0.96 |
| EMAIL | 1.00 | 0.93 |
| PHONE | 1.00 | 0.97 |
| CARD | 1.00 | 0.99 |
| ADDRESS | 1.00 | 1.00 |

**Read it as:** regex is perfect on *structured* PII but **completely blind to names** (F1 0). NER recovers names at a <7% cost elsewhere. This is the empirical justification for the **hybrid regex-first + NER** design.
**Caveat:** regex scores 1.0 partly because the synthetic data uses canonical formats; obfuscated real PII ("name at gmail dot com") would degrade regex — not tested here.

## 09 — Pipeline Latency 🟡 *Partial*
**Question:** is the system fast enough for interactive use?
**Measured:** extraction API — **median 4.31 ms, mean 5.28 ms, p95 10.6 ms** (50 emails, localhost). Classifier INT8 — mean 66.29 ms (macOS CPU, single-thread).
**Pending:** the on-device Flutter legs (sanitization + end-to-end on a real phone) are **not yet measured** — the honest gap in the suite.
**Caveat:** extraction latency was localhost (network RTT ≈ 0); production Cloud Run adds cold-start (~7–10 s) and network time.

## 10 — Agentic AI vs Rule Baseline
**Question:** does the ReAct agent send the *right* notifications?
**Setup:** 5 scenarios (payment failure, trial ending, renewal, forgotten sub, spend alert) × 5 reps = **25 runs**, against the live `trigger_agent` endpoint. Compared to a simple rule baseline.
**Result:** both the agent and the baseline scored **precision 1.0, recall 1.0, F1 1.0** (25 TP, 0 FP, 0 FN). Each agent run used ~6 tool calls over 7 iterations in ~7–9 s, and the saved traces show correct reasoning (e.g. checks history first, reads `get_payment_failures`, emits a `high`-priority `payment_failed` alert with the right amount).
**Read it as:** on these clean scenarios the agent is perfectly accurate — and, crucially, its **reasoning traces are auditable**.
**Caveat (be upfront):** only **5 deterministic synthetic scenarios**; the rule baseline is an intentionally simple floor, not a strong competitor. Perfect scores here mean "no errors on easy, clean cases," **not** "perfect in the wild." This is the evaluation a panel will push hardest on — see Q3.1 in [panel_defense_prep.md](panel_defense_prep.md).

## 11 — User Study 🔴 *Pending*
**Planned:** a 10-question Likert survey (5 usability + 5 perceived-privacy) per [`evaluation/scripts/user_study_setup.md`](../evaluation/scripts/user_study_setup.md). **No human-subjects data collected yet.** If asked, present it as planned future work; note the convenience-sampling bias and that self-reported privacy ≠ objective privacy.

---

## Key takeaways for the presentation

1. **Classification is essentially solved** on this data — F1 0.99, zero false positives, and lossless 8× compression for mobile.
2. **Sanitization recall is the privacy headline** — 1.0 recall on names, phones, cards, addresses (test set) — but *say the synthetic-data caveat yourself* before the panel does.
3. **Privacy is free** — the privacy–utility experiment (07) shows sanitizing costs ~0% extraction accuracy, beating a published 2.2% threshold. This is your strongest single result.
4. **The hybrid PII design is justified empirically** (08), not just asserted — regex alone scores 0 on names.
5. **The agent is accurate and auditable** on clean scenarios (10) — but frame it honestly as a small deterministic test, with the user study and larger-scale agent eval as the clear next steps.
6. **Known gaps to own:** on-device latency (09) and the user study (11) are unfinished; extraction AMOUNT and PAYMENT_STATUS (03) are the weakest fields.

> Every result JSON in `evaluation/results/` carries its own `honest_limitations` block. Read them before the viva — they're already written in the exact language a good examiner respects.
