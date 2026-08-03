import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:googleapis/gmail/v1.dart' as gmail;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'classification_service.dart';
import 'extraction_service.dart';
import 'firestore_service.dart';
import 'sanitization_service.dart';

class DetectedSubscription {
  const DetectedSubscription({
    required this.serviceName,
    required this.saved,
    this.amount,
    this.currency,
    this.emailType,
  });

  final String serviceName;
  final bool saved;
  final String? amount;
  final String? currency;
  final String? emailType;
}

class ProcessedEmail {
  const ProcessedEmail({
    required this.subject,
    required this.isSubscription,
    this.serviceName,
    this.amount,
    this.currency,
  });

  final String subject;
  final bool isSubscription;
  final String? serviceName;
  final String? amount;
  final String? currency;
}

class SyncProgress {
  SyncProgress({
    required this.stage,
    required this.processed,
    required this.total,
    required this.subscriptionsFound,
    this.detected = const [],
    this.emailLog = const [],
    this.currentEmail,
    this.error,
    this.isComplete = false,
    this.apiUnavailable = false,
  });

  final String stage;
  final int processed;
  final int total;
  final int subscriptionsFound;
  final List<DetectedSubscription> detected;
  final List<ProcessedEmail> emailLog;
  final String? currentEmail;
  final String? error;
  final bool isComplete;
  final bool apiUnavailable;
}

class SilentSyncResult {
  const SilentSyncResult({
    required this.emailsChecked,
    required this.subscriptionsFound,
    this.error,
  });

  final int emailsChecked;
  final int subscriptionsFound;
  final String? error;
}

class SyncService {
  static const _lastSyncKey = 'last_sync_timestamp';
  // Gmail message IDs that failed to process (extraction API down, Firestore
  // write failed, or fetch error) on a previous run. They sit behind the
  // `after:` watermark so an incremental query would never re-fetch them — we
  // persist their IDs and reprocess them explicitly until they succeed.
  static const _pendingRetryKey = 'pending_retry_ids';
  static const _maxEmails = 100;
  static const _chunkSize = 5;

  final ClassificationService _classifier;
  final SanitizationService _sanitizer = SanitizationService();
  final ExtractionService _extractor = ExtractionService();
  final FirestoreService _firestore = FirestoreService();

  SyncService({ClassificationService? classifier})
      : _classifier = classifier ?? ClassificationService();

  static String _cleanBody(String body) {
    var t = body;

    // HTML strip + entity decode; no-op for plain bodies.
    if (t.contains('<') && t.contains('>')) {
      // Remove hidden elements first — preheader spans stuffed with invisible
      // Unicode spacers (e.g. ͏ U+034F) waste BERT tokens before real content.
      t = t.replaceAll(RegExp(
        r'<[^>]+style="[^"]*display\s*:\s*none[^"]*"[^>]*>[\s\S]*?</[^>]+>',
        caseSensitive: false,
      ), ' ');
      t = t.replaceAll(RegExp(r'<style[^>]*>[\s\S]*?</style>', caseSensitive: false), ' ');
      t = t.replaceAll(RegExp(r'<script[^>]*>[\s\S]*?</script>', caseSensitive: false), ' ');
      t = t.replaceAll(RegExp(r'<!--[\s\S]*?-->'), ' ');
      t = t.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n');
      t = t.replaceAll(RegExp(r'</(p|div|tr|li|h[1-6])>', caseSensitive: false), '\n');
      t = t.replaceAll(RegExp(r'<[^>]+>'), ' ');
      t = t
          .replaceAll('&nbsp;', ' ')
          .replaceAll('&amp;', '&')
          .replaceAll('&lt;', '<')
          .replaceAll('&gt;', '>')
          .replaceAll('&quot;', '"')
          .replaceAll('&#39;', "'")
          .replaceAll('&apos;', "'");
      t = t.replaceAllMapped(
        RegExp(r'&#(\d+);'),
        (m) => String.fromCharCode(int.parse(m.group(1)!)),
      );
    }

    // Quoted-printable artifacts some mailers leave in.
    t = t.replaceAll(RegExp(r'=\r?\n'), '');
    t = t.replaceAllMapped(
      RegExp(r'=([0-9A-Fa-f]{2})'),
      (m) {
        final code = int.tryParse(m.group(1)!, radix: 16);
        return code == null ? m.group(0)! : String.fromCharCode(code);
      },
    );

    // Zero-width and invisible Unicode characters, including U+034F (Combining
    // Grapheme Joiner) which Canva and other senders stuff into preheader spans
    // to push text off-screen — without stripping, these fill BERT's 512-token
    // window before the actual billing content, causing missed detections.
    t = t.replaceAll('͏', ''); // U+034F Combining Grapheme Joiner
    t = t.replaceAll(RegExp(r'[­͏ᅟᅠ឴឵​-‏‪-‮⁠-⁤⁪-⁯﻿￰-� ]'), '');

    // 3. URLs — tracking links with base64 params explode into [UNK] tokens.
    t = t.replaceAll(RegExp(r'https?://\S+', caseSensitive: false), '');
    t = t.replaceAll(RegExp(r'www\.\S+', caseSensitive: false), '');

    // Normalize whitespace BEFORE the line-anchored stripping below. HTML→text
    // conversion leaves stray spaces around newlines (e.g. ". \n \n You're"),
    // which break the `\n`-anchored footer/reply/forwarded patterns — a footer
    // like "You're receiving this email because…" would otherwise survive and
    // mislead extraction (Canva → promotional_discount). Collapsing here gives
    // those patterns the clean `\nKeyword` they expect.
    t = t.replaceAll(RegExp(r'[ \t]+'), ' ');
    t = t.replaceAll(RegExp(r' *\n *'), '\n');
    t = t.replaceAll(RegExp(r'\n{3,}'), '\n\n');

    // Forwarded-header blocks; loops to peel nested Fwd: chains while keeping body.
    final fwdRegex = RegExp(
      r'-{3,}\s*(?:forwarded message|original message|begin forwarded message)\s*-{3,}\s*\n(?:[A-Za-z\-]+:[^\n]*\n)+',
      caseSensitive: false,
    );
    for (int i = 0; i < 4 && fwdRegex.hasMatch(t); i++) {
      t = t.replaceAll(fwdRegex, '');
    }

    // "On <date>, X wrote:" reply intros.
    t = t.replaceAll(
      RegExp(
        r'^On\s+.+?\s+wrote:\s*$',
        caseSensitive: false,
        multiLine: true,
      ),
      '',
    );

    // Quoted reply lines.
    t = t.replaceAll(RegExp(r'^>.*$', multiLine: true), '');

    // Outlook inline reply header block (From/Sent/To/Cc/Subject).
    t = t.replaceAll(
      RegExp(
        r'^From:\s.+?\n(?:Sent|Date|To|Cc|Subject):[^\n]*\n(?:(?:Sent|Date|To|Cc|Subject):[^\n]*\n)+',
        caseSensitive: false,
        multiLine: true,
      ),
      '',
    );

    // Sig/footer markers — drop everything after the first match.
    t = t.replaceAll(
      RegExp(
        r'(?:\n-- \n|\nSent from my (?:iPhone|iPad|Android|Galaxy)\b|'
        r'\nGet Outlook for\b|'
        r'\nCONFIDENTIALITY NOTICE\b|'
        r'\nThis (?:e-?mail|message) (?:and any attachments|is intended)\b|'
        r"\nYou(?:['’]re| are) receiving this (?:email|message) because\b|"
        r"\nIf you (?:no longer wish|don['’]?t want) to receive\b|"
        r'\nTo unsubscribe\b|'
        r'\nUnsubscribe\b|'
        r'\nManage (?:your )?(?:email )?preferences\b|'
        r'\n©\s?\d{4}\b|'
        r'\n\(c\)\s?\d{4}\b)[\s\S]*$',
        caseSensitive: false,
      ),
      '',
    );

    // Dividers / emoji walls.
    t = t.replaceAll(RegExp(r'[─━═▬•▪◦●○★☆✦✧⋆]{3,}'), ' ');
    t = t.replaceAll(RegExp(r'[\u{1F300}-\u{1FAFF}\u{2600}-\u{27BF}]{3,}', unicode: true), ' ');

    // Repeated punctuation runs.
    t = t.replaceAllMapped(
      RegExp(r'([!?.\-_=*])\1{3,}'),
      (m) => m.group(1)! * 2,
    );

    // Whitespace normalization — must run last.
    t = t.replaceAll(RegExp(r'[ \t]+'), ' ');
    t = t.replaceAll(RegExp(r' *\n *'), '\n');
    t = t.replaceAll(RegExp(r'\n{3,}'), '\n\n');

    return t.trim();
  }

  Stream<SyncProgress> sync({
    required GoogleSignInAccount account,
    required String userId,
    bool fullSync = false,
  }) async* {
    debugPrint('[Sync] Starting (fullSync=$fullSync, userId=$userId)');

    yield SyncProgress(
      stage: 'Initializing classifier…',
      processed: 0,
      total: 0,
      subscriptionsFound: 0,
    );

    await Future.wait([
      _classifier.initialize(),
      _sanitizer.load(),
    ]);
    debugPrint('[Sync] Classifier + sanitizer ready');

    yield SyncProgress(
      stage: 'Fetching emails…',
      processed: 0,
      total: 0,
      subscriptionsFound: 0,
    );

    final headers = await account.authHeaders;
    final authClient = _AuthClient(headers);
    final gmailApi = gmail.GmailApi(authClient);

    List<String> messageIds;
    try {
      messageIds = await _fetchMessageIds(gmailApi, userId, fullSync);
    } finally {
      authClient.close();
    }

    // Reverse to oldest→newest so Firestore upserts converge on latest state.
    messageIds = messageIds.reversed.toList();

    // Reprocess emails that failed on an earlier run (they sit behind the
    // `after:` watermark and would otherwise never be re-fetched).
    final pending = await _loadPendingRetryIds();
    debugPrint('[Sync] Pending retry: ${pending.length} emails');
    messageIds = _mergeRetryIds(messageIds, pending);

    final total = messageIds.length;
    debugPrint('[Sync] Fetched $total email IDs (processing oldest → newest)');

    // Load the set of email IDs already processed by any device so we skip
    // them rather than re-extracting and creating duplicate Firestore docs.
    final processedEmailIds = await _firestore.getProcessedEmailIds(userId);
    debugPrint('[Sync] Already processed: ${processedEmailIds.length} emails');

    int processed = 0;
    int subscriptionsFound = 0;
    int apiErrors = 0;
    final detected = <DetectedSubscription>[];
    final emailLog = <ProcessedEmail>[];

    final headers2 = await account.authHeaders;
    final authClient2 = _AuthClient(headers2);
    final gmailApi2 = gmail.GmailApi(authClient2);

    try {
      for (int i = 0; i < messageIds.length; i += _chunkSize) {
        final chunk = messageIds.sublist(
          i,
          min(i + _chunkSize, messageIds.length),
        );

        final messages = await _fetchMessages(gmailApi2, chunk, pending);

        for (final msg in messages) {
          final id = msg.id;
          final subject = _headerValue(
                  msg.payload?.headers ?? [], 'Subject') ??
              '';
          final body = _extractBody(msg.payload) ?? '';
          // Extractor receives the sanitized version of this same shape.
          final modelInput = 'SUBJECT: $subject\n${preprocessEmailBody(body)}';
          final displaySubject = subject.isEmpty ? '(no subject)' : subject;

          // Skip emails already processed by another device.
          if (id != null && processedEmailIds.contains(id)) {
            pending.remove(id);
            processed++;
            debugPrint('[Sync] [$processed/$total] Already processed: "$displaySubject" — skipping');
            continue;
          }

          processed++;
          debugPrint('[Sync] [$processed/$total] Classifying: "$displaySubject"');

          yield SyncProgress(
            stage: 'Classifying…',
            processed: processed,
            total: total,
            subscriptionsFound: subscriptionsFound,
            detected: List.unmodifiable(detected),
            emailLog: List.unmodifiable(emailLog),
            currentEmail: displaySubject,
          );

          final isSubscription = await _classifier.isSubscription(modelInput);
          debugPrint('[Sync] [$processed/$total] → ${isSubscription ? "SUBSCRIPTION" : "not a bill"}');

          if (!isSubscription) {
            if (id != null) pending.remove(id);
            emailLog.add(ProcessedEmail(
              subject: displaySubject,
              isSubscription: false,
            ));
            yield SyncProgress(
              stage: 'Classifying…',
              processed: processed,
              total: total,
              subscriptionsFound: subscriptionsFound,
              detected: List.unmodifiable(detected),
              emailLog: List.unmodifiable(emailLog),
              currentEmail: displaySubject,
            );
            continue;
          }

          yield SyncProgress(
            stage: 'Sanitizing…',
            processed: processed,
            total: total,
            subscriptionsFound: subscriptionsFound,
            detected: List.unmodifiable(detected),
            emailLog: List.unmodifiable(emailLog),
            currentEmail: subject,
          );

          final sanitized = _sanitizer.sanitize(modelInput);
          debugPrint('[Sync] [$processed/$total] Sanitized. Extracting fields…');

          yield SyncProgress(
            stage: 'Extracting fields…',
            processed: processed,
            total: total,
            subscriptionsFound: subscriptionsFound,
            detected: List.unmodifiable(detected),
            emailLog: List.unmodifiable(emailLog),
            currentEmail: subject,
          );

          ExtractionResult extraction;
          try {
            extraction = await _extractor.extract(
              sanitizedText: sanitized,
              originalSubject: subject,
            );
          } on ApiUnavailableException catch (e) {
            apiErrors++;
            if (id != null) pending.add(id);
            debugPrint('[Sync] [$processed/$total] Extraction API unavailable: ${e.message}');
            emailLog.add(ProcessedEmail(
              subject: displaySubject,
              isSubscription: true,
            ));
            yield SyncProgress(
              stage: 'Extraction API unavailable — skipping',
              processed: processed,
              total: total,
              subscriptionsFound: subscriptionsFound,
              detected: List.unmodifiable(detected),
              emailLog: List.unmodifiable(emailLog),
              error: e.message,
              apiUnavailable: true,
            );
            continue;
          }

          debugPrint('[Sync] [$processed/$total] Extracted → service="${extraction.serviceName}" amount=${extraction.amount} ${extraction.currency} type=${extraction.emailType}');

          if (!extraction.hasServiceName) {
            if (id != null) pending.remove(id);
            debugPrint('[Sync] [$processed/$total] No service name — skipping');
            emailLog.add(ProcessedEmail(
              subject: displaySubject,
              isSubscription: true,
            ));
            continue;
          }

          yield SyncProgress(
            stage: 'Saving to Firestore…',
            processed: processed,
            total: total,
            subscriptionsFound: subscriptionsFound,
            detected: List.unmodifiable(detected),
            emailLog: List.unmodifiable(emailLog),
            currentEmail: extraction.serviceName,
          );

          bool saved = false;
          try {
            await Future.wait([
              _firestore.upsertSubscription(
                userId: userId,
                extraction: extraction,
                emailId: id ?? '',
              ),
              _firestore.addEvent(
                userId: userId,
                extraction: extraction,
                emailId: id ?? '',
              ),
            ]);
            saved = true;
            if (id != null) pending.remove(id);
            debugPrint('[Sync] [$processed/$total] Saved "${extraction.serviceName}" to Firestore');
          } catch (e) {
            saved = false;
            if (id != null) pending.add(id);
            debugPrint('[Sync] [$processed/$total] Firestore save failed: $e');
          }

          emailLog.add(ProcessedEmail(
            subject: displaySubject,
            isSubscription: true,
            serviceName: extraction.serviceName,
            amount: extraction.amount,
            currency: extraction.currency,
          ));
          detected.add(DetectedSubscription(
            serviceName: extraction.serviceName!,
            saved: saved,
            amount: extraction.amount,
            currency: extraction.currency,
            emailType: extraction.emailType,
          ));
          if (saved) { subscriptionsFound++; }

          yield SyncProgress(
            stage: 'Classifying…',
            processed: processed,
            total: total,
            subscriptionsFound: subscriptionsFound,
            detected: List.unmodifiable(detected),
            emailLog: List.unmodifiable(emailLog),
          );
        }
      }
    } finally {
      authClient2.close();
    }

    // Persist still-failing IDs so the next run retries them; the watermark
    // can advance safely because retries no longer depend on it.
    await _savePendingRetryIds(pending);

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _lastSyncKey,
      DateTime.now().toIso8601String(),
    );

    yield SyncProgress(
      stage: apiErrors > 0
          ? 'Sync complete ($apiErrors emails skipped — API unavailable)'
          : 'Sync complete',
      processed: processed,
      total: total,
      subscriptionsFound: subscriptionsFound,
      detected: List.unmodifiable(detected),
      emailLog: List.unmodifiable(emailLog),
      isComplete: true,
      apiUnavailable: apiErrors > 0,
    );
  }

  /// Runs the full pipeline silently for background polling (no UI stream).
  Future<SilentSyncResult> silentSync({
    required GoogleSignInAccount account,
    required String userId,
  }) async {
    try {
      await Future.wait([
        _classifier.initialize(),
        _sanitizer.load(),
      ]);

      final headers = await account.authHeaders;
      final authClient = _AuthClient(headers);
      final gmailApi = gmail.GmailApi(authClient);

      List<String> messageIds;
      try {
        messageIds = await _fetchMessageIds(gmailApi, userId, false);
      } finally {
        authClient.close();
      }

      if (messageIds.isEmpty) {
        return const SilentSyncResult(emailsChecked: 0, subscriptionsFound: 0);
      }

      messageIds = messageIds.reversed.toList();

      final pending = await _loadPendingRetryIds();
      messageIds = _mergeRetryIds(messageIds, pending);

      final processedEmailIds = await _firestore.getProcessedEmailIds(userId);

      final headers2 = await account.authHeaders;
      final authClient2 = _AuthClient(headers2);
      final gmailApi2 = gmail.GmailApi(authClient2);

      int subscriptionsFound = 0;

      try {
        for (int i = 0; i < messageIds.length; i += _chunkSize) {
          final chunk = messageIds.sublist(
            i,
            min(i + _chunkSize, messageIds.length),
          );

          final messages = await _fetchMessages(gmailApi2, chunk, pending);

          for (final msg in messages) {
            final id = msg.id;
            if (id != null && processedEmailIds.contains(id)) {
              pending.remove(id);
              continue;
            }

            final subject =
                _headerValue(msg.payload?.headers ?? [], 'Subject') ?? '';
            final body = _extractBody(msg.payload) ?? '';
            final modelInput = 'SUBJECT: $subject\n${preprocessEmailBody(body)}';

            final isSubscription = await _classifier.isSubscription(modelInput);
            if (!isSubscription) {
              if (id != null) pending.remove(id);
              continue;
            }

            final sanitized = _sanitizer.sanitize(modelInput);

            ExtractionResult extraction;
            try {
              extraction = await _extractor.extract(
                sanitizedText: sanitized,
                originalSubject: subject,
              );
            } on ApiUnavailableException {
              if (id != null) pending.add(id);
              continue;
            }

            if (!extraction.hasServiceName) {
              if (id != null) pending.remove(id);
              continue;
            }

            try {
              await Future.wait([
                _firestore.upsertSubscription(
                  userId: userId,
                  extraction: extraction,
                  emailId: id ?? '',
                ),
                _firestore.addEvent(
                  userId: userId,
                  extraction: extraction,
                  emailId: id ?? '',
                ),
              ]);
              subscriptionsFound++;
              if (id != null) pending.remove(id);
            } catch (_) {
              if (id != null) pending.add(id);
            }
          }
        }
      } finally {
        authClient2.close();
      }

      await _savePendingRetryIds(pending);

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_lastSyncKey, DateTime.now().toIso8601String());

      return SilentSyncResult(
        emailsChecked: messageIds.length,
        subscriptionsFound: subscriptionsFound,
      );
    } catch (e) {
      return SilentSyncResult(
        emailsChecked: 0,
        subscriptionsFound: 0,
        error: e.toString(),
      );
    }
  }

  Future<Set<String>> _loadPendingRetryIds() async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getStringList(_pendingRetryKey) ?? const <String>[]).toSet();
  }

  Future<void> _savePendingRetryIds(Set<String> ids) async {
    final prefs = await SharedPreferences.getInstance();
    if (ids.isEmpty) {
      await prefs.remove(_pendingRetryKey);
    } else {
      await prefs.setStringList(_pendingRetryKey, ids.toList());
    }
  }

  /// Merges the persisted retry IDs ahead of [windowIds] (which run
  /// oldest→newest), dropping any already in the window. Retries are prepended
  /// because they originate from earlier — and therefore older — sync windows.
  List<String> _mergeRetryIds(List<String> windowIds, Set<String> pending) {
    if (pending.isEmpty) return windowIds;
    final windowSet = windowIds.toSet();
    final retryIds = pending.where((id) => !windowSet.contains(id)).toList();
    return [...retryIds, ...windowIds];
  }

  /// Fetches full messages for [ids], tolerating per-message failures so one
  /// bad ID can't abort the whole sync. Transient failures are added to
  /// [pending] for a later retry; 404s (deleted emails) are removed so they
  /// don't retry forever.
  Future<List<gmail.Message>> _fetchMessages(
    gmail.GmailApi api,
    List<String> ids,
    Set<String> pending,
  ) async {
    final out = <gmail.Message>[];
    await Future.wait(ids.map((id) async {
      try {
        out.add(await api.users.messages.get('me', id, format: 'full'));
      } catch (e) {
        if (e.toString().contains('404')) {
          pending.remove(id);
        } else {
          pending.add(id);
        }
        debugPrint('[Sync] messages.get failed for $id: $e');
      }
    }));
    return out;
  }

  Future<List<String>> _fetchMessageIds(
    gmail.GmailApi api,
    String userId,
    bool fullSync,
  ) async {
    String? afterDate;
    if (!fullSync) {
      final prefs = await SharedPreferences.getInstance();
      final lastSync = prefs.getString(_lastSyncKey);
      debugPrint('[Sync] lastSyncKey raw value: $lastSync');
      if (lastSync != null) {
        final dt = DateTime.tryParse(lastSync);
        if (dt != null) {
          final epoch = dt.millisecondsSinceEpoch ~/ 1000;
          afterDate = 'after:$epoch';
        }
      }
    }
    debugPrint('[Sync] Gmail query — labelIds=[INBOX] q=$afterDate fullSync=$fullSync');

    final ids = <String>[];
    String? pageToken;
    try {
      do {
        final remaining = _maxEmails - ids.length;
        final response = await api.users.messages.list(
          'me',
          maxResults: remaining.clamp(1, 100),
          labelIds: ['INBOX'],
          q: afterDate,
          pageToken: pageToken,
        );
        final batch = response.messages ?? [];
        debugPrint('[Sync] Gmail page returned ${batch.length} messages, nextPageToken=${response.nextPageToken}');
        for (final ref in batch) {
          if (ref.id != null) { ids.add(ref.id!); }
        }
        pageToken = response.nextPageToken;
      } while (pageToken != null &&
          pageToken.isNotEmpty &&
          ids.length < _maxEmails);
    } catch (e) {
      debugPrint('[Sync] Gmail list error: $e');
      rethrow;
    }

    return ids;
  }

  /// Raw body — text/plain preferred, text/html fallback. Cleaning lives in `preprocessEmailBody()`.
  String? _extractBody(gmail.MessagePart? part) {
    final plain = _findPart(part, 'text/plain');
    if (plain != null && plain.trim().isNotEmpty) return plain;

    final html = _findPart(part, 'text/html');
    if (html != null && html.trim().isNotEmpty) return html;

    final fallback = part?.body?.data;
    return fallback != null ? _decodeBase64(fallback) : null;
  }

  String? _findPart(gmail.MessagePart? part, String mimeType) {
    if (part == null) return null;
    if (part.mimeType == mimeType) {
      final data = part.body?.data;
      if (data != null) return _decodeBase64(data);
    }
    for (final sub in part.parts ?? []) {
      final result = _findPart(sub, mimeType);
      if (result != null && result.trim().isNotEmpty) return result;
    }
    return null;
  }

  String _decodeBase64(String data) {
    final normalized = base64Url.normalize(data);
    return utf8.decode(base64Url.decode(normalized));
  }

  String? _headerValue(List<gmail.MessagePartHeader> headers, String name) {
    for (final h in headers) {
      if ((h.name ?? '').toLowerCase() == name.toLowerCase()) {
        return h.value;
      }
    }
    return null;
  }
}

/// Matches the `body_sanitized` column the extraction model was trained on.
String preprocessEmailBody(String body) => SyncService._cleanBody(body);

class _AuthClient extends http.BaseClient {
  _AuthClient(this._headers) : _inner = http.Client();
  final Map<String, String> _headers;
  final http.Client _inner;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    request.headers.addAll(_headers);
    return _inner.send(request);
  }

  @override
  void close() => _inner.close();
}
