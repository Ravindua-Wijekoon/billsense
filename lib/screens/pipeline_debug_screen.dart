import 'package:flutter/material.dart';

import '../services/classification_service.dart';
import '../services/extraction_service.dart';
import '../services/firestore_service.dart';
import '../services/sanitization_service.dart';
import '../services/sync_service.dart';

const _sampleEmail = '''SUBJECT: Your Netflix subscription receipt

Dear Customer,

Thank you for your payment of \$15.99 for the Netflix Standard plan.

Your next billing date is January 15, 2025.

Amount charged: \$15.99 USD
Plan: Standard (2 screens)
Account: customer@example.com

If you have any questions, visit netflix.com/account.

Netflix Support''';

class PipelineDebugScreen extends StatefulWidget {
  const PipelineDebugScreen({super.key, required this.userId});
  final String userId;

  @override
  State<PipelineDebugScreen> createState() => _PipelineDebugScreenState();
}

class _PipelineDebugScreenState extends State<PipelineDebugScreen> {
  final _controller = TextEditingController(text: _sampleEmail);
  final _classifier = ClassificationService();
  final _sanitizer = SanitizationService();
  final _extractor = ExtractionService();
  final _firestore = FirestoreService();

  _StageState _classifyState = _StageState.idle;
  _StageState _sanitizeState = _StageState.idle;
  _StageState _extractState = _StageState.idle;
  _StageState _dbState = _StageState.idle;

  bool? _isSubscription;
  double? _confidence;
  double? _score0;
  double? _score1;

  String? _sanitized;
  ExtractionResult? _extraction;

  String? _classifyError;
  String? _extractError;
  String? _dbError;

  final List<String> _logs = [];
  bool _running = false;

  void _log(String msg) {
    final ts = DateTime.now().toIso8601String().substring(11, 23);
    // ignore: avoid_print
    print('[Pipeline] $msg');
    setState(() => _logs.add('[$ts] $msg'));
  }

  /// Turn an extraction failure into a clear, actionable description for the
  /// pipeline log and the on-screen error card. The ExtractionService funnels
  /// every failure into ApiUnavailableException, so we inspect the message to
  /// tell apart cold-start timeouts, server errors, and connectivity issues.
  ({String headline, String? hint}) _classifyExtractionError(Object e) {
    final msg = e.toString();
    final lower = msg.toLowerCase();
    final url = _extractor.baseUrl;

    if (lower.contains('timeout') || lower.contains('timed out')) {
      return (
        headline: 'Request timed out after ${ExtractionService.timeoutSeconds}s',
        hint: 'Cloud Run likely cold-starting (it scales to zero when idle). '
            'The first request loads the model — wait ~15s and retry.',
      );
    }

    final status = RegExp(r'returned (\d{3})').firstMatch(msg);
    if (status != null) {
      final code = int.parse(status.group(1)!);
      if (code >= 500) {
        return (
          headline: 'Server error HTTP $code from $url',
          hint: 'The extraction service crashed or ran out of memory loading '
              'the model. Check Cloud Run logs.',
        );
      }
      return (
        headline: 'Request rejected HTTP $code from $url',
        hint: 'The server rejected the request (bad payload or wrong path).',
      );
    }

    if (lower.contains('socketexception') ||
        lower.contains('connection refused') ||
        lower.contains('failed host lookup') ||
        lower.contains('network is unreachable')) {
      return (
        headline: 'Cannot reach $url',
        hint: 'No network, or the service is down / URL is wrong. '
            'Check the device connection and EXTRACTION_API_URL in .env.',
      );
    }

    if (lower.contains('formatexception') || lower.contains('unexpected character')) {
      return (
        headline: 'Bad response from $url',
        hint: 'The server returned a non-JSON body.',
      );
    }

    return (headline: msg, hint: null);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _runPipeline() async {
    if (_running) return;
    setState(() {
      _running = true;
      _classifyState = _StageState.idle;
      _sanitizeState = _StageState.idle;
      _extractState = _StageState.idle;
      _dbState = _StageState.idle;
      _isSubscription = null;
      _confidence = null;
      _score0 = null;
      _score1 = null;
      _sanitized = null;
      _extraction = null;

      _classifyError = null;
      _extractError = null;
      _dbError = null;
      _logs.clear();
    });

    _log('Pipeline started. userId=${widget.userId}');
    final rawInput = _controller.text.trim();
    // Mirror the production pipeline so the debug view matches what the model sees.
    final text = preprocessEmailBody(rawInput);
    if (text.length != rawInput.length) {
      _log('Preprocess: ${rawInput.length} → ${text.length} chars after cleanup');
    }

    _log('Stage 1: initializing classifier...');
    setState(() => _classifyState = _StageState.running);
    try {
      await _classifier.initialize();
      _log('Stage 1: classifier initialized, running inference...');
      final result = await _classifier.classifyDetailed(text);
      _log('Stage 1: done. isSubscription=${result.isSubscription} confidence=${(result.confidence*100).toStringAsFixed(1)}%');
      setState(() {
        _isSubscription = result.isSubscription;
        _confidence = result.confidence;
        _score0 = result.score0;
        _score1 = result.score1;
        _classifyState = _StageState.done;
      });
    } catch (e) {
      _log('Stage 1 ERROR: $e');
      setState(() {
        _classifyError = e.toString();
        _classifyState = _StageState.error;
        _running = false;
      });
      return;
    }

    _log('Stage 2: loading NER model...');
    setState(() => _sanitizeState = _StageState.running);
    try {
      await _sanitizer.load();
    } catch (e) {
      _log('Stage 2 load ERROR: $e');
      setState(() {
        _sanitizeState = _StageState.error;
        _running = false;
      });
      return;
    }
    _log('Stage 2: running sanitization...');
    final sanitized = _sanitizer.sanitize(text);
    _log('Stage 2: done. original=${text.length} chars → sanitized=${sanitized.length} chars');
    setState(() {
      _sanitized = sanitized;
      _sanitizeState = _StageState.done;
    });

    if (_isSubscription != true) {
      _log('Not a subscription email — stopping after stage 2');
      setState(() => _running = false);
      return;
    }

    _log('Stage 3: sending to extraction API at ${_extractor.baseUrl}...');
    setState(() => _extractState = _StageState.running);
    try {
      final subject = _parseSubject(text);
      final extraction = await _extractor.extract(
        sanitizedText: sanitized,
        originalSubject: subject,
      );
      _log('Stage 3: done. serviceName=${extraction.serviceName} amount=${extraction.amount} emailType=${extraction.emailType}');
      setState(() {
        _extraction = extraction;
        _extractState = _StageState.done;
      });
    } catch (e) {
      final info = _classifyExtractionError(e);
      _log('Stage 3 FAILED: ${info.headline}');
      if (info.hint != null) _log('  ↳ ${info.hint}');
      _log('  ↳ raw: $e');
      setState(() {
        _extractError = info.hint != null
            ? '${info.headline}\n\n${info.hint}'
            : info.headline;
        _extractState = _StageState.error;
        _dbError = 'Skipped — extraction did not complete';
        _dbState = _StageState.error;
        _running = false;
      });
      return;
    }

    final extraction = _extraction!;

    setState(() => _dbState = _StageState.running);
    if (!extraction.hasServiceName) {
      _log('Stage 4: skipped — no service name in extraction result');
      setState(() {
        _dbError = 'Skipped — no service name extracted. Check Stage 3 output.';
        _dbState = _StageState.error;
        _running = false;
      });
      return;
    }
    _log('Stage 4: writing to Firestore. service=${extraction.serviceName}');
    try {
      await Future.wait([
        _firestore.upsertSubscription(
          userId: widget.userId,
          extraction: extraction,
          emailId: 'debug_test',
        ),
        _firestore.addEvent(
          userId: widget.userId,
          extraction: extraction,
          emailId: 'debug_test',
        ),
      ]);
      _log('Stage 4: done. Written to subscriptions + subscription_events');
      setState(() {
        _dbState = _StageState.done;
      });
    } catch (e) {
      _log('Stage 4 ERROR: $e');
      setState(() {
        _dbError = e.toString();
        _dbState = _StageState.error;
      });
    }

    setState(() => _running = false);
  }

  String _parseSubject(String text) {
    final lines = text.split('\n');
    for (final line in lines) {
      if (line.toUpperCase().startsWith('SUBJECT:')) {
        return line.substring(8).trim();
      }
    }
    return '';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      backgroundColor: theme.colorScheme.surfaceContainerLowest,
      appBar: AppBar(title: const Text('Pipeline Diagnostics')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
        children: [
          _inputCard(theme),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _running ? null : _runPipeline,
              icon: _running
                  ? const SizedBox(
                      width: 18, height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.play_arrow_rounded),
              label: Text(_running ? 'Running…' : 'Run Pipeline'),
            ),
          ),
          const SizedBox(height: 24),
          _stageCard(
            theme,
            index: 1,
            title: 'Classification',
            subtitle: 'On-device DistilBERT (ONNX)',
            icon: Icons.psychology_rounded,
            state: _classifyState,
            content: _classifyContent(theme),
          ),
          const SizedBox(height: 12),
          _stageCard(
            theme,
            index: 2,
            title: 'Sanitization',
            subtitle: 'Regex + NER DistilBERT INT8 (on-device)',
            icon: Icons.security_rounded,
            state: _sanitizeState,
            content: _sanitizeContent(theme),
          ),
          const SizedBox(height: 12),
          _stageCard(
            theme,
            index: 3,
            title: 'Extraction',
            subtitle: 'FastAPI BERT server (Cloud Run)',
            icon: Icons.data_object_rounded,
            state: _extractState,
            content: _extractContent(theme),
          ),
          const SizedBox(height: 12),
          _stageCard(
            theme,
            index: 4,
            title: 'Firestore Save',
            subtitle: 'Firebase Cloud Database',
            icon: Icons.cloud_done_rounded,
            state: _dbState,
            content: _dbContent(theme),
          ),
          if (_logs.isNotEmpty) ...[
            const SizedBox(height: 24),
            Text('Debug log', style: theme.textTheme.titleSmall
                ?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFF1A1A2E),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: _logs.map((l) => Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(l, style: const TextStyle(
                    fontSize: 11, color: Color(0xFF00FF88),
                    fontFamily: 'monospace')),
                )).toList(),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _inputCard(ThemeData theme) {
    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: theme.colorScheme.outlineVariant, width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Row(
              children: [
                Icon(Icons.email_outlined, size: 16, color: theme.colorScheme.primary),
                const SizedBox(width: 6),
                Text('Test Email', style: theme.textTheme.labelLarge
                    ?.copyWith(color: theme.colorScheme.primary, fontWeight: FontWeight.w700)),
                const Spacer(),
                TextButton(
                  onPressed: () => setState(() => _controller.text = _sampleEmail),
                  child: const Text('Reset sample'),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: TextField(
              controller: _controller,
              maxLines: 8,
              style: theme.textTheme.bodySmall?.copyWith(fontFamily: 'monospace'),
              decoration: InputDecoration(
                filled: true,
                fillColor: theme.colorScheme.surfaceContainerLowest,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(color: theme.colorScheme.outlineVariant),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _stageCard(
    ThemeData theme, {
    required int index,
    required String title,
    required String subtitle,
    required IconData icon,
    required _StageState state,
    required Widget? content,
  }) {
    Color stateColor;
    IconData stateIcon;
    switch (state) {
      case _StageState.idle:
        stateColor = theme.colorScheme.outline;
        stateIcon = Icons.radio_button_unchecked;
      case _StageState.running:
        stateColor = theme.colorScheme.primary;
        stateIcon = Icons.pending_rounded;
      case _StageState.done:
        stateColor = Colors.green.shade600;
        stateIcon = Icons.check_circle_rounded;
      case _StageState.error:
        stateColor = Colors.red.shade500;
        stateIcon = Icons.error_rounded;
    }

    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: state == _StageState.running
              ? theme.colorScheme.primary.withValues(alpha: 0.5)
              : theme.colorScheme.outlineVariant,
          width: state == _StageState.running ? 1.5 : 0.8,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                Container(
                  width: 32, height: 32,
                  decoration: BoxDecoration(
                    color: stateColor.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Center(
                    child: state == _StageState.running
                        ? SizedBox(width: 16, height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2, color: stateColor))
                        : Icon(stateIcon, size: 16, color: stateColor),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Stage $index: $title',
                          style: theme.textTheme.bodyMedium
                              ?.copyWith(fontWeight: FontWeight.w700)),
                      Text(subtitle,
                          style: theme.textTheme.bodySmall
                              ?.copyWith(color: theme.colorScheme.outline)),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: stateColor.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    state.name.toUpperCase(),
                    style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: stateColor),
                  ),
                ),
              ],
            ),
          ),
          if (content != null) ...[
            Divider(height: 1, color: theme.colorScheme.outlineVariant),
            Padding(padding: const EdgeInsets.all(14), child: content),
          ],
        ],
      ),
    );
  }

  Widget? _classifyContent(ThemeData theme) {
    if (_classifyError != null) {
      return _errorText(theme, _classifyError!);
    }
    if (_isSubscription == null) return null;

    final isSub = _isSubscription!;
    final pct = ((_confidence ?? 0) * 100).toStringAsFixed(1);
    final p0 = ((_score0 ?? 0) * 100).toStringAsFixed(1);
    final p1 = ((_score1 ?? 0) * 100).toStringAsFixed(1);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(
              isSub ? Icons.check_circle_rounded : Icons.cancel_rounded,
              color: isSub ? Colors.green.shade600 : Colors.orange.shade600,
              size: 20,
            ),
            const SizedBox(width: 8),
            Text(
              isSub ? 'Subscription email detected' : 'Not a subscription email',
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
                color: isSub ? Colors.green.shade700 : Colors.orange.shade700,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        _barRow(theme, 'Not subscription', double.parse(p0) / 100, Colors.grey.shade400, '$p0%'),
        const SizedBox(height: 6),
        _barRow(theme, 'Subscription', double.parse(p1) / 100, Colors.green.shade500, '$p1%'),
        const SizedBox(height: 8),
        Text('Confidence: $pct%',
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.outline)),
      ],
    );
  }

  Widget _barRow(ThemeData theme, String label, double value, Color color, String pct) {
    return Row(
      children: [
        SizedBox(
          width: 110,
          child: Text(label, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.outline)),
        ),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: value.clamp(0.0, 1.0),
              minHeight: 8,
              backgroundColor: theme.colorScheme.surfaceContainerHighest,
              color: color,
            ),
          ),
        ),
        const SizedBox(width: 8),
        SizedBox(
          width: 40,
          child: Text(pct, style: theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600)),
        ),
      ],
    );
  }

  Widget? _sanitizeContent(ThemeData theme) {
    if (_sanitized == null) return null;

    final original = _controller.text.trim();
    final redactedCount = RegExp(r'\[(EMAIL|PHONE|CARD|CARD_LAST4|URL|POSTCODE|NAME|ADDRESS)\]')
        .allMatches(_sanitized!)
        .length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.shield_rounded, size: 16, color: Colors.green.shade600),
            const SizedBox(width: 6),
            Text(
              '$redactedCount item${redactedCount == 1 ? "" : "s"} redacted',
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600, color: Colors.green.shade700),
            ),
          ],
        ),
        if (redactedCount > 0) ...[
          const SizedBox(height: 8),
          _redactedChips(theme),
        ],
        const SizedBox(height: 10),
        Text('Sanitized output:', style: theme.textTheme.labelSmall
            ?.copyWith(color: theme.colorScheme.outline)),
        const SizedBox(height: 4),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerLowest,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: theme.colorScheme.outlineVariant),
          ),
          child: Text(
            _sanitized!.length > 400 ? '${_sanitized!.substring(0, 400)}…' : _sanitized!,
            style: theme.textTheme.bodySmall?.copyWith(fontFamily: 'monospace', fontSize: 11),
          ),
        ),
        if (original != _sanitized) ...[
          const SizedBox(height: 6),
          Text(
            'Characters: ${original.length} → ${_sanitized!.length}',
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.outline),
          ),
        ],
      ],
    );
  }

  Widget _redactedChips(ThemeData theme) {
    final tags = RegExp(r'\[(EMAIL|PHONE|CARD|CARD_LAST4|URL|POSTCODE|NAME|ADDRESS)\]')
        .allMatches(_sanitized!)
        .map((m) => m.group(0)!)
        .toSet()
        .toList();
    return Wrap(
      spacing: 6,
      runSpacing: 4,
      children: tags.map((tag) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: Colors.orange.shade50,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: Colors.orange.shade200),
        ),
        child: Text(tag, style: TextStyle(
            fontSize: 11, fontWeight: FontWeight.w600, color: Colors.orange.shade800)),
      )).toList(),
    );
  }

  Widget? _extractContent(ThemeData theme) {
    if (_extractError != null) return _errorText(theme, _extractError!);
    final e = _extraction;
    if (e == null) return null;

    final rows = <_KV>[
      _KV('Service name', e.serviceName),
      _KV('Plan type', e.planType),
      _KV('Old plan', e.oldPlan),
      _KV('New plan', e.newPlan),
      _KV('Amount', e.amount != null ? '${e.amount} ${e.currency ?? ""}' : null),
      _KV('Next renewal', e.renewalDate),
      _KV('Email type', e.emailType),
      _KV('Payment status', e.paymentStatus),
      _KV('Failure reason', e.failureReason),
      _KV('Last access', e.lastAccessDate),
    ].where((r) => r.value != null).toList();

    if (rows.isEmpty) {
      return Text('No fields extracted.',
          style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.outline));
    }

    return Column(
      children: rows.map((r) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 110,
              child: Text(r.key, style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.outline)),
            ),
            Expanded(
              child: Text(r.value!, style: theme.textTheme.bodySmall
                  ?.copyWith(fontWeight: FontWeight.w600)),
            ),
          ],
        ),
      )).toList(),
    );
  }

  Widget? _dbContent(ThemeData theme) {
    if (_dbError != null) return _errorText(theme, _dbError!);
    if (_dbState != _StageState.done) return null;

    return Row(
      children: [
        Icon(Icons.check_circle_rounded, color: Colors.green.shade600, size: 18),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            'Saved to Firestore — subscriptions collection',
            style: theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }

  Widget _errorText(ThemeData theme, String msg) {
    return Text(msg,
        style: theme.textTheme.bodySmall?.copyWith(color: Colors.red.shade600));
  }
}

enum _StageState { idle, running, done, error }

class _KV {
  const _KV(this.key, this.value);
  final String key;
  final String? value;
}
