import 'dart:async';
import 'dart:convert';
import 'dart:math';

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

class SyncProgress {
  SyncProgress({
    required this.stage,
    required this.processed,
    required this.total,
    required this.subscriptionsFound,
    this.detected = const [],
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
  static const _maxEmails = 100;
  static const _chunkSize = 5;

  final ClassificationService _classifier;
  final SanitizationService _sanitizer = SanitizationService();
  final ExtractionService _extractor = ExtractionService();
  final FirestoreService _firestore = FirestoreService();

  SyncService({ClassificationService? classifier})
      : _classifier = classifier ?? ClassificationService();

  Stream<SyncProgress> sync({
    required GoogleSignInAccount account,
    required String userId,
    bool fullSync = false,
  }) async* {
    yield SyncProgress(
      stage: 'Initializing classifier…',
      processed: 0,
      total: 0,
      subscriptionsFound: 0,
    );

    await _classifier.initialize();

    yield SyncProgress(
      stage: 'Fetching emails…',
      processed: 0,
      total: 0,
      subscriptionsFound: 0,
    );

    // Build Gmail API client.
    final headers = await account.authHeaders;
    final authClient = _AuthClient(headers);
    final gmailApi = gmail.GmailApi(authClient);

    List<String> messageIds;
    try {
      messageIds = await _fetchMessageIds(gmailApi, userId, fullSync);
    } finally {
      authClient.close();
    }

    final total = messageIds.length;
    int processed = 0;
    int subscriptionsFound = 0;
    int apiErrors = 0;
    final detected = <DetectedSubscription>[];

    // Re-open client for message fetching.
    final headers2 = await account.authHeaders;
    final authClient2 = _AuthClient(headers2);
    final gmailApi2 = gmail.GmailApi(authClient2);

    try {
      for (int i = 0; i < messageIds.length; i += _chunkSize) {
        final chunk = messageIds.sublist(
          i,
          min(i + _chunkSize, messageIds.length),
        );

        final messages = await Future.wait(
          chunk.map((id) => gmailApi2.users.messages.get(
                'me',
                id,
                format: 'full',
              )),
        );

        for (final msg in messages) {
          final subject = _headerValue(
                  msg.payload?.headers ?? [], 'Subject') ??
              '';
          final body = _extractBody(msg.payload) ?? '';
          final emailText = 'SUBJECT: $subject\n$body';

          processed++;
          yield SyncProgress(
            stage: 'Classifying…',
            processed: processed,
            total: total,
            subscriptionsFound: subscriptionsFound,
            detected: List.unmodifiable(detected),
            currentEmail: subject.isEmpty ? '(no subject)' : subject,
          );

          final isSubscription = await _classifier.isSubscription(emailText);
          if (!isSubscription) { continue; }

          yield SyncProgress(
            stage: 'Sanitizing…',
            processed: processed,
            total: total,
            subscriptionsFound: subscriptionsFound,
            detected: List.unmodifiable(detected),
            currentEmail: subject,
          );

          final sanitized = _sanitizer.sanitize(emailText);

          yield SyncProgress(
            stage: 'Extracting fields…',
            processed: processed,
            total: total,
            subscriptionsFound: subscriptionsFound,
            detected: List.unmodifiable(detected),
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
            yield SyncProgress(
              stage: 'Extraction API unavailable — skipping',
              processed: processed,
              total: total,
              subscriptionsFound: subscriptionsFound,
              detected: List.unmodifiable(detected),
              error: e.message,
              apiUnavailable: true,
            );
            continue;
          }

          if (!extraction.hasServiceName) { continue; }

          yield SyncProgress(
            stage: 'Saving to Firestore…',
            processed: processed,
            total: total,
            subscriptionsFound: subscriptionsFound,
            detected: List.unmodifiable(detected),
            currentEmail: extraction.serviceName,
          );

          bool saved = false;
          try {
            await Future.wait([
              _firestore.upsertSubscription(
                userId: userId,
                extraction: extraction,
                emailId: msg.id ?? '',
              ),
              _firestore.addEvent(
                userId: userId,
                extraction: extraction,
                emailId: msg.id ?? '',
              ),
            ]);
            saved = true;
          } catch (_) {
            saved = false;
          }

          detected.add(DetectedSubscription(
            serviceName: extraction.serviceName!,
            saved: saved,
            amount: extraction.amount,
            currency: extraction.currency,
            emailType: extraction.emailType,
          ));
          if (saved) { subscriptionsFound++; }
        }
      }
    } finally {
      authClient2.close();
    }

    // Persist sync timestamp.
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
      isComplete: true,
      apiUnavailable: apiErrors > 0,
    );
  }

  /// Runs the full sync pipeline silently (no UI stream).
  /// Used for automatic background polling.
  Future<SilentSyncResult> silentSync({
    required GoogleSignInAccount account,
    required String userId,
  }) async {
    try {
      await _classifier.initialize();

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

          final messages = await Future.wait(
            chunk.map((id) =>
                gmailApi2.users.messages.get('me', id, format: 'full')),
          );

          for (final msg in messages) {
            final subject =
                _headerValue(msg.payload?.headers ?? [], 'Subject') ?? '';
            final body = _extractBody(msg.payload) ?? '';
            final emailText = 'SUBJECT: $subject\n$body';

            final isSubscription = await _classifier.isSubscription(emailText);
            if (!isSubscription) continue;

            final sanitized = _sanitizer.sanitize(emailText);

            ExtractionResult extraction;
            try {
              extraction = await _extractor.extract(
                sanitizedText: sanitized,
                originalSubject: subject,
              );
            } on ApiUnavailableException {
              continue;
            }

            if (!extraction.hasServiceName) continue;

            try {
              await Future.wait([
                _firestore.upsertSubscription(
                  userId: userId,
                  extraction: extraction,
                  emailId: msg.id ?? '',
                ),
                _firestore.addEvent(
                  userId: userId,
                  extraction: extraction,
                  emailId: msg.id ?? '',
                ),
              ]);
              subscriptionsFound++;
            } catch (_) {}
          }
        }
      } finally {
        authClient2.close();
      }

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

  Future<List<String>> _fetchMessageIds(
    gmail.GmailApi api,
    String userId,
    bool fullSync,
  ) async {
    String? afterDate;
    if (!fullSync) {
      final prefs = await SharedPreferences.getInstance();
      final lastSync = prefs.getString(_lastSyncKey);
      if (lastSync != null) {
        final dt = DateTime.tryParse(lastSync);
        if (dt != null) {
          // Gmail query uses epoch seconds.
          final epoch = dt.millisecondsSinceEpoch ~/ 1000;
          afterDate = 'after:$epoch';
        }
      }
    }

    final ids = <String>[];
    String? pageToken;
    do {
      final remaining = _maxEmails - ids.length;
      final response = await api.users.messages.list(
        'me',
        maxResults: remaining.clamp(1, 100),
        labelIds: ['INBOX'],
        q: afterDate,
        pageToken: pageToken,
      );
      for (final ref in response.messages ?? []) {
        if (ref.id != null) { ids.add(ref.id!); }
      }
      pageToken = response.nextPageToken;
    } while (pageToken != null &&
        pageToken.isNotEmpty &&
        ids.length < _maxEmails);

    return ids;
  }

  String? _extractBody(gmail.MessagePart? part) {
    if (part == null) { return null; }
    if (part.mimeType == 'text/plain') {
      final data = part.body?.data;
      if (data != null) { return _decodeBase64(data); }
    }
    for (final sub in part.parts ?? []) {
      final result = _extractBody(sub);
      if (result != null && result.trim().isNotEmpty) { return result; }
    }
    final fallback = part.body?.data;
    return fallback != null ? _decodeBase64(fallback) : null;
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
