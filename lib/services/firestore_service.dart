import 'package:cloud_firestore/cloud_firestore.dart';
import '../models/subscription.dart';
import 'extraction_service.dart';

class FirestoreService {
  final _db = FirebaseFirestore.instance;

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
      final manuallyMarkedPaid =
          snap.exists && (snap.data()?['manually_marked_paid'] as bool? ?? false);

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

      // Once the user has manually marked this subscription as paid, don't let
      // an incoming email (e.g. an old PAYMENT_FAILED re-processed during a full
      // re-sync) overwrite the status back to failed. Dropping the key keeps the
      // existing value intact under the merge below.
      if (manuallyMarkedPaid) {
        data.remove('payment_status');
      }

      // Merge so existing fields not in this email are preserved.
      tx.set(ref, data, SetOptions(merge: true));
    });
  }

  /// Records a user's manual confirmation that a failed payment was actually
  /// paid. This is irreversible from the UI: it flips the subscription's status
  /// to success, sets the sticky [manually_marked_paid] guard so syncs can't
  /// revert it, and appends a user-injected PAYMENT_CONFIRMED event to the
  /// history timeline.
  Future<void> markSubscriptionPaid({
    required String userId,
    required String docId,
    required String serviceName,
    required String? amount,
    required String? currency,
    required DateTime paidDate,
  }) async {
    final batch = _db.batch();
    final paidTs = Timestamp.fromDate(paidDate);

    final subRef = _db.collection('subscriptions').doc(docId);
    batch.set(
      subRef,
      {
        'payment_status': 'success',
        'manually_marked_paid': true,
        'manual_paid_date': paidTs,
        'manual_paid_amount': amount,
        'manually_marked_at': FieldValue.serverTimestamp(),
        'last_updated': FieldValue.serverTimestamp(),
      },
      SetOptions(merge: true),
    );

    final eventRef = _db.collection('subscription_events').doc();
    batch.set(eventRef, {
      'user_id': userId,
      'service_name': serviceName,
      'email_type': 'PAYMENT_CONFIRMED',
      'amount': amount,
      'currency': currency,
      'renewal_date': null,
      'failure_reason': null,
      'last_access_date': null,
      'old_plan': null,
      'new_plan': null,
      // Use the user-chosen paid date so it sorts naturally in the timeline.
      'processed_at': paidTs,
      'raw_email_id': '',
      'injected_by_user': true,
    });

    await batch.commit();
  }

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

  Stream<int> unreadNotificationCount(String userId) {
    return _db
        .collection('notifications')
        .where('user_id', isEqualTo: userId)
        .where('status', isEqualTo: 'pending')
        .snapshots()
        .map((s) => s.docs.length);
  }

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
