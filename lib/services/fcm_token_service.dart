import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

class FcmTokenService {
  FcmTokenService._();

  static StreamSubscription<String>? _refreshSub;

  /// Safe-fails on iOS Simulator (no APNs) and other FCM errors — never throws.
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

  /// Call once from MainShell.initState(); cancel the returned subscription in dispose().
  static StreamSubscription<String> listenForTokenRefresh(String userId) {
    _refreshSub?.cancel();
    _refreshSub = FirebaseMessaging.instance.onTokenRefresh.listen(
      (token) {
        if (!_isValidToken(token)) return;
        _writeToken(userId, token);
      },
      onError: (Object e) {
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

  static bool _isApnsError(FirebaseException e) {
    if (e.code == 'apns-token-not-set') return true;
    final msg = (e.message ?? '').toLowerCase();
    return msg.contains('apns');
  }

  // Guards against writing placeholder or empty strings to Firestore.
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
