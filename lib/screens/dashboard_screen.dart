import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:intl/intl.dart';
import 'package:shimmer/shimmer.dart';

import '../models/subscription.dart';
import '../widgets/pressable.dart';
import '../services/firestore_service.dart';
import 'subscription_detail_screen.dart';
import 'sync_screen.dart';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({
    super.key,
    required this.account,
    required this.userId,
    this.onSyncNow,
    this.onOpenEmail,
  });

  final GoogleSignInAccount account;
  final String userId;
  final Future<void> Function()? onSyncNow;

  /// Opens the original Gmail message (by raw id) in the in-app viewer. Passed
  /// down to [SubscriptionDetailScreen] so event tiles can link to their email.
  final Future<void> Function(BuildContext context, String emailId)?
      onOpenEmail;

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  final _firestore = FirestoreService();
  StreamSubscription<List<Subscription>>? _subscription;
  List<Subscription>? _subscriptions;
  String? _error;
  bool _syncing = false;

  @override
  void initState() {
    super.initState();
    _listen();
  }

  /// Live Firestore listener — the dashboard updates automatically whenever
  /// subscriptions change (e.g. after a sync writes new data), so no manual
  /// pull-to-refresh is required.
  /// Stable ordering for the subscription list: highest amount first, with
  /// subscriptions that have no amount last. Ties are broken by service name
  /// (case-insensitive) and finally docId, so positions never shuffle between
  /// rebuilds or syncs (the Firestore stream order by `last_updated` is volatile).
  static List<Subscription> _sortedByAmount(List<Subscription> subs) {
    final sorted = [...subs];
    sorted.sort((a, b) {
      final av = a.amountDouble;
      final bv = b.amountDouble;
      if (av != bv) {
        if (av == null) return 1; // a (no amount) sorts after b
        if (bv == null) return -1; // b (no amount) sorts after a
        return bv.compareTo(av); // higher amount first
      }
      final byName = a.serviceName.toLowerCase().compareTo(
            b.serviceName.toLowerCase(),
          );
      if (byName != 0) return byName;
      return a.docId.compareTo(b.docId);
    });
    return sorted;
  }

  void _listen() {
    _subscription?.cancel();
    _subscription = _firestore.subscriptionsStream(widget.userId).listen(
      (subs) {
        if (!mounted) return;
        setState(() {
          _subscriptions = _sortedByAmount(subs);
          _error = null;
        });
      },
      onError: (Object e) {
        if (!mounted) return;
        setState(() => _error = e.toString());
      },
    );
  }

  /// Pull-to-refresh / retry: re-attach the listener to force a fresh read.
  /// (Updates already arrive live; this just lets the user trigger one.)
  Future<void> _refresh() async {
    _listen();
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }

  Future<void> _startSync() async {
    if (_syncing || widget.onSyncNow == null) return;
    setState(() => _syncing = true);
    await widget.onSyncNow!();
    // The live listener refreshes the list on its own once sync writes data.
    if (mounted) setState(() => _syncing = false);
  }

  @override
  Widget build(BuildContext context) {
    final subs = _subscriptions;

    if (subs == null && _error == null) return _shimmerView();
    if (_error != null) return _errorView(_error!);
    if (subs!.isEmpty) return _emptyView();

    // Different currencies can't be summed without exchange rates, so total
    // per currency and show each separately. Subs with no currency bucket
    // under '$' (matches the display fallback used elsewhere).
    final monthlyByCurrency = <String, double>{};
    for (final s in subs) {
      final amt = s.amountDouble;
      if (amt == null) continue;
      final cur = (s.currency == null || s.currency!.isEmpty) ? '\$' : s.currency!;
      monthlyByCurrency[cur] = (monthlyByCurrency[cur] ?? 0) + amt;
    }
    final currencyTotals = monthlyByCurrency.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    // USD headlines the hero when present; otherwise the largest spend does.
    // Remaining currencies appear as a smaller breakdown line beneath it.
    final String? primaryCurrency = monthlyByCurrency.containsKey('USD')
        ? 'USD'
        : (currencyTotals.isEmpty ? null : currencyTotals.first.key);
    final otherCurrencies =
        currencyTotals.where((e) => e.key != primaryCurrency).toList();
    final upcomingCount = subs.where((s) => s.isUpcomingRenewal).length;
    final failedCount = subs.where((s) => s.isPaymentFailed).length;

    return Scaffold(
      backgroundColor: const Color(0xFFF1F5F9),
      body: RefreshIndicator(
        onRefresh: _refresh,
        color: const Color(0xFF1D4ED8),
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          Color(0xFF0F172A),
                          Color(0xFF1E3A8A),
                          Color(0xFF1D4ED8),
                        ],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                    ),
                    child: Stack(
                      children: [
                        Positioned(
                          top: -40,
                          right: -40,
                          child: Container(
                            width: 200,
                            height: 200,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: Colors.white.withValues(alpha: 0.05),
                            ),
                          ),
                        ),
                        Positioned(
                          bottom: 0,
                          left: -20,
                          child: Container(
                            width: 120,
                            height: 120,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: Colors.white.withValues(alpha: 0.04),
                            ),
                          ),
                        ),
                        SafeArea(
                          bottom: false,
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(24, 16, 24, 76),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Container(
                                      width: 38,
                                      height: 38,
                                      decoration: BoxDecoration(
                                        color: Colors.white.withValues(alpha: 0.15),
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: Colors.white.withValues(alpha: 0.25),
                                          width: 1.5,
                                        ),
                                      ),
                                      child: Center(
                                        child: Text(
                                          (widget.account.displayName ?? 'U')[0].toUpperCase(),
                                          style: GoogleFonts.spaceGrotesk(
                                            color: Colors.white,
                                            fontWeight: FontWeight.w800,
                                            fontSize: 16,
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Good day,',
                                          style: GoogleFonts.spaceGrotesk(
                                            fontSize: 11,
                                            color: Colors.white.withValues(alpha: 0.6),
                                          ),
                                        ),
                                        Text(
                                          widget.account.displayName?.split(' ').first ?? 'there',
                                          style: GoogleFonts.spaceGrotesk(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w700,
                                            color: Colors.white,
                                          ),
                                        ),
                                      ],
                                    ),
                                    const Spacer(),
                                    Pressable(
                                      onTap: _syncing ? null : _startSync,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                                        decoration: BoxDecoration(
                                          color: Colors.white.withValues(alpha: 0.12),
                                          borderRadius: BorderRadius.circular(20),
                                          border: Border.all(color: Colors.white.withValues(alpha: 0.2)),
                                        ),
                                        child: Row(
                                          children: [
                                            _syncing
                                                ? const SizedBox(
                                                    width: 14,
                                                    height: 14,
                                                    child: CircularProgressIndicator(
                                                      strokeWidth: 2,
                                                      color: Colors.white,
                                                    ),
                                                  )
                                                : const Icon(Icons.sync_rounded, color: Colors.white, size: 14),
                                            const SizedBox(width: 5),
                                            Text(
                                              _syncing ? 'Syncing…' : 'Sync',
                                              style: GoogleFonts.spaceGrotesk(
                                                color: Colors.white,
                                                fontSize: 12,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 28),
                                Text(
                                  'Monthly Spend',
                                  style: GoogleFonts.spaceGrotesk(
                                    fontSize: 12,
                                    color: Colors.white.withValues(alpha: 0.6),
                                    letterSpacing: 0.3,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                if (primaryCurrency == null)
                                  Text(
                                    '—',
                                    style: GoogleFonts.spaceGrotesk(
                                      fontSize: 42,
                                      fontWeight: FontWeight.w800,
                                      color: Colors.white,
                                      height: 1,
                                      letterSpacing: -1,
                                    ),
                                  )
                                else ...[
                                  Row(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      Text(
                                        NumberFormat.currency(
                                          symbol: primaryCurrency == 'USD' ||
                                                  primaryCurrency == '\$'
                                              ? '\$'
                                              : '$primaryCurrency ',
                                          decimalDigits: 2,
                                        ).format(monthlyByCurrency[primaryCurrency]),
                                        style: GoogleFonts.spaceGrotesk(
                                          fontSize: 42,
                                          fontWeight: FontWeight.w800,
                                          color: Colors.white,
                                          height: 1,
                                          letterSpacing: -1,
                                        ),
                                      ),
                                      Padding(
                                        padding: const EdgeInsets.only(bottom: 6, left: 6),
                                        child: Text(
                                          '/ mo',
                                          style: GoogleFonts.spaceGrotesk(
                                            fontSize: 15,
                                            color: Colors.white.withValues(alpha: 0.45),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  if (otherCurrencies.isNotEmpty)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 6),
                                      child: Text(
                                        otherCurrencies
                                            .map((e) =>
                                                '+ ${NumberFormat.currency(symbol: e.key == '\$' ? '\$' : '${e.key} ', decimalDigits: 2).format(e.value)}')
                                            .join('   ·   '),
                                        style: GoogleFonts.spaceGrotesk(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                          color: Colors.white.withValues(alpha: 0.7),
                                        ),
                                      ),
                                    ),
                                ],
                                const SizedBox(height: 12),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(20),
                                  ),
                                  child: Text(
                                    '${subs.length} subscription${subs.length == 1 ? '' : 's'} tracked',
                                    style: GoogleFonts.spaceGrotesk(
                                      fontSize: 12,
                                      color: Colors.white.withValues(alpha: 0.8),
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  Positioned(
                    bottom: -44,
                    left: 20,
                    right: 20,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 18),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(20),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.09),
                            blurRadius: 24,
                            offset: const Offset(0, 6),
                          ),
                        ],
                      ),
                      child: Row(
                        children: [
                          _StatItem(
                            label: 'Active',
                            value: '${subs.length}',
                            color: const Color(0xFF1D4ED8),
                            icon: Icons.credit_card_rounded,
                          ),
                          Container(width: 1, height: 36, color: const Color(0xFFE2E8F0)),
                          _StatItem(
                            label: 'Renewing',
                            value: '$upcomingCount',
                            color: const Color(0xFFD97706),
                            icon: Icons.calendar_month_rounded,
                          ),
                          Container(width: 1, height: 36, color: const Color(0xFFE2E8F0)),
                          _StatItem(
                            label: 'Failed',
                            value: '$failedCount',
                            color: const Color(0xFFDC2626),
                            icon: Icons.error_outline_rounded,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),

            const SliverToBoxAdapter(child: SizedBox(height: 60)),

            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 20, 12),
                child: Row(
                  children: [
                    Text(
                      'Subscriptions',
                      style: GoogleFonts.spaceGrotesk(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: const Color(0xFF0F172A),
                      ),
                    ),
                    const Spacer(),
                    PopupMenuButton<String>(
                      icon: const Icon(Icons.more_horiz_rounded,
                          color: Color(0xFF94A3B8)),
                      onSelected: (v) async {
                        if (v == 'full') {
                          await Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => SyncScreen(
                                account: widget.account,
                                userId: widget.userId,
                                fullSync: true,
                              ),
                            ),
                          );
                          await _refresh();
                        }
                      },
                      itemBuilder: (_) => const [
                        PopupMenuItem(
                          value: 'full',
                          child: Text('Full re-sync'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),

            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 120),
              sliver: SliverList.separated(
                itemCount: subs.length,
                separatorBuilder: (_, _) => const SizedBox(height: 10),
                itemBuilder: (_, i) => _SubscriptionCard(
                  sub: subs[i],
                  index: i,
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => SubscriptionDetailScreen(
                        subscription: subs[i],
                        userId: widget.userId,
                        onOpenEmail: widget.onOpenEmail,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _shimmerView() {
    return Scaffold(
      backgroundColor: const Color(0xFFF1F5F9),
      body: Shimmer.fromColors(
        baseColor: const Color(0xFFE2E8F0),
        highlightColor: const Color(0xFFF8FAFC),
        child: Column(
          children: [
            Container(height: 240, color: Colors.white),
            const SizedBox(height: 16),
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: 5,
                itemBuilder: (_, _) => Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  height: 80,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _emptyView() {
    return Scaffold(
      backgroundColor: const Color(0xFFF1F5F9),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(48),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 96,
                height: 96,
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    colors: [Color(0xFF1D4ED8), Color(0xFF60A5FA)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.inbox_rounded,
                    size: 44, color: Colors.white),
              ),
              const SizedBox(height: 24),
              Text(
                'No subscriptions yet',
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: const Color(0xFF0F172A),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                'Tap Sync to scan your Gmail inbox for billing emails.',
                textAlign: TextAlign.center,
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 14,
                  color: const Color(0xFF94A3B8),
                  height: 1.6,
                ),
              ),
              const SizedBox(height: 32),
              FilledButton.icon(
                onPressed: _syncing ? null : () async {
                  await Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => SyncScreen(
                        account: widget.account,
                        userId: widget.userId,
                        fullSync: true,
                      ),
                    ),
                  );
                  await _refresh();
                },
                icon: const Icon(Icons.sync_rounded, size: 18),
                label: const Text('Sync emails'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _errorView(String error) {
    return Scaffold(
      backgroundColor: const Color(0xFFF1F5F9),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(40),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 80,
                height: 80,
                decoration: BoxDecoration(
                  color: const Color(0xFFDC2626).withValues(alpha: 0.1),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.cloud_off_rounded,
                    size: 38, color: Color(0xFFDC2626)),
              ),
              const SizedBox(height: 20),
              Text(
                'Could not load subscriptions',
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: const Color(0xFF0F172A),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                error,
                textAlign: TextAlign.center,
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 12,
                  color: const Color(0xFF94A3B8),
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 24),
              FilledButton.tonal(
                onPressed: _refresh,
                child: const Text('Retry'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatItem extends StatelessWidget {
  const _StatItem({
    required this.label,
    required this.value,
    required this.color,
    required this.icon,
  });

  final String label;
  final String value;
  final Color color;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(height: 5),
          Text(
            value,
            style: GoogleFonts.spaceGrotesk(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              color: color,
              height: 1,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            label,
            style: GoogleFonts.spaceGrotesk(
              fontSize: 11,
              color: const Color(0xFF94A3B8),
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

const _avatarColors = [
  Color(0xFF1D4ED8),
  Color(0xFF7C3AED),
  Color(0xFF059669),
  Color(0xFFD97706),
  Color(0xFFDC2626),
  Color(0xFF0369A1),
  Color(0xFFBE185D),
  Color(0xFF0891B2),
];

class _SubscriptionCard extends StatelessWidget {
  const _SubscriptionCard({
    required this.sub,
    required this.index,
    required this.onTap,
  });

  final Subscription sub;
  final int index;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final avatarColor = _avatarColors[index % _avatarColors.length];
    final initial = sub.serviceName.isNotEmpty
        ? sub.serviceName[0].toUpperCase()
        : '?';

    return Pressable(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(16),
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
        child: Row(
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    avatarColor,
                    avatarColor.withValues(alpha: 0.75),
                  ],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Center(
                child: Text(
                  initial,
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 14),

            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    sub.serviceName,
                    style: GoogleFonts.spaceGrotesk(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: const Color(0xFF0F172A),
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (sub.planType != null)
                    Text(
                      sub.planType!,
                      style: GoogleFonts.spaceGrotesk(
                        fontSize: 12,
                        color: const Color(0xFF94A3B8),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      if (sub.amount != null)
                        Text(
                          '${sub.amount} ${sub.currency ?? ""}',
                          style: GoogleFonts.spaceGrotesk(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: const Color(0xFF0F172A),
                          ),
                        ),
                      if (sub.amount != null && sub.nextRenewalDate != null)
                        Text(
                          '  ·  ',
                          style: GoogleFonts.spaceGrotesk(
                            fontSize: 13,
                            color: const Color(0xFFCBD5E1),
                          ),
                        ),
                      if (sub.nextRenewalDate != null)
                        Flexible(
                          child: Text(
                            'Renews ${sub.nextRenewalDate}',
                            style: GoogleFonts.spaceGrotesk(
                              fontSize: 12,
                              color: sub.isUpcomingRenewal
                                  ? const Color(0xFFD97706)
                                  : const Color(0xFF94A3B8),
                              fontWeight: sub.isUpcomingRenewal
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),

            _StatusBadge(status: sub.paymentStatus),
          ],
        ),
      ),
    );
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
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: GoogleFonts.spaceGrotesk(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: fg,
        ),
      ),
    );
  }
}
