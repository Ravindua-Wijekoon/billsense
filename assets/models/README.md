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
