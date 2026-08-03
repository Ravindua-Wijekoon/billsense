# On-device ML models

The `.onnx` model files used by this app are **not committed to git** (see `.gitignore`).
Before building or running the app, drop the following files into this directory:

```
assets/models/
├── subscription_classifier.onnx          # ~64 MB — classifies emails as subscriptions
└── ner_sanitizer/
    ├── ner_sanitization_model.onnx       # ~63 MB — DistilBERT NER for PII removal
    ├── vocab.txt                         # ~208 KB — WordPiece vocab
    └── tokenizer_config.json             # ~1 KB
```

## Where to get them

Ask a teammate, or pull from the team's model storage (Firebase Storage / Drive / S3).
Don't commit them — GitHub warns above 50 MB and blocks above 100 MB.

## Code references

- `lib/services/classification_service.dart` loads `subscription_classifier.onnx`
- `lib/services/ner_sanitization_service.dart` loads the `ner_sanitizer/` bundle
- `pubspec.yaml` declares both paths under `flutter: assets:`

If the files are missing at runtime, you'll see a `rootBundle.load` failure on app start.

## Troubleshooting

### Build error: `No file or variants found for asset: assets/models/subscription_classifier.onnx`

Also shows up as `Target debug_ios_bundle_flutter_assets failed: Failed to bundle asset
files` / `Command PhaseScriptExecution failed with a nonzero exit code` (iOS) or
`Error: unable to find directory entry in pubspec.yaml` (Android).

**Cause:** the model files above are gitignored and missing from your working tree.
`pubspec.yaml` declares them as assets, so Flutter aborts asset bundling when they're
absent. This is *not* a code bug.

**Fix:** copy the four files in from local model storage, then rebuild. The selected
production models are **DistilBERT INT8** (see `docs/` model-selection rationale):

```bash
# adjust the two source roots to wherever the trained models live locally
CLS="$HOME/Documents/FYR/classification_model/billsense_classification/models/distilbert"
SAN="$HOME/Documents/FYR/billsense_sanitization/models/distilbert-ner-sanitization/onnx_int8"

mkdir -p assets/models/ner_sanitizer
cp "$CLS/onnx/model_int8.onnx"   assets/models/subscription_classifier.onnx          # ~64 MB
cp "$SAN/model_quantized.onnx"   assets/models/ner_sanitizer/ner_sanitization_model.onnx  # ~63 MB
cp "$SAN/vocab.txt"              assets/models/ner_sanitizer/vocab.txt
cp "$SAN/tokenizer_config.json"  assets/models/ner_sanitizer/tokenizer_config.json
```

Source → destination mapping:

| Destination (in this repo)                              | Source file              |
|---                                                      |---                       |
| `assets/models/subscription_classifier.onnx`            | DistilBERT `onnx/model_int8.onnx` |
| `assets/models/ner_sanitizer/ner_sanitization_model.onnx` | NER sanitizer `onnx_int8/model_quantized.onnx` |
| `assets/models/ner_sanitizer/vocab.txt`                 | NER sanitizer `onnx_int8/vocab.txt` |
| `assets/models/ner_sanitizer/tokenizer_config.json`     | NER sanitizer `onnx_int8/tokenizer_config.json` |

Note: `assets/tokenizer.json` (the classifier's WordPiece tokenizer) **is** committed —
it's the shared `bert-base-uncased` tokenizer and is byte-identical for DistilBERT and
MobileBERT, so you don't need to copy it. To confirm you grabbed the matching classifier,
its `tokenizer.json` should hash-match the committed one:

```bash
shasum -a 256 assets/tokenizer.json "$CLS/pytorch/tokenizer.json"   # the two hashes must match
```

### Related: `The sandbox is not in sync with the Podfile.lock` (iOS)

Separate issue — fix by resyncing CocoaPods, then rebuild:

```bash
cd ios && pod install && cd ..
```
