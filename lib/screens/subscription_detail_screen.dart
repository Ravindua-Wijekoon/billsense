import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import '../models/subscription.dart';
import '../services/firestore_service.dart';
import '../widgets/pressable.dart';

const _bg = Color(0xFFF1F5F9);
const _ink = Color(0xFF0F172A);
const _muted = Color(0xFF94A3B8);
const _slate = Color(0xFF475569);
const _border = Color(0xFFE2E8F0);
const _primary = Color(0xFF1D4ED8);
const _danger = Color(0xFFDC2626);
const _success = Color(0xFF059669);

class SubscriptionDetailScreen extends StatefulWidget {
  const SubscriptionDetailScreen({
    super.key,
    required this.subscription,
    required this.userId,
    this.onOpenEmail,
  });

  final Subscription subscription;
  final String userId;

  /// Opens the original Gmail message (by its raw id) in the in-app email
  /// viewer. Supplied by the host so this screen stays decoupled from the
  /// Gmail service. When null, event tiles are not tappable.
  final Future<void> Function(BuildContext context, String emailId)?
      onOpenEmail;

  @override
  State<SubscriptionDetailScreen> createState() =>
      _SubscriptionDetailScreenState();
}

class _SubscriptionDetailScreenState extends State<SubscriptionDetailScreen> {
  final _firestore = FirestoreService();
  late Subscription _sub = widget.subscription;
  List<SubscriptionEvent>? _events;
  String? _error;
  bool _marking = false;

  @override
  void initState() {
    super.initState();
    _loadEvents();
  }

  Future<void> _loadEvents() async {
    try {
      final events = await _firestore.getEvents(
        userId: widget.userId,
        serviceName: _sub.serviceName,
      );
      if (!mounted) return;
      setState(() {
        _events = events;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
    }
  }

  Future<void> _onMarkPaid() async {
    final paidDate = await showDialog<DateTime>(
      context: context,
      builder: (_) => _MarkPaidDialog(sub: _sub),
    );
    if (paidDate == null || !mounted) return;

    setState(() => _marking = true);
    try {
      await _firestore.markSubscriptionPaid(
        userId: widget.userId,
        docId: _sub.docId,
        serviceName: _sub.serviceName,
        amount: _sub.amount,
        currency: _sub.currency,
        paidDate: paidDate,
      );
      if (!mounted) return;
      setState(() {
        _sub = _sub.copyWith(
          paymentStatus: 'success',
          manuallyMarkedPaid: true,
          manualPaidDate: paidDate,
          manualPaidAmount: _sub.amount,
        );
        _marking = false;
      });
      await _loadEvents();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Marked as paid.')),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _marking = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not mark as paid: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final sub = _sub;
    return Scaffold(
      backgroundColor: _bg,
      body: RefreshIndicator(
        onRefresh: _loadEvents,
        color: _primary,
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(child: _hero(sub)),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 64, 16, 40),
              sliver: SliverList(
                delegate: SliverChildListDelegate([
                  if (sub.isPaymentFailed) ...[
                    _failedBanner(),
                    const SizedBox(height: 16),
                  ],
                  if (sub.manuallyMarkedPaid) ...[
                    _markedPaidBanner(sub),
                    const SizedBox(height: 16),
                  ],
                  _fieldsCard(sub),
                  const SizedBox(height: 24),
                  Text(
                    'Event history',
                    style: GoogleFonts.spaceGrotesk(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: _ink,
                    ),
                  ),
                  const SizedBox(height: 12),
                  _eventsList(),
                ]),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Hero header
  // ---------------------------------------------------------------------------

  Widget _hero(Subscription sub) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              colors: [Color(0xFF0F172A), Color(0xFF1E3A8A), Color(0xFF1D4ED8)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 24, 76),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Pressable(
                    onTap: () => Navigator.of(context).maybePop(),
                    child: Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.12),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.2),
                        ),
                      ),
                      child: const Icon(Icons.arrow_back_rounded,
                          color: Colors.white, size: 20),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    sub.serviceName,
                    style: GoogleFonts.spaceGrotesk(
                      fontSize: 28,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                      height: 1.1,
                      letterSpacing: -0.5,
                    ),
                  ),
                  if (sub.planType != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      sub.planType!,
                      style: GoogleFonts.spaceGrotesk(
                        fontSize: 14,
                        color: Colors.white.withValues(alpha: 0.7),
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      if (sub.amount != null)
                        _heroChip(
                          '${sub.amount} ${sub.currency ?? ""}'.trim(),
                          Icons.payments_rounded,
                        ),
                      if (sub.amount != null) const SizedBox(width: 8),
                      _StatusBadge(status: sub.paymentStatus),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '${sub.emailCount} email${sub.emailCount == 1 ? "" : "s"} processed',
                    style: GoogleFonts.spaceGrotesk(
                      fontSize: 12,
                      color: Colors.white.withValues(alpha: 0.55),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _heroChip(String text, IconData icon) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Colors.white.withValues(alpha: 0.2)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: Colors.white.withValues(alpha: 0.85)),
          const SizedBox(width: 5),
          Text(
            text,
            style: GoogleFonts.spaceGrotesk(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Banners
  // ---------------------------------------------------------------------------

  Widget _failedBanner() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFFECACA)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 10,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: const Color(0xFFFEE2E2),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.error_outline_rounded,
                    color: _danger, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Payment failed',
                      style: GoogleFonts.spaceGrotesk(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        color: _ink,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Already paid this another way? Mark it as paid to clear the alert.',
                      style: GoogleFonts.spaceGrotesk(
                        fontSize: 12,
                        color: _slate,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _marking ? null : _onMarkPaid,
              style: FilledButton.styleFrom(
                backgroundColor: _success,
                padding: const EdgeInsets.symmetric(vertical: 13),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              icon: _marking
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white),
                    )
                  : const Icon(Icons.check_circle_rounded, size: 18),
              label: Text(
                _marking ? 'Saving…' : 'Mark as paid',
                style: GoogleFonts.spaceGrotesk(
                  fontWeight: FontWeight.w700,
                  fontSize: 14,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _markedPaidBanner(Subscription sub) {
    final date = sub.manualPaidDate;
    final dateText =
        date != null ? DateFormat('dd MMM yyyy').format(date) : null;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFECFDF5),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFA7F3D0)),
      ),
      child: Row(
        children: [
          const Icon(Icons.verified_rounded, color: _success, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              dateText != null
                  ? 'You marked this as paid on $dateText.'
                  : 'You marked this as paid.',
              style: GoogleFonts.spaceGrotesk(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: const Color(0xFF065F46),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Fields card
  // ---------------------------------------------------------------------------

  Widget _fieldsCard(Subscription sub) {
    final rows = <_FieldRow>[
      if (sub.nextRenewalDate != null)
        _FieldRow('Next renewal', sub.nextRenewalDate!),
      if (sub.emailType != null)
        _FieldRow('Latest email type', _prettyType(sub.emailType!)),
      if (sub.manuallyMarkedPaid && sub.manualPaidAmount != null)
        _FieldRow('Amount paid',
            '${sub.manualPaidAmount} ${sub.currency ?? ""}'.trim()),
      _FieldRow(
        'Last updated',
        DateFormat('dd MMM yyyy, HH:mm').format(sub.lastUpdated),
      ),
    ];

    if (rows.isEmpty) return const SizedBox.shrink();

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 10,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        children: [
          for (int i = 0; i < rows.length; i++) ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 130,
                    child: Text(
                      rows[i].label,
                      style: GoogleFonts.spaceGrotesk(
                          fontSize: 13, color: _muted),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      rows[i].value,
                      style: GoogleFonts.spaceGrotesk(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: _ink,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (i < rows.length - 1)
              const Divider(
                  height: 1, indent: 16, endIndent: 16, color: _border),
          ],
        ],
      ),
    );
  }

  Widget _eventsList() {
    final events = _events;

    if (_error != null) {
      return Text('Could not load events: $_error',
          style: GoogleFonts.spaceGrotesk(color: _danger, fontSize: 13));
    }
    if (events == null) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: Center(child: CircularProgressIndicator(color: _primary)),
      );
    }
    if (events.isEmpty) {
      return Text(
        'No events recorded yet.',
        style: GoogleFonts.spaceGrotesk(color: _muted, fontSize: 13),
      );
    }
    return Column(
      children: events
          .map((e) => _EventTile(event: e, onOpenEmail: widget.onOpenEmail))
          .toList(),
    );
  }
}

// Matches the canonical server email_type vocabulary (snake_case), uppercased
// for the switch. The same values are produced by the local fallback in
// ExtractionService._inferEmailType so both paths render consistently.
String _prettyType(String type) {
  switch (type.toUpperCase()) {
    case 'PAYMENT_FAILURE':
      return 'Payment failed';
    case 'BILLING_CONFIRMATION':
      return 'Payment confirmed';
    case 'RENEWAL_REMINDER':
      return 'Renewal';
    case 'FREE_TRIAL_ENDING':
      return 'Trial ending';
    case 'CANCELLATION_CONFIRMATION':
      return 'Cancelled';
    case 'PLAN_UPGRADE_DOWNGRADE':
      return 'Plan changed';
    case 'PAYMENT_METHOD_UPDATE':
      return 'Payment method updated';
    case 'REFUND_CONFIRMATION':
      return 'Refund processed';
    case 'SUBSCRIPTION_CONFIRMATION':
      return 'Subscription confirmed';
    default:
      return type;
  }
}

class _FieldRow {
  const _FieldRow(this.label, this.value);
  final String label;
  final String value;
}

class _EventTile extends StatelessWidget {
  const _EventTile({required this.event, this.onOpenEmail});
  final SubscriptionEvent event;
  final Future<void> Function(BuildContext context, String emailId)?
      onOpenEmail;

  @override
  Widget build(BuildContext context) {
    final date = DateFormat('dd MMM yyyy').format(event.processedAt);
    final amount =
        event.amount != null ? '${event.amount} ${event.currency ?? ""}'.trim() : null;
    final (Color iconBg, Color iconFg) = _iconColors(event.emailType);

    // Only events extracted from a real Gmail message can be opened.
    final canOpen = onOpenEmail != null && event.rawEmailId.isNotEmpty;

    final tile = Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 10,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: iconBg,
              borderRadius: BorderRadius.circular(11),
            ),
            child: Icon(_iconFor(event.emailType), size: 18, color: iconFg),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        _prettyType(event.emailType ?? 'General'),
                        style: GoogleFonts.spaceGrotesk(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: _ink,
                        ),
                      ),
                    ),
                    if (event.injectedByUser) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEFF6FF),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          'You',
                          style: GoogleFonts.spaceGrotesk(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: _primary,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                if (amount != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(amount,
                        style: GoogleFonts.spaceGrotesk(
                            fontSize: 12, color: _muted)),
                  ),
                if (event.failureReason != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text('Reason: ${event.failureReason}',
                        style: GoogleFonts.spaceGrotesk(
                            fontSize: 12, color: _danger)),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                date,
                style: GoogleFonts.spaceGrotesk(fontSize: 12, color: _muted),
              ),
              if (canOpen)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'View email',
                        style: GoogleFonts.spaceGrotesk(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: _primary,
                        ),
                      ),
                      const SizedBox(width: 2),
                      const Icon(Icons.chevron_right_rounded,
                          size: 16, color: _primary),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
    );

    if (!canOpen) return tile;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onOpenEmail!(context, event.rawEmailId),
      child: tile,
    );
  }

  IconData _iconFor(String? type) {
    switch (type?.toUpperCase()) {
      case 'PAYMENT_FAILURE':
        return Icons.warning_amber_rounded;
      case 'BILLING_CONFIRMATION':
      case 'REFUND_CONFIRMATION':
        return Icons.check_circle_rounded;
      case 'RENEWAL_REMINDER':
        return Icons.autorenew_rounded;
      case 'FREE_TRIAL_ENDING':
        return Icons.science_outlined;
      case 'CANCELLATION_CONFIRMATION':
        return Icons.cancel_outlined;
      case 'PLAN_UPGRADE_DOWNGRADE':
        return Icons.swap_horiz_rounded;
      case 'PAYMENT_METHOD_UPDATE':
        return Icons.credit_card_rounded;
      default:
        return Icons.mail_outline_rounded;
    }
  }

  (Color, Color) _iconColors(String? type) {
    switch (type?.toUpperCase()) {
      case 'PAYMENT_FAILURE':
        return (const Color(0xFFFEE2E2), _danger);
      case 'BILLING_CONFIRMATION':
      case 'REFUND_CONFIRMATION':
        return (const Color(0xFFDCFCE7), const Color(0xFF166534));
      case 'CANCELLATION_CONFIRMATION':
        return (const Color(0xFFF1F5F9), _slate);
      default:
        return (const Color(0xFFEFF6FF), _primary);
    }
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({this.status});
  final String? status;

  @override
  Widget build(BuildContext context) {
    if (status == null) return const SizedBox.shrink();

    final (Color bg, Color fg, String label) = switch (status!.toLowerCase()) {
      'success' => (const Color(0xFFDCFCE7), const Color(0xFF166534), 'Active'),
      'failed' => (const Color(0xFFFEE2E2), const Color(0xFF991B1B), 'Failed'),
      'trial' => (const Color(0xFFDBEAFE), const Color(0xFF1E40AF), 'Trial'),
      'cancelled' => (
          const Color(0xFFF1F5F9),
          const Color(0xFF475569),
          'Cancelled'
        ),
      'pending' => (
          const Color(0xFFFEF3C7),
          const Color(0xFF92400E),
          'Pending'
        ),
      _ => (const Color(0xFFF1F5F9), const Color(0xFF475569), status!),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration:
          BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
      child: Text(
        label,
        style: GoogleFonts.spaceGrotesk(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: fg,
        ),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// Mark-as-paid confirmation dialog
// -----------------------------------------------------------------------------

class _MarkPaidDialog extends StatefulWidget {
  const _MarkPaidDialog({required this.sub});
  final Subscription sub;

  @override
  State<_MarkPaidDialog> createState() => _MarkPaidDialogState();
}

class _MarkPaidDialogState extends State<_MarkPaidDialog> {
  late DateTime _paidDate = DateTime.now();

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _paidDate,
      firstDate: DateTime(now.year - 5),
      lastDate: now, // can't pick a future date
      helpText: 'Select payment date',
    );
    if (picked != null) setState(() => _paidDate = picked);
  }

  @override
  Widget build(BuildContext context) {
    final sub = widget.sub;
    final amountText = sub.amount != null
        ? '${sub.amount} ${sub.currency ?? ""}'.trim()
        : 'this amount';

    return AlertDialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      titlePadding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
      title: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: const Color(0xFFDCFCE7),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(Icons.check_circle_rounded,
                color: _success, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Mark as paid?',
              style: GoogleFonts.spaceGrotesk(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: _ink,
              ),
            ),
          ),
        ],
      ),
      contentPadding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text.rich(
            TextSpan(
              style: GoogleFonts.spaceGrotesk(
                  fontSize: 14, color: _slate, height: 1.5),
              children: [
                const TextSpan(text: 'Confirm you actually paid '),
                TextSpan(
                  text: amountText,
                  style: const TextStyle(
                      fontWeight: FontWeight.w800, color: _ink),
                ),
                const TextSpan(text: ' for '),
                TextSpan(
                  text: sub.serviceName,
                  style: const TextStyle(
                      fontWeight: FontWeight.w800, color: _ink),
                ),
                const TextSpan(text: '.'),
              ],
            ),
          ),
          const SizedBox(height: 18),
          Text(
            'Payment date',
            style: GoogleFonts.spaceGrotesk(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: _muted,
            ),
          ),
          const SizedBox(height: 6),
          Pressable(
            onTap: _pickDate,
            child: Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
              decoration: BoxDecoration(
                color: _bg,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: _border),
              ),
              child: Row(
                children: [
                  const Icon(Icons.calendar_today_rounded,
                      size: 16, color: _slate),
                  const SizedBox(width: 10),
                  Text(
                    DateFormat('dd MMM yyyy').format(_paidDate),
                    style: GoogleFonts.spaceGrotesk(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: _ink,
                    ),
                  ),
                  const Spacer(),
                  const Icon(Icons.expand_more_rounded,
                      size: 18, color: _muted),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFFEF2F2),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.warning_amber_rounded,
                    size: 18, color: _danger),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    "This can't be undone.",
                    style: GoogleFonts.spaceGrotesk(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: const Color(0xFF991B1B),
                      height: 1.4,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      actionsPadding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(
            'Cancel',
            style: GoogleFonts.spaceGrotesk(
                fontWeight: FontWeight.w600, color: _slate),
          ),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_paidDate),
          style: FilledButton.styleFrom(
            backgroundColor: _success,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10)),
          ),
          child: Text(
            'Confirm paid',
            style: GoogleFonts.spaceGrotesk(fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
  }
}
