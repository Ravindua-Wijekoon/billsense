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
    this.manuallyMarkedPaid = false,
    this.manualPaidDate,
    this.manualPaidAmount,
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

  /// True when the user manually confirmed a failed payment as paid. Once set,
  /// [FirestoreService.upsertSubscription] stops letting incoming emails
  /// overwrite [paymentStatus], so a full re-sync can't revert it.
  final bool manuallyMarkedPaid;

  /// The (non-future) date the user said they paid on.
  final DateTime? manualPaidDate;

  /// The amount the user confirmed they paid.
  final String? manualPaidAmount;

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
      manuallyMarkedPaid: d['manually_marked_paid'] as bool? ?? false,
      manualPaidDate: (d['manual_paid_date'] as Timestamp?)?.toDate(),
      manualPaidAmount: d['manual_paid_amount'] as String?,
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
        'manually_marked_paid': manuallyMarkedPaid,
        'manual_paid_date':
            manualPaidDate == null ? null : Timestamp.fromDate(manualPaidDate!),
        'manual_paid_amount': manualPaidAmount,
      };

  Subscription copyWith({
    String? paymentStatus,
    bool? manuallyMarkedPaid,
    DateTime? manualPaidDate,
    String? manualPaidAmount,
  }) {
    return Subscription(
      docId: docId,
      userId: userId,
      serviceName: serviceName,
      planType: planType,
      amount: amount,
      currency: currency,
      nextRenewalDate: nextRenewalDate,
      paymentStatus: paymentStatus ?? this.paymentStatus,
      emailType: emailType,
      lastUpdated: lastUpdated,
      emailCount: emailCount,
      manuallyMarkedPaid: manuallyMarkedPaid ?? this.manuallyMarkedPaid,
      manualPaidDate: manualPaidDate ?? this.manualPaidDate,
      manualPaidAmount: manualPaidAmount ?? this.manualPaidAmount,
    );
  }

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

  bool get isPaymentFailed =>
      !manuallyMarkedPaid && paymentStatus?.toLowerCase() == 'failed';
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
    this.injectedByUser = false,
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

  /// True for events created by the user (e.g. "mark as paid"), as opposed to
  /// events extracted from a billing email.
  final bool injectedByUser;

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
      injectedByUser: d['injected_by_user'] as bool? ?? false,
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
        'injected_by_user': injectedByUser,
      };
}
