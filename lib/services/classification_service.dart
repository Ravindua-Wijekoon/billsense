import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'package:onnxruntime/onnxruntime.dart';
import 'tokenizer_service.dart';

class ClassificationService {
  static const _modelAsset = 'assets/models/subscription_classifier.onnx';

  OrtSession? _session;
  OrtSessionOptions? _sessionOptions;
  final TokenizerService _tokenizer = TokenizerService();
  bool _initialized = false;

  Future<void> initialize() async {
    if (_initialized) return;
    OrtEnv.instance.init();
    final rawAsset = await rootBundle.load(_modelAsset);
    final bytes = rawAsset.buffer.asUint8List();
    _sessionOptions = OrtSessionOptions();
    _session = OrtSession.fromBuffer(bytes, _sessionOptions!);
    await _tokenizer.load();
    _initialized = true;
  }

  /// Returns label + softmax confidence for both classes.
  Future<({bool isSubscription, double confidence, double score0, double score1})>
      classifyDetailed(String text) async {
    if (!_initialized) await initialize();
    final session = _session;
    if (session == null) {
      return (isSubscription: false, confidence: 0.0, score0: 0.0, score1: 0.0);
    }

    try {
      final (:inputIds, :attentionMask) = _tokenizer.tokenize(text);
      final idsTensor = OrtValueTensor.createTensorWithDataList(
        Int64List.fromList(inputIds), [1, inputIds.length]);
      final maskTensor = OrtValueTensor.createTensorWithDataList(
        Int64List.fromList(attentionMask), [1, attentionMask.length]);
      final runOptions = OrtRunOptions();
      final outputs = session.run(runOptions, {'input_ids': idsTensor, 'attention_mask': maskTensor});
      idsTensor.release(); maskTensor.release(); runOptions.release();

      if (outputs.isEmpty || outputs.first == null) {
        return (isSubscription: false, confidence: 0.0, score0: 0.0, score1: 0.0);
      }
      final logits = outputs.first!.value as List?;
      for (final out in outputs) { out?.release(); }
      if (logits == null || logits.isEmpty) {
        return (isSubscription: false, confidence: 0.0, score0: 0.0, score1: 0.0);
      }
      final row = logits.first as List?;
      if (row == null || row.length < 2) {
        return (isSubscription: false, confidence: 0.0, score0: 0.0, score1: 0.0);
      }
      final s0 = (row[0] as num).toDouble();
      final s1 = (row[1] as num).toDouble();
      // Softmax
      final e0 = _exp(s0 - (s0 > s1 ? s0 : s1));
      final e1 = _exp(s1 - (s0 > s1 ? s0 : s1));
      final sum = e0 + e1;
      final p0 = e0 / sum;
      final p1 = e1 / sum;
      final isSub = s1 > s0;
      return (isSubscription: isSub, confidence: isSub ? p1 : p0, score0: p0, score1: p1);
    } catch (_) {
      return (isSubscription: false, confidence: 0.0, score0: 0.0, score1: 0.0);
    }
  }

  double _exp(double x) {
    if (x < -20) return 0.0;
    if (x > 20) return 4.85165e8;
    double result = 1.0;
    double term = 1.0;
    for (int i = 1; i <= 15; i++) {
      term *= x / i;
      result += term;
    }
    return result;
  }

  /// Returns true if the text is classified as a subscription email (label=1).
  Future<bool> isSubscription(String text) async {
    if (!_initialized) await initialize();
    final session = _session;
    if (session == null) return false;

    try {
      final (:inputIds, :attentionMask) = _tokenizer.tokenize(text);

      final idsTensor = OrtValueTensor.createTensorWithDataList(
        Int64List.fromList(inputIds),
        [1, inputIds.length],
      );
      final maskTensor = OrtValueTensor.createTensorWithDataList(
        Int64List.fromList(attentionMask),
        [1, attentionMask.length],
      );

      final runOptions = OrtRunOptions();
      final inputs = {
        'input_ids': idsTensor,
        'attention_mask': maskTensor,
      };

      final outputs = session.run(runOptions, inputs);

      idsTensor.release();
      maskTensor.release();
      runOptions.release();

      if (outputs.isEmpty || outputs.first == null) return false;

      // Output is logits shaped [1, 2]: [[score_0, score_1]]
      final logits = outputs.first!.value as List?;
      for (final out in outputs) {
        out?.release();
      }

      if (logits == null || logits.isEmpty) return false;
      final row = logits.first as List?;
      if (row == null || row.length < 2) return false;

      final score0 = (row[0] as num).toDouble();
      final score1 = (row[1] as num).toDouble();
      return score1 > score0;
    } catch (_) {
      return false;
    }
  }

  void dispose() {
    _session?.release();
    _sessionOptions?.release();
    OrtEnv.instance.release();
    _initialized = false;
  }
}
