import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'package:onnxruntime/onnxruntime.dart';
import 'tokenizer_service.dart';

class NerSanitizationService {
  static const _modelAsset =
      'assets/models/ner_sanitizer/ner_sanitization_model.onnx';
  static const _vocabAsset = 'assets/models/ner_sanitizer/vocab.txt';

  static const _labels = [
    'O',
    'B-PERSON', 'I-PERSON',
    'B-EMAIL',  'I-EMAIL',
    'B-PHONE',  'I-PHONE',
    'B-CARD',   'I-CARD',
    'B-ADDRESS','I-ADDRESS',
  ];

  static const _placeholders = {
    'PERSON':  '[NAME]',
    'EMAIL':   '[EMAIL]',
    'PHONE':   '[PHONE]',
    'CARD':    '[CARD]',
    'ADDRESS': '[ADDRESS]',
  };

  OrtSession? _session;
  OrtSessionOptions? _sessionOptions;
  final TokenizerService _tokenizer = TokenizerService();

  Future<void> load() async {
    OrtEnv.instance.init();
    await _tokenizer.loadFromVocabTxt(_vocabAsset);
    final rawAsset = await rootBundle.load(_modelAsset);
    final bytes = rawAsset.buffer.asUint8List();
    _sessionOptions = OrtSessionOptions();
    _session = OrtSession.fromBuffer(bytes, _sessionOptions!);
  }

  String sanitize(String text) {
    final session = _session;
    if (session == null) return text;

    try {
      final tokenized = _tokenizer.tokenize(text);

      final idsTensor = OrtValueTensor.createTensorWithDataList(
          Int64List.fromList(tokenized.inputIds), [1, 256]);
      final maskTensor = OrtValueTensor.createTensorWithDataList(
          Int64List.fromList(tokenized.attentionMask), [1, 256]);
      final runOptions = OrtRunOptions();

      final outputs = session.run(runOptions, {
        'input_ids': idsTensor,
        'attention_mask': maskTensor,
      });
      idsTensor.release();
      maskTensor.release();
      runOptions.release();

      if (outputs.isEmpty || outputs.first == null) return text;

      // logits shape: [1, 256, 11]
      final logits = outputs.first!.value as List?;
      for (final out in outputs) { out?.release(); }
      if (logits == null || logits.isEmpty) return text;

      final tokenLogits = logits.first as List?;
      if (tokenLogits == null) return text;

      final predictions = <int>[];
      for (final tokenRow in tokenLogits) {
        final scores = tokenRow as List;
        int maxIdx = 0;
        double maxVal = (scores[0] as num).toDouble();
        for (int i = 1; i < scores.length; i++) {
          final v = (scores[i] as num).toDouble();
          if (v > maxVal) {
            maxVal = v;
            maxIdx = i;
          }
        }
        predictions.add(maxIdx);
      }

      final spans = <({int start, int end, String type})>[];
      int? entityStart;
      int? entityEnd;
      String? entityType;

      void flushEntity() {
        if (entityStart != null) {
          spans.add((start: entityStart!, end: entityEnd!, type: entityType!));
          entityStart = null;
          entityEnd = null;
          entityType = null;
        }
      }

      final limit = predictions.length < tokenized.offsetMapping.length
          ? predictions.length
          : tokenized.offsetMapping.length;

      for (int i = 0; i < limit; i++) {
        final offset = tokenized.offsetMapping[i];
        if (offset == (-1, -1)) continue;

        final label = _labels[predictions[i]];

        if (label == 'O') {
          flushEntity();
        } else if (label.startsWith('B-')) {
          flushEntity();
          entityType = label.substring(2);
          entityStart = offset.$1;
          entityEnd = offset.$2;
        } else if (label.startsWith('I-')) {
          final type = label.substring(2);
          if (entityType != null && type == entityType) {
            entityEnd = offset.$2;
          } else {
            flushEntity();
          }
        }
      }
      flushEntity();

      // Replace end-to-start so earlier offsets stay valid.
      spans.sort((a, b) => b.start.compareTo(a.start));

      var result = text;
      for (final span in spans) {
        final placeholder = _placeholders[span.type] ?? '[ENTITY]';
        if (span.start >= 0 &&
            span.end <= result.length &&
            span.start < span.end) {
          result = result.substring(0, span.start) +
              placeholder +
              result.substring(span.end);
        }
      }
      return result;
    } catch (_) {
      return text;
    }
  }

  void dispose() {
    _session?.release();
    _sessionOptions?.release();
  }
}
