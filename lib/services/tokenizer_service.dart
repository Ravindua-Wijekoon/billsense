import 'dart:convert';
import 'package:flutter/services.dart';

class TokenizerService {
  static const int _clsId = 101;
  static const int _sepId = 102;
  static const int _padId = 0;
  static const int _unkId = 100;
  static const int _maxLen = 256;

  Map<String, int>? _vocab;

  Future<void> load() async {
    if (_vocab != null) return;
    final raw = await rootBundle.loadString('assets/tokenizer.json');
    final json = jsonDecode(raw) as Map<String, dynamic>;
    final model = json['model'] as Map<String, dynamic>;
    final vocabRaw = model['vocab'] as Map<String, dynamic>;
    _vocab = vocabRaw.map((k, v) => MapEntry(k, v as int));
  }

  ({List<int> inputIds, List<int> attentionMask}) tokenize(String text) {
    assert(_vocab != null, 'Call load() before tokenize()');
    final vocab = _vocab!;

    // Normalize: lowercase, collapse whitespace
    final normalized = text.toLowerCase().trim();

    // Split on whitespace and basic punctuation
    final rawTokens = normalized
        .split(RegExp(r'[\s\t\n\r]+'))
        .expand((word) => _splitOnPunct(word))
        .toList();

    // Reserve 2 slots for [CLS] and [SEP]
    final maxBody = _maxLen - 2;
    final tokens = rawTokens.length > maxBody
        ? rawTokens.sublist(0, maxBody)
        : rawTokens;

    final ids = <int>[_clsId];
    for (final tok in tokens) {
      ids.add(_wordpieceLookup(tok, vocab));
    }
    ids.add(_sepId);

    final realLen = ids.length;
    while (ids.length < _maxLen) {
      ids.add(_padId);
    }

    final mask = List<int>.generate(
      _maxLen,
      (i) => i < realLen ? 1 : 0,
    );

    return (inputIds: ids, attentionMask: mask);
  }

  int _wordpieceLookup(String token, Map<String, int> vocab) {
    // Direct match
    if (vocab.containsKey(token)) return vocab[token]!;

    // Try subword decomposition (longest-match greedy)
    if (token.length > 1) {
      for (int end = token.length; end >= 1; end--) {
        final prefix = token.substring(0, end);
        if (vocab.containsKey(prefix)) return vocab[prefix]!;
      }
    }

    return _unkId;
  }

  List<String> _splitOnPunct(String word) {
    if (word.isEmpty) return [];
    final parts = <String>[];
    var current = StringBuffer();
    for (final ch in word.split('')) {
      if (_isPunct(ch)) {
        if (current.isNotEmpty) {
          parts.add(current.toString());
          current.clear();
        }
        parts.add(ch);
      } else {
        current.write(ch);
      }
    }
    if (current.isNotEmpty) parts.add(current.toString());
    return parts.where((s) => s.isNotEmpty).toList();
  }

  bool _isPunct(String ch) {
    const puncts = '!"#\$%&()*+,-./:;<=>?@[\\]^_{|}~';
    return puncts.contains(ch) || ch == "'" || ch == '`';
  }
}
