import 'package:cloud_firestore/cloud_firestore.dart';

class AppNotification {
  final String id;
  final String serviceName;
  final String title;
  final String body;
  final String priority;
  final String notificationType;
  final String reasoning;
  final DateTime createdAt;
  final String status;
  final String? deepLink;
  final DateTime? sentAt;
  final String? fcmMessageId;
  final String? fcmError;

  const AppNotification({
    required this.id,
    required this.serviceName,
    required this.title,
    required this.body,
    required this.priority,
    required this.notificationType,
    required this.reasoning,
    required this.createdAt,
    required this.status,
    this.deepLink,
    this.sentAt,
    this.fcmMessageId,
    this.fcmError,
  });

  factory AppNotification.fromFirestore(DocumentSnapshot doc) {
    final d = doc.data() as Map<String, dynamic>;

    DateTime parseTimestamp(dynamic raw) {
      if (raw is Timestamp) return raw.toDate();
      return DateTime.now();
    }

    DateTime? parseOptionalTimestamp(dynamic raw) {
      if (raw is Timestamp) return raw.toDate();
      return null;
    }

    return AppNotification(
      id: doc.id,
      serviceName: d['service_name'] ?? '',
      title: d['title'] ?? '',
      body: d['body'] ?? '',
      priority: d['priority'] ?? 'low',
      notificationType: d['notification_type'] ?? 'summary',
      reasoning: d['reasoning'] ?? '',
      createdAt: parseTimestamp(d['created_at']),
      status: d['status'] ?? 'pending',
      deepLink: d['deep_link'] as String?,
      sentAt: parseOptionalTimestamp(d['sent_at']),
      fcmMessageId: d['fcm_message_id'] as String?,
      fcmError: d['fcm_error'] as String?,
    );
  }

  bool get isRead => status == 'read';

  AppNotification copyWith({String? status}) {
    return AppNotification(
      id: id,
      serviceName: serviceName,
      title: title,
      body: body,
      priority: priority,
      notificationType: notificationType,
      reasoning: reasoning,
      createdAt: createdAt,
      status: status ?? this.status,
      deepLink: deepLink,
      sentAt: sentAt,
      fcmMessageId: fcmMessageId,
      fcmError: fcmError,
    );
  }
}
