import 'dart:convert';
import 'package:flutter_dotenv/flutter_dotenv.dart';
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
  // 30s timeout to handle Cloud Run cold start (~7-10s)
  // plus network RTT and model inference time.
  static const int timeoutSeconds = 30;
  static const _timeout = Duration(seconds: timeoutSeconds);

  // Fine-tuned BERT extraction service on Cloud Run (replaces the old spaCy
  // host). Configured via EXTRACTION_API_URL in .env; falls back to the Cloud
  // Run URL if the env isn't loaded (e.g. before dotenv.load runs) or the key
  // is missing.
  static const _defaultBaseUrl =
      'https://billsense-extraction-933138532033.us-central1.run.app';

  String get _baseUrl {
    final url = dotenv.isInitialized ? dotenv.env['EXTRACTION_API_URL'] : null;
    return (url != null && url.isNotEmpty) ? url : _defaultBaseUrl;
  }

  /// The extraction endpoint currently in use (env override or Cloud Run
  /// default). Exposed for diagnostics UI such as the pipeline debug screen.
  String get baseUrl => _baseUrl;

  Future<ExtractionResult> extract({
    required String sanitizedText,
    required String originalSubject,
  }) async {
    // Response values are mixed-type (e.g. AMOUNT_normalized is a float,
    // dates are ISO strings, any field may be null), so keep them as dynamic
    // and coerce per-field below — do NOT blanket-cast to String.
    final Map<String, dynamic> fields;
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

      fields = jsonDecode(response.body) as Map<String, dynamic>;
    } on ApiUnavailableException {
      rethrow;
    } catch (e) {
      throw ApiUnavailableException('Cannot reach extraction API: $e');
    }

    // Server returns EMAIL_TYPE/PAYMENT_STATUS from rule layers; fall back to local inference only if missing.
    final emailType = _str(fields['EMAIL_TYPE']) ??
        _inferEmailType(
          originalSubject,
          sanitizedText,
          _str(fields['FAILURE_REASON']),
          _str(fields['NEW_PLAN']),
          _str(fields['OLD_PLAN']),
        );

    final paymentStatus = _str(fields['PAYMENT_STATUS']) ??
        _inferPaymentStatus(
          emailType,
          sanitizedText,
          originalSubject,
        );

    return ExtractionResult(
      serviceName: _str(fields['SERVICE_NAME']),
      planType: _str(fields['PLAN_TYPE']),
      oldPlan: _str(fields['OLD_PLAN']),
      newPlan: _str(fields['NEW_PLAN']),
      // Prefer the normalized money/date fields — the raw AMOUNT/CURRENCY/
      // RENEWAL_DATE keys are free-text and often null or fragmented.
      amount: _amount(fields['AMOUNT_normalized']) ?? _str(fields['AMOUNT']),
      currency: _str(fields['CURRENCY_normalized']) ?? _str(fields['CURRENCY']),
      renewalDate: _str(fields['RENEWAL_DATE_normalized']) ??
          _str(fields['RENEWAL_DATE']),
      emailType: emailType,
      paymentStatus: paymentStatus,
      failureReason: _str(fields['FAILURE_REASON']),
      lastAccessDate: _str(fields['LAST_ACCESS_DATE_normalized']) ??
          _str(fields['LAST_ACCESS_DATE']),
    );
  }

  // Local fallback for when the server returns no EMAIL_TYPE. MUST return the
  // same snake_case vocabulary the server uses (see INSTANT_EMAIL_TYPES in
  // functions/instant_notifications.py and agent_tools.py), so the instant
  // notification layer and the in-app event UI handle both paths identically.
  String? _inferEmailType(
    String subject,
    String body,
    String? failureReason,
    String? newPlan,
    String? oldPlan,
  ) {
    final text = '${subject.toLowerCase()} ${body.toLowerCase()}';

    if (failureReason != null) { return 'payment_failure'; }
    if (text.contains('payment fail') ||
        text.contains('payment declined') ||
        text.contains('unable to charge') ||
        text.contains('card declined')) { return 'payment_failure'; }

    if ((oldPlan != null || newPlan != null) &&
        (text.contains('upgrade') ||
            text.contains('downgrade') ||
            text.contains('plan change') ||
            text.contains('switched'))) { return 'plan_upgrade_downgrade'; }

    if (text.contains('trial') ||
        text.contains('free trial') ||
        text.contains('trial period')) { return 'free_trial_ending'; }

    if (text.contains('cancel') ||
        text.contains('cancelled') ||
        text.contains('cancellation') ||
        text.contains('unsubscribe')) { return 'cancellation_confirmation'; }

    if (text.contains('renew') ||
        text.contains('renewal') ||
        text.contains('auto-renew') ||
        text.contains('will be charged')) { return 'renewal_reminder'; }

    if (text.contains('receipt') ||
        text.contains('invoice') ||
        text.contains('payment confirm') ||
        text.contains('successfully charged') ||
        text.contains('thank you for your payment')) { return 'billing_confirmation'; }

    // Passed the on-device subscription classifier and has a service name, so
    // the truthful default is "a subscription was detected".
    return 'subscription_confirmation';
  }

  String? _inferPaymentStatus(
    String? emailType,
    String body,
    String subject,
  ) {
    switch (emailType) {
      case 'payment_failure':
        return 'failed';
      case 'free_trial_ending':
        return 'trial';
      case 'billing_confirmation':
        return 'success';
      case 'renewal_reminder':
      case 'subscription_confirmation':
        final text = '${subject.toLowerCase()} ${body.toLowerCase()}';
        if (text.contains('fail') || text.contains('declined')) {
          return 'failed';
        }
        if (text.contains('success') || text.contains('confirm')) {
          return 'success';
        }
        return 'pending';
      case 'cancellation_confirmation':
        return 'cancelled';
      default:
        return null;
    }
  }

  /// Coerce a JSON value to a trimmed, non-empty string (or null).
  String? _str(dynamic value) {
    if (value == null) return null;
    final trimmed = value.toString().trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  /// Format the normalized amount (a JSON number, e.g. 590.0 or 15.49) into a
  /// clean string for storage. Drops the trailing ".0" on whole values.
  /// Tolerates a numeric string too. Returns null for null/non-numeric input.
  String? _amount(dynamic value) {
    if (value == null) return null;
    final num? n = value is num ? value : num.tryParse(value.toString().trim());
    if (n == null) return null;
    if (n == n.roundToDouble()) return n.toInt().toString();
    return n.toString();
  }
}
