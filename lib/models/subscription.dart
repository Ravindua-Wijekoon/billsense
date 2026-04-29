import 'package:cloud_firestore/cloud_firestore.dart';

class Subscription {
  Subscription({
    required this.docId,
    required this.userId,
    required this.serviceName,
    this.planType,
    this.amount,
    this.currency,
    this.nextRenewalDate,
    this.paymentStatus,
    this.emailType,
    required this.lastUpdated,
    required this.emailCount,
  });

  final String docId;
  final String userId;
  final String serviceName;
  final String? planType;
  final String? amount;
  final String? currency;
  final String? nextRenewalDate;
  final String? paymentStatus;
  final String? emailType;
  final DateTime lastUpdated;
  final int emailCount;

  factory Subscription.fromFirestore(DocumentSnapshot doc) {
    final d = doc.data() as Map<String, dynamic>;
    return Subscription(
      docId: doc.id,
      userId: d['user_id'] as String? ?? '',
      serviceName: d['service_name'] as String? ?? '',
      planType: d['plan_type'] as String?,
      amount: d['amount'] as String?,
      currency: d['currency'] as String?,
      nextRenewalDate: d['next_renewal_date'] as String?,
      paymentStatus: d['payment_status'] as String?,
      emailType: d['email_type'] as String?,
      lastUpdated: (d['last_updated'] as Timestamp?)?.toDate() ?? DateTime.now(),
      emailCount: d['email_count'] as int? ?? 1,
    );
  }

  Map<String, dynamic> toFirestore() => {
        'user_id': userId,
        'service_name': serviceName,
        'plan_type': planType,
        'amount': amount,
        'currency': currency,
        'next_renewal_date': nextRenewalDate,
        'payment_status': paymentStatus,
        'email_type': emailType,
        'last_updated': FieldValue.serverTimestamp(),
        'email_count': emailCount,
      };

  double? get amountDouble {
    if (amount == null) return null;
    return double.tryParse(amount!.replaceAll(RegExp(r'[^\d.]'), ''));
  }

  bool get isUpcomingRenewal {
    if (nextRenewalDate == null) return false;
    final d = DateTime.tryParse(nextRenewalDate!);
    if (d == null) return false;
    final now = DateTime.now();
    return d.isAfter(now) && d.isBefore(now.add(const Duration(days: 7)));
  }

  bool get isPaymentFailed => paymentStatus?.toLowerCase() == 'failed';
}

class SubscriptionEvent {
  SubscriptionEvent({
    required this.docId,
    required this.userId,
    required this.serviceName,
    this.emailType,
    this.amount,
    this.currency,
    this.renewalDate,
    this.failureReason,
    this.lastAccessDate,
    this.oldPlan,
    this.newPlan,
    required this.processedAt,
    required this.rawEmailId,
  });

  final String docId;
  final String userId;
  final String serviceName;
  final String? emailType;
  final String? amount;
  final String? currency;
  final String? renewalDate;
  final String? failureReason;
  final String? lastAccessDate;
  final String? oldPlan;
  final String? newPlan;
  final DateTime processedAt;
  final String rawEmailId;

  factory SubscriptionEvent.fromFirestore(DocumentSnapshot doc) {
    final d = doc.data() as Map<String, dynamic>;
    return SubscriptionEvent(
      docId: doc.id,
      userId: d['user_id'] as String? ?? '',
      serviceName: d['service_name'] as String? ?? '',
      emailType: d['email_type'] as String?,
      amount: d['amount'] as String?,
      currency: d['currency'] as String?,
      renewalDate: d['renewal_date'] as String?,
      failureReason: d['failure_reason'] as String?,
      lastAccessDate: d['last_access_date'] as String?,
      oldPlan: d['old_plan'] as String?,
      newPlan: d['new_plan'] as String?,
      processedAt:
          (d['processed_at'] as Timestamp?)?.toDate() ?? DateTime.now(),
      rawEmailId: d['raw_email_id'] as String? ?? '',
    );
  }

  Map<String, dynamic> toFirestore() => {
        'user_id': userId,
        'service_name': serviceName,
        'email_type': emailType,
        'amount': amount,
        'currency': currency,
        'renewal_date': renewalDate,
        'failure_reason': failureReason,
        'last_access_date': lastAccessDate,
        'old_plan': oldPlan,
        'new_plan': newPlan,
        'processed_at': FieldValue.serverTimestamp(),
        'raw_email_id': rawEmailId,
      };
}
