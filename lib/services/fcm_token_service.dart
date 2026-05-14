import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

class FcmTokenService {
  FcmTokenService._();

  static StreamSubscription<String>? _refreshSub;

  /// Requests notification permission, fetches the current FCM token, and
  /// writes it to `users/{userId}/fcm_token` in Firestore.
  ///
  /// Safe-fails on iOS Simulator (no APNs) and any other FCM errors — never
  /// throws, never crashes the app.
  static Future<void> registerToken(String userId) async {
    try {
      final messaging = FirebaseMessaging.instance;

      final settings = await messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );

      final status = settings.authorizationStatus;
      if (status == AuthorizationStatus.denied ||
          status == AuthorizationStatus.notDetermined) {
        return;
      }

      String? token;
      try {
        token = await messaging.getToken();
      } on FirebaseException catch (e) {
        if (_isApnsError(e)) {
          // Expected on iOS Simulator — no Apple Developer account needed.
          debugPrint(
            '[FcmTokenService] APNS not available (no Apple Developer account)'
            ' — FCM token will not be registered. Expected on iOS Simulator.',
          );
          return;
        }
        debugPrint('[FcmTokenService] getToken() FirebaseException: ${e.code} — ${e.message}');
        return;
      } catch (e) {
        debugPrint('[FcmTokenService] getToken() unexpected error: $e');
        return;
      }

      if (!_isValidToken(token)) return;
      await _writeToken(userId, token!);
    } catch (e) {
      debugPrint('[FcmTokenService] registerToken() unexpected error: $e');
    }
  }

  /// Starts listening for FCM token refreshes and writes the new token to
  /// Firestore automatically. Call once from MainShell.initState().
  ///
  /// Returns the subscription so the caller can cancel it in dispose().
  static StreamSubscription<String> listenForTokenRefresh(String userId) {
    _refreshSub?.cancel();
    _refreshSub = FirebaseMessaging.instance.onTokenRefresh.listen(
      (token) {
        if (!_isValidToken(token)) return;
        _writeToken(userId, token);
      },
      onError: (Object e) {
        // Refresh errors are non-fatal — log and continue.
        debugPrint('[FcmTokenService] onTokenRefresh error: $e');
      },
    );
    return _refreshSub!;
  }

  /// Clears the stored token on sign-out so stale tokens don't accumulate.
  static Future<void> clearToken(String userId) async {
    await FirebaseFirestore.instance
        .collection('users')
        .doc(userId)
        .set({'fcm_token': null}, SetOptions(merge: true));
  }

  // ── Private helpers ──────────────────────────────────────────────────────

  /// Returns true for APNS-related errors that are expected on iOS Simulator.
  static bool _isApnsError(FirebaseException e) {
    if (e.code == 'apns-token-not-set') return true;
    final msg = (e.message ?? '').toLowerCase();
    return msg.contains('apns');
  }

  /// A valid FCM token is a non-null, non-empty string of at least 20 chars.
  /// Guards against writing placeholder values or empty strings to Firestore.
  static bool _isValidToken(String? token) {
    return token != null && token.length >= 20;
  }

  static Future<void> _writeToken(String userId, String token) async {
    await FirebaseFirestore.instance
        .collection('users')
        .doc(userId)
        .set({'fcm_token': token}, SetOptions(merge: true));
  }
}
