import 'package:flutter/material.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:intl/intl.dart';
import 'package:shimmer/shimmer.dart';

import '../models/subscription.dart';
import '../services/firestore_service.dart';
import 'subscription_detail_screen.dart';
import 'sync_screen.dart';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({
    super.key,
    required this.account,
    required this.userId,
  });

  final GoogleSignInAccount account;
  final String userId;

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  final _firestore = FirestoreService();
  List<Subscription>? _subscriptions;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final subs = await _firestore.getSubscriptions(widget.userId);
      if (!mounted) { return; }
      setState(() {
        _subscriptions = subs;
        _error = null;
      });
    } catch (e) {
      if (!mounted) { return; }
      setState(() => _error = e.toString());
    }
  }

  void _startSync({bool fullSync = false}) {
    Navigator.of(context)
        .push(MaterialPageRoute(
          builder: (_) => SyncScreen(
            account: widget.account,
            userId: widget.userId,
            fullSync: fullSync,
          ),
        ))
        .then((_) => _load());
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final subs = _subscriptions;

    return Scaffold(
      backgroundColor: theme.colorScheme.surfaceContainerLowest,
      appBar: AppBar(
        title: Text(
          'BillSense',
          style: theme.textTheme.titleLarge
              ?.copyWith(fontWeight: FontWeight.w700),
        ),
        actions: [
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert),
            onSelected: (v) {
              if (v == 'full') { _startSync(fullSync: true); }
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
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _startSync,
        icon: const Icon(Icons.sync),
        label: const Text('Sync emails'),
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: subs == null && _error == null
            ? _shimmerList()
            : _error != null
                ? _errorView(_error!)
                : subs!.isEmpty
                    ? _emptyView()
                    : _content(subs),
      ),
    );
  }

  Widget _content(List<Subscription> subs) {
    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        SliverToBoxAdapter(child: _summaryCards(subs)),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 100),
          sliver: SliverList.separated(
            itemCount: subs.length,
            separatorBuilder: (_, gap) => const SizedBox(height: 12),
            itemBuilder: (_, i) => _SubscriptionCard(
              sub: subs[i],
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => SubscriptionDetailScreen(
                    subscription: subs[i],
                    userId: widget.userId,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _summaryCards(List<Subscription> subs) {
    final totalMonthly = subs
        .where((s) => s.currency != null)
        .fold<double>(0, (sum, s) => sum + (s.amountDouble ?? 0));

    final upcomingCount = subs.where((s) => s.isUpcomingRenewal).length;
    final failedCount = subs.where((s) => s.isPaymentFailed).length;
    final currency = subs
        .where((s) => s.currency != null)
        .map((s) => s.currency!)
        .toSet()
        .join('/');

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Overview',
            style: Theme.of(context)
                .textTheme
                .titleMedium
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _SummaryTile(
                  label: 'Active',
                  value: '${subs.length}',
                  icon: Icons.subscriptions_rounded,
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _SummaryTile(
                  label: 'Monthly',
                  value: totalMonthly > 0
                      ? '${NumberFormat.compact().format(totalMonthly)} $currency'
                      : '—',
                  icon: Icons.payments_rounded,
                  color: Colors.green.shade600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _SummaryTile(
                  label: 'Renewing soon',
                  value: '$upcomingCount',
                  icon: Icons.event_rounded,
                  color: Colors.orange.shade600,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _SummaryTile(
                  label: 'Failed payments',
                  value: '$failedCount',
                  icon: Icons.warning_amber_rounded,
                  color: Colors.red.shade600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Text(
            'Subscriptions',
            style: Theme.of(context)
                .textTheme
                .titleMedium
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
        ],
      ),
    );
  }

  Widget _shimmerList() {
    return Shimmer.fromColors(
      baseColor: Colors.grey.shade300,
      highlightColor: Colors.grey.shade100,
      child: ListView.builder(
        padding: const EdgeInsets.all(16),
        itemCount: 5,
        itemBuilder: (_, idx) => Container(
          margin: const EdgeInsets.only(bottom: 12),
          height: 100,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
          ),
        ),
      ),
    );
  }

  Widget _emptyView() {
    return ListView(
      padding: const EdgeInsets.all(40),
      children: [
        const SizedBox(height: 60),
        Icon(Icons.inbox_rounded,
            size: 64, color: Theme.of(context).colorScheme.outline),
        const SizedBox(height: 16),
        Text(
          'No subscriptions yet',
          textAlign: TextAlign.center,
          style: Theme.of(context)
              .textTheme
              .titleMedium
              ?.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        Text(
          'Tap Sync emails to scan your Gmail inbox for billing emails.',
          textAlign: TextAlign.center,
          style: Theme.of(context)
              .textTheme
              .bodyMedium
              ?.copyWith(color: Theme.of(context).colorScheme.outline),
        ),
      ],
    );
  }

  Widget _errorView(String error) {
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        const SizedBox(height: 60),
        const Icon(Icons.cloud_off_rounded, size: 56, color: Colors.redAccent),
        const SizedBox(height: 16),
        Text(
          'Could not load subscriptions',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        Text(error,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.grey, fontSize: 12)),
        const SizedBox(height: 20),
        Center(
          child: FilledButton.tonal(
            onPressed: _load,
            child: const Text('Retry'),
          ),
        ),
      ],
    );
  }
}

class _SummaryTile extends StatelessWidget {
  const _SummaryTile({
    required this.label,
    required this.value,
    required this.icon,
    required this.color,
  });

  final String label;
  final String value;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: Theme.of(context).colorScheme.outlineVariant,
          width: 0.8,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 22),
          const SizedBox(height: 8),
          Text(
            value,
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: color,
                ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: Theme.of(context)
                .textTheme
                .bodySmall
                ?.copyWith(color: Theme.of(context).colorScheme.outline),
          ),
        ],
      ),
    );
  }
}

class _SubscriptionCard extends StatelessWidget {
  const _SubscriptionCard({required this.sub, required this.onTap});
  final Subscription sub;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: theme.colorScheme.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: theme.colorScheme.outlineVariant,
            width: 0.8,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: theme.colorScheme.primaryContainer,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Center(
                child: Text(
                  sub.serviceName.isNotEmpty
                      ? sub.serviceName[0].toUpperCase()
                      : '?',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: theme.colorScheme.onPrimaryContainer,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    sub.serviceName,
                    style: theme.textTheme.titleSmall
                        ?.copyWith(fontWeight: FontWeight.w700),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (sub.planType != null)
                    Text(
                      sub.planType!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.outline,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      if (sub.amount != null) ...[
                        Flexible(
                          child: Text(
                            '${sub.amount} ${sub.currency ?? ""}',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],
                      if (sub.nextRenewalDate != null)
                        Flexible(
                          child: Text(
                            'Renews ${sub.nextRenewalDate}',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: sub.isUpcomingRenewal
                                  ? Colors.orange.shade700
                                  : theme.colorScheme.outline,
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
            const SizedBox(width: 8),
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
    if (status == null) { return const SizedBox.shrink(); }

    Color bg;
    Color fg;
    String label;

    switch (status!.toLowerCase()) {
      case 'success':
        bg = Colors.green.shade100;
        fg = Colors.green.shade800;
        label = 'Active';
      case 'failed':
        bg = Colors.red.shade100;
        fg = Colors.red.shade800;
        label = 'Failed';
      case 'trial':
        bg = Colors.blue.shade100;
        fg = Colors.blue.shade800;
        label = 'Trial';
      case 'cancelled':
        bg = Colors.grey.shade200;
        fg = Colors.grey.shade700;
        label = 'Cancelled';
      case 'pending':
        bg = Colors.orange.shade100;
        fg = Colors.orange.shade800;
        label = 'Pending';
      default:
        bg = Colors.grey.shade200;
        fg = Colors.grey.shade700;
        label = status!;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: fg,
        ),
      ),
    );
  }
}
