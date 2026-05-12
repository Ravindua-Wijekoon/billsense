import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

/// All supported audit actions. Using constants prevents typos across call sites.
class AuditAction {
  // Auth
  static const signIn = 'user.signed_in';
  static const signOut = 'user.signed_out';

  // Onboarding
  static const termsAccepted = 'user.terms_accepted';
  static const termsDeclined = 'user.terms_declined';
  static const onboardingCompleted = 'user.onboarding_completed';

  // Gmail
  static const gmailSyncStarted = 'gmail.sync_started';
  static const gmailSyncCompleted = 'gmail.sync_completed';
  static const gmailEmailsFetched = 'gmail.emails_fetched';

  // Agent (written from Python, mirrored here for reference)
  static const agentRunStarted = 'agent.run_started';
  static const agentRunCompleted = 'agent.run_completed';

  // Notifications
  static const notificationDelivered = 'notification.delivered';

  // Data
  static const dataExported = 'data.exported';
}

class AuditLogService {
  static final _db = FirebaseFirestore.instance;
  static const _collection = 'audit_logs';
  static const _appVersion = '1.0.0';

  /// Write a single audit log entry. Silently drops on error — never crash
  /// the user's flow because of a logging failure.
  static Future<void> log({
    required String userId,
    required String action,
    Map<String, dynamic>? metadata,
  }) async {
    try {
      await _db.collection(_collection).add({
        'user_id': userId,
        'action': action,
        'metadata': metadata ?? {},
        'timestamp': FieldValue.serverTimestamp(),
        'app_version': _appVersion,
        'platform': defaultTargetPlatform.name,
        'firebase_uid': FirebaseAuth.instance.currentUser?.uid,
      });
    } catch (e) {
      // Never block user flow for a logging failure.
      debugPrint('[AuditLog] Failed to write "$action": $e');
    }
  }

  /// Fetch the last [limit] audit entries for a user, newest first.
  static Stream<QuerySnapshot> stream(String userId, {int limit = 100}) {
    return _db
        .collection(_collection)
        .where('user_id', isEqualTo: userId)
        .orderBy('timestamp', descending: true)
        .limit(limit)
        .snapshots();
  }
}
