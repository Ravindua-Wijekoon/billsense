import 'dart:convert';
import 'package:http/http.dart' as http;

class ApiUnavailableException implements Exception {
  const ApiUnavailableException(this.message);
  final String message;
  @override
  String toString() => 'ApiUnavailableException: $message';
}

class ExtractionResult {
  ExtractionResult({
    this.serviceName,
    this.planType,
    this.oldPlan,
    this.newPlan,
    this.amount,
    this.currency,
    this.renewalDate,
    this.emailType,
    this.paymentStatus,
    this.failureReason,
    this.lastAccessDate,
  });

  final String? serviceName;
  final String? planType;
  final String? oldPlan;
  final String? newPlan;
  final String? amount;
  final String? currency;
  final String? renewalDate;
  final String? emailType;
  final String? paymentStatus;
  final String? failureReason;
  final String? lastAccessDate;

  bool get hasServiceName => serviceName != null && serviceName!.isNotEmpty;
}

class ExtractionService {
  static const _baseUrl = 'http://127.0.0.1:8001';
  static const _timeout = Duration(seconds: 15);

  Future<ExtractionResult> extract({
    required String sanitizedText,
    required String originalSubject,
  }) async {
    final Map<String, String?> fields;
    try {
      final response = await http
          .post(
            Uri.parse('$_baseUrl/extract'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'text': sanitizedText}),
          )
          .timeout(_timeout);

      if (response.statusCode != 200) {
        throw ApiUnavailableException(
            'Extraction API returned ${response.statusCode}');
      }

      final body = jsonDecode(response.body) as Map<String, dynamic>;
      fields = body.map((k, v) => MapEntry(k, v as String?));
    } on ApiUnavailableException {
      rethrow;
    } catch (e) {
      throw ApiUnavailableException('Cannot reach extraction API: $e');
    }

    // The server now returns EMAIL_TYPE and PAYMENT_STATUS directly from the
    // notebook's rule layers. Fall back to local inference only if missing.
    final emailType = _clean(fields['EMAIL_TYPE']) ??
        _inferEmailType(
          originalSubject,
          sanitizedText,
          fields['FAILURE_REASON'],
          fields['NEW_PLAN'],
          fields['OLD_PLAN'],
        );

    final paymentStatus = _clean(fields['PAYMENT_STATUS']) ??
        _inferPaymentStatus(
          emailType,
          sanitizedText,
          originalSubject,
        );

    return ExtractionResult(
      serviceName: _clean(fields['SERVICE_NAME']),
      planType: _clean(fields['PLAN_TYPE']),
      oldPlan: _clean(fields['OLD_PLAN']),
      newPlan: _clean(fields['NEW_PLAN']),
      amount: _clean(fields['AMOUNT']),
      currency: _clean(fields['CURRENCY']),
      renewalDate: _clean(fields['RENEWAL_DATE']),
      emailType: emailType,
      paymentStatus: paymentStatus,
      failureReason: _clean(fields['FAILURE_REASON']),
      lastAccessDate: _clean(fields['LAST_ACCESS_DATE']),
    );
  }

  String? _inferEmailType(
    String subject,
    String body,
    String? failureReason,
    String? newPlan,
    String? oldPlan,
  ) {
    final text = '${subject.toLowerCase()} ${body.toLowerCase()}';

    if (failureReason != null) { return 'PAYMENT_FAILED'; }
    if (text.contains('payment fail') ||
        text.contains('payment declined') ||
        text.contains('unable to charge') ||
        text.contains('card declined')) { return 'PAYMENT_FAILED'; }

    if ((oldPlan != null || newPlan != null) &&
        (text.contains('upgrade') ||
            text.contains('downgrade') ||
            text.contains('plan change') ||
            text.contains('switched'))) { return 'PLAN_CHANGE'; }

    if (text.contains('trial') ||
        text.contains('free trial') ||
        text.contains('trial period')) { return 'TRIAL_STARTED'; }

    if (text.contains('cancel') ||
        text.contains('cancelled') ||
        text.contains('cancellation') ||
        text.contains('unsubscribe')) { return 'CANCELLATION'; }

    if (text.contains('renew') ||
        text.contains('renewal') ||
        text.contains('auto-renew') ||
        text.contains('will be charged')) { return 'RENEWAL'; }

    if (text.contains('receipt') ||
        text.contains('invoice') ||
        text.contains('payment confirm') ||
        text.contains('successfully charged') ||
        text.contains('thank you for your payment')) { return 'PAYMENT_CONFIRMED'; }

    if (text.contains('subscription') || text.contains('billing')) {
      return 'SUBSCRIPTION_GENERAL';
    }

    return 'GENERAL';
  }

  String? _inferPaymentStatus(
    String? emailType,
    String body,
    String subject,
  ) {
    switch (emailType) {
      case 'PAYMENT_FAILED':
        return 'failed';
      case 'TRIAL_STARTED':
        return 'trial';
      case 'PAYMENT_CONFIRMED':
        return 'success';
      case 'RENEWAL':
      case 'SUBSCRIPTION_GENERAL':
        final text = '${subject.toLowerCase()} ${body.toLowerCase()}';
        if (text.contains('fail') || text.contains('declined')) {
          return 'failed';
        }
        if (text.contains('success') || text.contains('confirm')) {
          return 'success';
        }
        return 'pending';
      case 'CANCELLATION':
        return 'cancelled';
      default:
        return null;
    }
  }

  String? _clean(String? value) {
    if (value == null) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }
}
