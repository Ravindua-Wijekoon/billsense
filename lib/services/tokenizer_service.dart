import 'dart:convert';
import 'package:flutter/services.dart';

class TokenizerOutput {
  final List<int> inputIds;
  final List<int> attentionMask;
  final List<(int, int)> offsetMapping;

  const TokenizerOutput({
    required this.inputIds,
    required this.attentionMask,
    required this.offsetMapping,
  });
}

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

  // vocab.txt: one token per line, line index = token id.
  Future<void> loadFromVocabTxt(String assetPath) async {
    if (_vocab != null) return;
    final raw = await rootBundle.loadString(assetPath);
    final lines = raw.split('\n');
    final vocab = <String, int>{};
    for (int i = 0; i < lines.length; i++) {
      final token = lines[i].trimRight();
      if (token.isNotEmpty) vocab[token] = i;
    }
    _vocab = vocab;
  }

  TokenizerOutput tokenize(String text) {
    assert(_vocab != null, 'Call load() before tokenize()');
    final vocab = _vocab!;

    // Lowercase but don't trim — preserve offsetMapping indices into the original text.
    final lowered = text.toLowerCase();

    final ids = <int>[_clsId];
    final offsets = <(int, int)>[(-1, -1)];

    int pos = 0;
    final len = lowered.length;

    while (pos < len && ids.length < _maxLen - 1) {
      while (pos < len && _isWhitespace(lowered[pos])) { pos++; }
      if (pos >= len) break;

      final wordStart = pos;
      while (pos < len && !_isWhitespace(lowered[pos])) { pos++; }
      final wordEnd = pos;

      final word = lowered.substring(wordStart, wordEnd);
      final punctPieces = _splitOnPunctWithOffsets(word, wordStart);

      for (final (piece, pieceStart, pieceEnd) in punctPieces) {
        if (ids.length >= _maxLen - 1) break;

        final wpPieces = _wordpieceDecompose(piece, vocab);

        if (wpPieces.length == 1 && wpPieces[0] == '[UNK]') {
          ids.add(_unkId);
          offsets.add((pieceStart, pieceEnd));
        } else {
          int charPos = pieceStart;
          for (final wp in wpPieces) {
            if (ids.length >= _maxLen - 1) break;
            final pieceText = wp.startsWith('##') ? wp.substring(2) : wp;
            ids.add(vocab[wp] ?? _unkId);
            offsets.add((charPos, charPos + pieceText.length));
            charPos += pieceText.length;
          }
        }
      }
    }

    ids.add(_sepId);
    offsets.add((-1, -1));

    final realLen = ids.length;
    while (ids.length < _maxLen) {
      ids.add(_padId);
      offsets.add((-1, -1));
    }

    final mask = List<int>.generate(_maxLen, (i) => i < realLen ? 1 : 0);

    return TokenizerOutput(inputIds: ids, attentionMask: mask, offsetMapping: offsets);
  }

  // Greedy longest-match WordPiece; returns ['[UNK]'] if decomposition fails.
  List<String> _wordpieceDecompose(String token, Map<String, int> vocab) {
    if (token.isEmpty) return [];
    if (vocab.containsKey(token)) return [token];

    final pieces = <String>[];
    int start = 0;
    bool isFirst = true;

    while (start < token.length) {
      int end = token.length;
      String? found;

      while (end > start) {
        final sub = isFirst
            ? token.substring(start, end)
            : '##${token.substring(start, end)}';
        if (vocab.containsKey(sub)) {
          found = sub;
          break;
        }
        end--;
      }

      if (found == null) return ['[UNK]'];
      pieces.add(found);
      start = end;
      isFirst = false;
    }

    return pieces;
  }

  // wordOffset = start of this word in the full lowered string.
  List<(String, int, int)> _splitOnPunctWithOffsets(String word, int wordOffset) {
    if (word.isEmpty) return [];
    final parts = <(String, int, int)>[];
    var currentStart = 0;
    var current = StringBuffer();

    for (int i = 0; i < word.length; i++) {
      final ch = word[i];
      if (_isPunct(ch)) {
        if (current.isNotEmpty) {
          parts.add((current.toString(), wordOffset + currentStart, wordOffset + i));
          current.clear();
        }
        parts.add((ch, wordOffset + i, wordOffset + i + 1));
        currentStart = i + 1;
      } else {
        current.write(ch);
      }
    }
    if (current.isNotEmpty) {
      parts.add((current.toString(), wordOffset + currentStart, wordOffset + word.length));
    }

    return parts.where((t) => t.$1.isNotEmpty).toList();
  }

  bool _isWhitespace(String ch) =>
      ch == ' ' || ch == '\t' || ch == '\n' || ch == '\r';

  bool _isPunct(String ch) {
    const puncts = '!"#\$%&()*+,-./:;<=>?@[\\]^_{|}~';
    return puncts.contains(ch) || ch == "'" || ch == '`';
  }
}
