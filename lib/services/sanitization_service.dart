// Stage 1: regex for structured PII. Stage 2: DistilBERT NER for names/addresses.
import 'ner_sanitization_service.dart';

class SanitizationService {
  final NerSanitizationService _ner = NerSanitizationService();

  Future<void> load() async {
    await _ner.load();
  }

  void dispose() {
    _ner.dispose();
  }

  String sanitize(String text) {
    text = _stage1Regex(text);
    text = _ner.sanitize(text);
    return text;
  }

  String _stage1Regex(String text) {
    text = text.replaceAll(
      RegExp(r'[\w.+\-]+@[\w\-]+\.[\w.\-]+', caseSensitive: false),
      '[EMAIL]',
    );

    text = text.replaceAll(
      RegExp(r'https?://\S+', caseSensitive: false),
      '[URL]',
    );

    text = text.replaceAll(
      RegExp(r'\b(?:\d[ \-]?){15}\d\b'),
      '[CARD]',
    );

    text = text.replaceAll(
      RegExp(
        r'\b(?:ending\s+in|ending|last\s+4\s+digits?|xxxx)[:\s]*\d{4}\b',
        caseSensitive: false,
      ),
      '[CARD_LAST4]',
    );

    text = text.replaceAll(
      RegExp(
        r'(\+\d{1,3}[\s\-]?)?\(?\d{2,4}\)?[\s\-]?\d{3,4}[\s\-]?\d{4,6}',
      ),
      '[PHONE]',
    );

    // UK postcode e.g. SW1A 1AA
    text = text.replaceAll(
      RegExp(r'\b[A-Z]{1,2}\d[A-Z\d]?\s?\d[A-Z]{2}\b'),
      '[POSTCODE]',
    );

    // US ZIP e.g. 90210 or 10001-1234
    text = text.replaceAll(
      RegExp(r'\b\d{5}(?:-\d{4})?\b'),
      '[POSTCODE]',
    );

    return text;
  }
}
