import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models/subscription.dart';
import '../services/firestore_service.dart';

class SubscriptionDetailScreen extends StatefulWidget {
  const SubscriptionDetailScreen({
    super.key,
    required this.subscription,
    required this.userId,
  });

  final Subscription subscription;
  final String userId;

  @override
  State<SubscriptionDetailScreen> createState() =>
      _SubscriptionDetailScreenState();
}

class _SubscriptionDetailScreenState extends State<SubscriptionDetailScreen> {
  final _firestore = FirestoreService();
  List<SubscriptionEvent>? _events;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadEvents();
  }

  Future<void> _loadEvents() async {
    try {
      final events = await _firestore.getEvents(
        userId: widget.userId,
        serviceName: widget.subscription.serviceName,
      );
      if (!mounted) { return; }
      setState(() {
        _events = events;
        _error = null;
      });
    } catch (e) {
      if (!mounted) { return; }
      setState(() => _error = e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sub = widget.subscription;

    return Scaffold(
      backgroundColor: theme.colorScheme.surfaceContainerLowest,
      appBar: AppBar(
        title: Text(sub.serviceName),
      ),
      body: RefreshIndicator(
        onRefresh: _loadEvents,
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _headerCard(theme, sub),
              const SizedBox(height: 20),
              _fieldsCard(theme, sub),
              const SizedBox(height: 24),
              Text(
                'Event history',
                style: theme.textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 12),
              _eventsList(theme),
            ],
          ),
        ),
      ),
    );
  }

  Widget _headerCard(ThemeData theme, Subscription sub) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: theme.colorScheme.primaryContainer,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            sub.serviceName,
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w700,
              color: theme.colorScheme.onPrimaryContainer,
            ),
          ),
          if (sub.planType != null) ...[
            const SizedBox(height: 4),
            Text(
              sub.planType!,
              style: theme.textTheme.bodyLarge?.copyWith(
                color: theme.colorScheme.onPrimaryContainer.withValues(alpha: 0.75),
              ),
            ),
          ],
          const SizedBox(height: 16),
          Row(
            children: [
              if (sub.amount != null)
                _chip(
                  '${sub.amount} ${sub.currency ?? ""}',
                  Icons.payments_rounded,
                  theme,
                ),
              const SizedBox(width: 8),
              _StatusChip(status: sub.paymentStatus),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '${sub.emailCount} email${sub.emailCount == 1 ? "" : "s"} processed',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onPrimaryContainer.withValues(alpha: 0.6),
            ),
          ),
        ],
      ),
    );
  }

  Widget _chip(String text, IconData icon, ThemeData theme) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: theme.colorScheme.onPrimaryContainer.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon,
              size: 14,
              color: theme.colorScheme.onPrimaryContainer.withValues(alpha: 0.8)),
          const SizedBox(width: 4),
          Text(
            text,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onPrimaryContainer,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _fieldsCard(ThemeData theme, Subscription sub) {
    final rows = <_FieldRow>[
      if (sub.nextRenewalDate != null)
        _FieldRow('Next renewal', sub.nextRenewalDate!),
      if (sub.emailType != null)
        _FieldRow('Latest email type', sub.emailType!),
      _FieldRow(
        'Last updated',
        DateFormat('dd MMM yyyy, HH:mm').format(sub.lastUpdated),
      ),
    ];

    if (rows.isEmpty) { return const SizedBox.shrink(); }

    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: theme.colorScheme.outlineVariant, width: 0.8),
      ),
      child: Column(
        children: [
          for (int i = 0; i < rows.length; i++) ...[
            Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 130,
                    child: Text(
                      rows[i].label,
                      style: theme.textTheme.bodySmall
                          ?.copyWith(color: theme.colorScheme.outline),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      rows[i].value,
                      style: theme.textTheme.bodyMedium
                          ?.copyWith(fontWeight: FontWeight.w500),
                    ),
                  ),
                ],
              ),
            ),
            if (i < rows.length - 1)
              Divider(
                  height: 1,
                  indent: 16,
                  endIndent: 16,
                  color: theme.colorScheme.outlineVariant),
          ],
        ],
      ),
    );
  }

  Widget _eventsList(ThemeData theme) {
    final events = _events;

    if (_error != null) {
      return Text('Could not load events: $_error',
          style: const TextStyle(color: Colors.red));
    }

    if (events == null) {
      return const Center(child: CircularProgressIndicator());
    }

    if (events.isEmpty) {
      return Text(
        'No events recorded yet.',
        style: theme.textTheme.bodyMedium
            ?.copyWith(color: theme.colorScheme.outline),
      );
    }

    return Column(
      children: events
          .map((e) => _EventTile(event: e, theme: theme))
          .toList(),
    );
  }
}

class _FieldRow {
  const _FieldRow(this.label, this.value);
  final String label;
  final String value;
}

class _EventTile extends StatelessWidget {
  const _EventTile({required this.event, required this.theme});
  final SubscriptionEvent event;
  final ThemeData theme;

  @override
  Widget build(BuildContext context) {
    final date = DateFormat('dd MMM yyyy').format(event.processedAt);
    final amount =
        event.amount != null ? '${event.amount} ${event.currency ?? ""}' : null;

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: theme.colorScheme.outlineVariant, width: 0.8),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: theme.colorScheme.secondaryContainer,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              _iconFor(event.emailType),
              size: 18,
              color: theme.colorScheme.onSecondaryContainer,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _labelFor(event.emailType),
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(fontWeight: FontWeight.w600),
                ),
                if (amount != null)
                  Text(amount,
                      style: theme.textTheme.bodySmall
                          ?.copyWith(color: theme.colorScheme.outline)),
                if (event.failureReason != null)
                  Text('Reason: ${event.failureReason}',
                      style: theme.textTheme.bodySmall
                          ?.copyWith(color: Colors.red.shade600)),
              ],
            ),
          ),
          Text(
            date,
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.outline),
          ),
        ],
      ),
    );
  }

  IconData _iconFor(String? type) {
    switch (type?.toUpperCase()) {
      case 'PAYMENT_FAILED':
        return Icons.warning_amber_rounded;
      case 'PAYMENT_CONFIRMED':
        return Icons.check_circle_outline_rounded;
      case 'RENEWAL':
        return Icons.autorenew_rounded;
      case 'TRIAL_STARTED':
        return Icons.science_outlined;
      case 'CANCELLATION':
        return Icons.cancel_outlined;
      case 'PLAN_CHANGE':
        return Icons.swap_horiz_rounded;
      default:
        return Icons.mail_outline_rounded;
    }
  }

  String _labelFor(String? type) {
    switch (type?.toUpperCase()) {
      case 'PAYMENT_FAILED':
        return 'Payment failed';
      case 'PAYMENT_CONFIRMED':
        return 'Payment confirmed';
      case 'RENEWAL':
        return 'Renewal';
      case 'TRIAL_STARTED':
        return 'Trial started';
      case 'CANCELLATION':
        return 'Cancelled';
      case 'PLAN_CHANGE':
        return 'Plan changed';
      case 'SUBSCRIPTION_GENERAL':
        return 'Subscription email';
      default:
        return type ?? 'General';
    }
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({this.status});
  final String? status;

  @override
  Widget build(BuildContext context) {
    if (status == null) { return const SizedBox.shrink(); }
    Color bg;
    Color fg;
    String label;
    switch (status!.toLowerCase()) {
      case 'success':
        bg = Colors.green.shade100; fg = Colors.green.shade800; label = 'Active';
      case 'failed':
        bg = Colors.red.shade100; fg = Colors.red.shade800; label = 'Failed';
      case 'trial':
        bg = Colors.blue.shade100; fg = Colors.blue.shade800; label = 'Trial';
      case 'cancelled':
        bg = Colors.grey.shade200; fg = Colors.grey.shade700; label = 'Cancelled';
      default:
        bg = Colors.orange.shade100; fg = Colors.orange.shade800; label = status!;
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
      child: Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: fg)),
    );
  }
}
