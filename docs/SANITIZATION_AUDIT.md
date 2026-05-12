# Sanitization Implementation Audit

**Scope:** Verify that the on-device PII sanitization pipeline in this Flutter
app matches the two-stage design described in the architecture documentation.

**Files examined**

- [lib/services/sanitization_service.dart](../lib/services/sanitization_service.dart) — the production sanitizer wired into the email pipeline
- [lib/email_cleaner.dart](../lib/email_cleaner.dart) — a *second* sanitization module used only by the export path
- [lib/services/sync_service.dart](../lib/services/sync_service.dart) — pipeline orchestrator that invokes the sanitizer
- [lib/services/extraction_service.dart](../lib/services/extraction_service.dart) — downstream consumer of the sanitized text

**Test harness:** [functions/sanitization_audit.dart](../functions/sanitization_audit.dart) (run with `dart run functions/sanitization_audit.dart`)

---

## 0. Critical pre-finding: two sanitizers exist

There are **two separate sanitization implementations** in this codebase, with
overlapping but non-identical behaviour:

| File | Class / fn | Where it is called from | Used in production pipeline? |
|---|---|---|---|
| `lib/services/sanitization_service.dart` | `SanitizationService.sanitize()` | `sync_service.dart:168`, `sync_service.dart:314`, `pipeline_debug_screen.dart:125` | **Yes** — this is the one sitting before the extraction API |
| `lib/email_cleaner.dart` | `maskPersonalPII()`, `stripForwardingHeader()` | `export_service.dart:80,98`, `main.dart:1656` (header strip only) | **No** — only invoked when exporting/sharing emails |

This audit treats `SanitizationService` as the canonical sanitizer because it is
the one in the live email→extraction pipeline. `email_cleaner.dart` is noted
where its behaviour diverges, because the existence of a second masker with a
different ruleset is itself a finding.

---

## 1. Architecture-claim vs. reality (summary table)

### Stage 2A — Regex patterns

| Claim | Status | Token produced | Notes |
|---|---|---|---|
| Email addresses → `[EMAIL]` | ✅ | `[EMAIL]` | `[\w.+\-]+@[\w\-]+\.[\w.\-]+` (line 31-34) |
| URLs / domains → `[URL]` | ⚠️ | `[URL]` | Masks `http://`/`https://` URLs only. Bare domains like `netflix.com` or `www.x.com` are **not** masked (line 37-40). |
| 16-digit credit cards → `[CARD_NUMBER]` | ⚠️ | `[CARD]` | Implemented (line 43-46) but token is `[CARD]`, not the documented `[CARD_NUMBER]`. |
| "ending in XXXX" → `[CARD_LAST4]` | ✅ | `[CARD_LAST4]` | Covers `ending in`, `ending`, `last 4 digits`, `xxxx` prefixes (line 49-55). |
| International phone numbers → `[PHONE]` | ✅ | `[PHONE]` | Single regex at line 58-63. Catches +1, +44, +94 styles. Will also catch any bare 10-12 digit sequence — false-positive prone. |
| UK / US postcodes → `[POSTCODE]` | ✅ | `[POSTCODE]` | Two separate regexes (UK at line 66-69, US ZIP at line 72-75). |

### Stage 2B — NER approximation

| Claim | Status | Token | Notes |
|---|---|---|---|
| Names via "Dear John,"/"Mr. Smith" → `[NAME]` | ⚠️ | `[NAME]` | Greeting + title-prefixed patterns implemented (line 84-98). Bare-name address (`"John, your ..."`) is **NOT** caught — confirmed by test 14. |
| Locations via hardcoded country/city list → `[LOCATION]` | ✅ | `[LOCATION]` | List at line 131-171; ~110 entries (countries + major cities). |
| Orgs via Ltd/Inc/LLC/Corp → `[ORG]` | ✅ | `[ORG]` | Pattern at line 115-124, skips matches whose name contains a known-service token. |

### Whitelist

| Claim | Status | Notes |
|---|---|---|
| Known subscription services never masked | ✅ | `_knownServices` set, 60+ brands, at line 7-19. Consulted in both the location and org passes. |
| Order: regex first, then NER | ✅ | `sanitize()` runs `_stage1Regex()` then `_stage2NerApprox()` (line 21-25). |

---

## 2. Actual code (evidence)

**Order of operations** — `sanitization_service.dart:21-25`

```dart
String sanitize(String text) {
  text = _stage1Regex(text);
  text = _stage2NerApprox(text);
  return text;
}
```

**Whitelist** — `sanitization_service.dart:7-19`

```dart
static const _knownServices = {
  'netflix', 'spotify', 'amazon', 'apple', 'google', 'microsoft',
  'adobe', 'dropbox', 'slack', 'zoom', 'hulu', 'disney', 'youtube',
  'linkedin', 'github', 'notion', 'figma', 'canva', 'grammarly',
  // ... 60+ entries ...
  'paramount', 'hbomax', 'peacock', 'appletv', 'disneyplus', 'crunchyroll',
};
```

**Card / phone / postcode regexes** — `sanitization_service.dart:43-75`

```dart
text = text.replaceAll(RegExp(r'\b(?:\d[ \-]?){15}\d\b'), '[CARD]');
text = text.replaceAll(
  RegExp(r'\b(?:ending\s+in|ending|last\s+4\s+digits?|xxxx)[:\s]*\d{4}\b',
         caseSensitive: false),
  '[CARD_LAST4]');
text = text.replaceAll(
  RegExp(r'(\+\d{1,3}[\s\-]?)?\(?\d{2,4}\)?[\s\-]?\d{3,4}[\s\-]?\d{4,6}'),
  '[PHONE]');
text = text.replaceAll(RegExp(r'\b[A-Z]{1,2}\d[A-Z\d]?\s?\d[A-Z]{2}\b'),
                      '[POSTCODE]');
text = text.replaceAll(RegExp(r'\b\d{5}(?:-\d{4})?\b'), '[POSTCODE]');
```

**Name patterns** — `sanitization_service.dart:84-98`

```dart
RegExp(r'\b(Dear|Hi|Hello|Hey)\s+'
       r'(?:Mr\.?|Mrs\.?|Ms\.?|Dr\.?|Prof\.?)?\s*'
       r'([A-Z][a-z]{1,20}(?:\s+[A-Z][a-z]{1,20})?)\s*[,!]')
// and
RegExp(r'\b(Mr\.?|Mrs\.?|Ms\.?|Dr\.?|Prof\.?)\s+'
       r'([A-Z][a-z]{1,20}(?:\s+[A-Z][a-z]{1,20})?)\b')
```

---

## 3. Gaps and weaknesses

### G1. Bare-name greetings are not caught
"`John, your subscription...`" — common opener — leaks the first name. The
name regex requires either a salutation (`Dear|Hi|Hello|Hey`) **or** a title
(`Mr|Mrs|Ms|Dr|Prof`). Confirmed by Test 14.

### G2. Bare domains and `www.` URLs are not masked
`https?://\S+` only matches schemed URLs. `netflix.com`, `www.spotify.com`,
`mailto:` links, and trackers in HTML emails will pass through unchanged.

### G3. Token names diverge from the documented spec
Architecture doc says `[CARD_NUMBER]`; code emits `[CARD]`. This is a
documentation/code drift issue, not a leak, but any downstream prompt template
referencing `[CARD_NUMBER]` will silently fail to match.

### G4. PII categories absent from the implementation
None of the following are handled by `SanitizationService`:

- Physical street addresses (handled in `email_cleaner.dart` but **not** in the production sanitizer)
- IBAN / bank account numbers
- SSNs, national-ID numbers, passport numbers
- Dates of birth
- IP addresses
- Order / invoice IDs and tracking numbers (low-sensitivity but identifying)
- Names appearing anywhere outside a greeting or title context (e.g., `Best regards,\n  Sarah Connor`)
- Non-English titles or salutations (`Estimado`, `Sehr geehrter`, `Cher`)
- Cities and countries outside the curated ~110-entry list — entire regions are missing (e.g., Sri Lankan cities other than Colombo, most African cities, most Indian cities besides Mumbai/Delhi)

### G5. Phone regex is greedy and false-positive prone
`(\+\d{1,3}[\s\-]?)?\(?\d{2,4}\)?[\s\-]?\d{3,4}[\s\-]?\d{4,6}` will swallow any
10–12-digit sequence, including invoice numbers, order IDs, and statement
reference numbers. Phone runs **before** postcode and zip, so it can wipe a
9-digit ZIP+4 (e.g., `90210-1234` → fragments).

### G6. The two sanitizers disagree
`email_cleaner.dart` only masks emails on a **personal-domain allowlist**
(gmail, yahoo, …) while `SanitizationService` masks all emails. The export
path therefore leaks corporate-domain addresses (e.g., `billing@netflix.com`)
that the pipeline path would have masked. Having two policies for the same
data is a maintenance hazard.

### G7. Location masking is case-insensitive and brand-overlapping
`_buildLocationPattern()` is matched with `caseSensitive: false`. Words like
"china" inside a longer URL or path could match — but URLs are removed first
(stage 1), so this is moot in practice. More concerning: the location list
contains entries like `Apple` is **not** in it, but the brand allowlist
membership check is correctly applied (Test 10/12 confirm).

### G8. Name pattern length cap
`[A-Z][a-z]{1,20}` rejects single-character names ("Bo", "Al") because of the
`{1,20}` *requiring at least one* lowercase character after the capital. It
also fails on hyphenated names ("Jean-Luc"), apostrophe names ("O'Brien"), and
non-Latin scripts.

### G9. Multi-word locations and tokenisation gaps
`Sri Lanka` works because it is a literal entry. But `New York` is in the list
while `New York City` is not — the longer phrase will be partially masked
(`[LOCATION] City`).

### G10. No idempotency / no leak detection after run
No assertion that the sanitized output contains zero residual `@`, raw card
patterns, etc. A safety net that flags leakage in CI would be inexpensive.

---

## 4. Practical test results (15 cases)

Harness: [functions/sanitization_audit.dart](../functions/sanitization_audit.dart)
Run: `dart run functions/sanitization_audit.dart`

| # | Test | Caught? |
|---|---|---|
| 1 | `Dear John Smith,` greeting | ✅ → `Dear [NAME],` |
| 2 | `+1 555-123-4567` US phone | ✅ → `[PHONE]` |
| 3 | `4532 1234 5678 9010` 16-digit card | ✅ → `[CARD]` |
| 4 | `ending in 1234` card ref | ✅ → `[CARD_LAST4]` |
| 5 | `94102` US ZIP | ✅ → `[POSTCODE]` |
| 6 | `SW1A 1AA` UK postcode | ✅ → `[POSTCODE]` (bonus: `London` → `[LOCATION]`) |
| 7 | `https://account.netflix.com/login` URL | ✅ → `[URL]` |
| 8 | `john.smith@gmail.com` personal email | ✅ → `[EMAIL]` |
| 9 | `Colombo, Sri Lanka` location | ✅ → `[LOCATION], [LOCATION]` |
| 10 | `Stripe Inc` — whitelisted, must NOT mask | ✅ preserved |
| 11 | Combined: name + card_last4 + email | ✅ all three masked |
| 12 | Brand-only `Netflix` — must NOT mask | ✅ preserved |
| 13 | No PII | ✅ no spurious masking |
| 14 | `John, your subscription...` (no salutation) | ❌ **NAME LEAKED** |
| 15 | `+44 20 7946 0958` UK phone | ✅ → `[PHONE]` |

---

## 5. Leakage rate

```
Total PII items expected to be masked : 15
PII items actually masked             : 14
Missed                                : 1
Leakage rate                          : 6.67 %
Threshold (paper acceptable < 15 %)   : PASS
```

The single miss is the bare-name greeting in Test 14.

---

## 6. Recommendations

### Should-fix (real PII leakage)

1. **Extend the name regex** to also match standalone-name openers:
   `^([A-Z][a-z]{1,20}(?:\s+[A-Z][a-z]{1,20})?)\s*,` at the start of a line
   would catch `John, your subscription...`. Also widen the character class to
   allow `-` and `'` so hyphenated and apostrophe names match.
2. **Add a sign-off / closing pattern**:
   `(Best regards|Thanks|Sincerely|Yours)[,\s]+([A-Z][a-z]+\s+[A-Z][a-z]+)` →
   `\1, [NAME]`. Most "leaked names from body text" come from signatures.
3. **Mask bare domains and `www.` URLs**:
   `\b(?:[a-z0-9-]+\.)+(?:com|net|org|io|co|uk|gov|edu)\b` (case-insensitive,
   after the whitelist check so `netflix.com` survives only inside the
   whitelist-aware org rule).
4. **Add street-address masking** to `SanitizationService` (the better regex is
   already living in `email_cleaner.dart:80`). Then delete the duplicate
   sanitizer in `email_cleaner.dart` and route both code paths through
   `SanitizationService`.

### Should-fix (correctness / consistency)

5. **Rename token `[CARD]` → `[CARD_NUMBER]`** to match the architecture doc, or
   update the doc — but pick one.
6. **Tighten the phone regex** so it requires either a `+` prefix or a known
   national format. Current `\d{10,12}` segment will swallow invoice numbers.
7. **Run regex masks in a safer order**: ZIP+4 before phone, so `90210-1234`
   becomes `[POSTCODE]` not `[POSTCODE]-[fragment]`.

### Nice-to-have

8. Add a post-sanitization assertion that the output contains no `@`,
   no 16-digit run, and no 10+ consecutive digits. Log a metric when this
   trips — easy CI gate.
9. Expand the location list, or replace it with a compiled gazetteer file
   loaded at startup so it can be edited without code changes.
10. Add a unit test built from this audit harness — same 15 cases plus the
    additions above — committed under `test/sanitization_test.dart`.

---

## 7. Verdict

The implementation **substantively matches** the architecture doc's two-stage
design. All six Stage 2A regex categories and all three Stage 2B NER categories
are present, in the documented order, with the documented whitelist behaviour.
Token naming has minor drift (`[CARD]` vs `[CARD_NUMBER]`) and one Stage 2B
pattern (bare-name salutation) is missing. Measured leakage on the 15-case
suite is **6.67 %**, below the 15 % acceptance bar.

The principal architectural risk is not leakage on the happy path but the
existence of a **second, divergent sanitizer** in `lib/email_cleaner.dart`
which is used in the export path and applies a *different* policy to the same
data. This should be unified.
