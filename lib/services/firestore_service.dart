import 'package:cloud_firestore/cloud_firestore.dart';
import '../models/subscription.dart';
import 'extraction_service.dart';

class FirestoreService {
  final _db = FirebaseFirestore.instance;

  // ── subscriptions collection ───────────────────────────────────────────────

  Future<List<Subscription>> getSubscriptions(String userId) async {
    final snap = await _db
        .collection('subscriptions')
        .where('user_id', isEqualTo: userId)
        .orderBy('last_updated', descending: true)
        .get();
    return snap.docs.map(Subscription.fromFirestore).toList();
  }

  Stream<List<Subscription>> subscriptionsStream(String userId) {
    return _db
        .collection('subscriptions')
        .where('user_id', isEqualTo: userId)
        .orderBy('last_updated', descending: true)
        .snapshots()
        .map((snap) => snap.docs.map(Subscription.fromFirestore).toList());
  }

  Future<void> upsertSubscription({
    required String userId,
    required ExtractionResult extraction,
    required String emailId,
  }) async {
    final service = extraction.serviceName ?? 'unknown';
    final plan = extraction.planType ?? extraction.newPlan ?? 'default';
    final docId = _buildDocId(userId, service, plan);

    final ref = _db.collection('subscriptions').doc(docId);

    await _db.runTransaction((tx) async {
      final snap = await tx.get(ref);
      final currentCount =
          snap.exists ? (snap.data()?['email_count'] as int? ?? 0) : 0;

      final data = {
        'user_id': userId,
        'service_name': service,
        'plan_type': extraction.planType,
        'amount': extraction.amount,
        'currency': extraction.currency,
        'next_renewal_date': extraction.renewalDate,
        'payment_status': extraction.paymentStatus,
        'email_type': extraction.emailType,
        'last_updated': FieldValue.serverTimestamp(),
        'email_count': currentCount + 1,
      };

      // Upsert: merge so existing fields not in this email are preserved.
      tx.set(ref, data, SetOptions(merge: true));
    });
  }

  // ── subscription_events collection ─────────────────────────────────────────

  Future<void> addEvent({
    required String userId,
    required ExtractionResult extraction,
    required String emailId,
  }) async {
    await _db.collection('subscription_events').add({
      'user_id': userId,
      'service_name': extraction.serviceName ?? 'unknown',
      'email_type': extraction.emailType,
      'amount': extraction.amount,
      'currency': extraction.currency,
      'renewal_date': extraction.renewalDate,
      'failure_reason': extraction.failureReason,
      'last_access_date': extraction.lastAccessDate,
      'old_plan': extraction.oldPlan,
      'new_plan': extraction.newPlan,
      'processed_at': FieldValue.serverTimestamp(),
      'raw_email_id': emailId,
    });
  }

  Future<List<SubscriptionEvent>> getEvents({
    required String userId,
    required String serviceName,
  }) async {
    final snap = await _db
        .collection('subscription_events')
        .where('user_id', isEqualTo: userId)
        .where('service_name', isEqualTo: serviceName)
        .orderBy('processed_at', descending: true)
        .limit(50)
        .get();
    return snap.docs.map(SubscriptionEvent.fromFirestore).toList();
  }

  // ── users collection ──────────────────────────────────────────────────────

  Future<bool> hasCompletedOnboarding(String userId) async {
    try {
      final doc = await _db.collection('users').doc(userId).get();
      if (!doc.exists) return false;
      return (doc.data()?['onboarding_completed'] as bool?) ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<Map<String, dynamic>?> getUserProfile(String userId) async {
    try {
      final doc = await _db.collection('users').doc(userId).get();
      return doc.exists ? doc.data() : null;
    } catch (_) {
      return null;
    }
  }

  // ── notifications collection ───────────────────────────────────────────────

  Stream<int> unreadNotificationCount(String userId) {
    return _db
        .collection('notifications')
        .where('user_id', isEqualTo: userId)
        .where('status', isEqualTo: 'pending')
        .snapshots()
        .map((s) => s.docs.length);
  }

  // ── helpers ────────────────────────────────────────────────────────────────

  String _buildDocId(String userId, String service, String plan) {
    final safeUser = _slug(userId);
    final safeService = _slug(service);
    final safePlan = _slug(plan);
    return '${safeUser}_${safeService}_$safePlan';
  }

  String _slug(String s) => s
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]'), '_')
      .replaceAll(RegExp(r'_+'), '_')
      .replaceAll(RegExp(r'^_|_$'), '');
}
