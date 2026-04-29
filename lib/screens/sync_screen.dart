import 'package:flutter/material.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../services/sync_service.dart';

class _DetectedTile extends StatelessWidget {
  const _DetectedTile({required this.item, required this.theme});
  final DetectedSubscription item;
  final ThemeData theme;

  @override
  Widget build(BuildContext context) {
    final saved = item.saved;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.colorScheme.outlineVariant, width: 0.8),
      ),
      child: Row(
        children: [
          Icon(
            saved ? Icons.check_circle_rounded : Icons.error_outline_rounded,
            size: 20,
            color: saved ? Colors.green.shade600 : Colors.red.shade400,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.serviceName,
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(fontWeight: FontWeight.w600),
                ),
                if (item.emailType != null)
                  Text(
                    item.emailType!,
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: theme.colorScheme.outline),
                  ),
              ],
            ),
          ),
          if (item.amount != null)
            Text(
              '${item.amount} ${item.currency ?? ""}',
              style: theme.textTheme.bodySmall
                  ?.copyWith(fontWeight: FontWeight.w600),
            ),
          const SizedBox(width: 8),
          Text(
            saved ? 'Saved' : 'Failed',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: saved ? Colors.green.shade600 : Colors.red.shade400,
            ),
          ),
        ],
      ),
    );
  }
}

class SyncScreen extends StatefulWidget {
  const SyncScreen({
    super.key,
    required this.account,
    required this.userId,
    this.fullSync = false,
  });

  final GoogleSignInAccount account;
  final String userId;
  final bool fullSync;

  @override
  State<SyncScreen> createState() => _SyncScreenState();
}

class _SyncScreenState extends State<SyncScreen> {
  final _syncService = SyncService();
  SyncProgress? _latest;
  bool _started = false;
  bool _canPop = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  void _start() {
    if (_started) { return; }
    _started = true;

    _syncService
        .sync(
          account: widget.account,
          userId: widget.userId,
          fullSync: widget.fullSync,
        )
        .listen(
          (progress) {
            if (!mounted) { return; }
            setState(() => _latest = progress);
            if (progress.isComplete) {
              setState(() => _canPop = true);
            }
          },
          onError: (e) {
            if (!mounted) { return; }
            setState(() {
              _latest = SyncProgress(
                stage: 'Error: ${e.toString()}',
                processed: _latest?.processed ?? 0,
                total: _latest?.total ?? 0,
                subscriptionsFound: _latest?.subscriptionsFound ?? 0,
                error: e.toString(),
                isComplete: true,
              );
              _canPop = true;
            });
          },
        );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final progress = _latest;
    final isComplete = progress?.isComplete ?? false;
    final hasError = progress?.error != null && !isComplete;

    return PopScope(
      canPop: _canPop,
      child: Scaffold(
        backgroundColor: theme.colorScheme.surfaceContainerLowest,
        appBar: AppBar(
          automaticallyImplyLeading: _canPop,
          title: Text(isComplete ? 'Sync complete' : 'Syncing…'),
        ),
        body: SafeArea(
          child: CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(32, 32, 32, 16),
                  child: Column(
                    children: [
                      _icon(theme, isComplete, hasError, progress?.apiUnavailable ?? false),
                      const SizedBox(height: 32),
                      Text(
                        progress?.stage ?? 'Preparing…',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 24),
                      if (!isComplete) ...[
                        _progressBar(theme, progress),
                        const SizedBox(height: 12),
                      ],
                      if (progress != null && progress.total > 0)
                        Text(
                          '${progress.processed} / ${progress.total} emails',
                          style: theme.textTheme.bodySmall
                              ?.copyWith(color: theme.colorScheme.outline),
                        ),
                      const SizedBox(height: 8),
                      if (progress != null && progress.subscriptionsFound > 0)
                        _statChip(
                          theme,
                          '${progress.subscriptionsFound} subscription${progress.subscriptionsFound == 1 ? "" : "s"} saved',
                          Icons.check_circle_outline,
                          Colors.green.shade600,
                        ),
                      if (progress?.apiUnavailable ?? false) ...[
                        const SizedBox(height: 8),
                        _statChip(
                          theme,
                          'Extraction API unavailable — some emails skipped',
                          Icons.cloud_off_rounded,
                          Colors.orange.shade600,
                        ),
                      ],
                      if (isComplete) ...[
                        const SizedBox(height: 24),
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton(
                            onPressed: () => Navigator.of(context).pop(),
                            child: const Text('Back to Dashboard'),
                          ),
                        ),
                        if (progress?.apiUnavailable ?? false) ...[
                          const SizedBox(height: 12),
                          SizedBox(
                            width: double.infinity,
                            child: OutlinedButton.icon(
                              onPressed: () {
                                setState(() {
                                  _started = false;
                                  _canPop = false;
                                  _latest = null;
                                });
                                _start();
                              },
                              icon: const Icon(Icons.refresh),
                              label: const Text('Retry failed emails'),
                            ),
                          ),
                        ],
                      ],
                    ],
                  ),
                ),
              ),
              if ((progress?.detected ?? []).isNotEmpty) ...[
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                    child: Text(
                      'Detected subscriptions',
                      style: theme.textTheme.titleSmall
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 40),
                  sliver: SliverList.separated(
                    itemCount: progress!.detected.length,
                    separatorBuilder: (c, i) => const SizedBox(height: 8),
                    itemBuilder: (_, i) {
                      final item = progress.detected[i];
                      return _DetectedTile(item: item, theme: theme);
                    },
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _icon(
    ThemeData theme,
    bool isComplete,
    bool hasError,
    bool apiUnavailable,
  ) {
    if (!isComplete) {
      return SizedBox(
        width: 72,
        height: 72,
        child: CircularProgressIndicator(
          strokeWidth: 5,
          color: theme.colorScheme.primary,
        ),
      );
    }
    if (hasError) {
      return Icon(Icons.error_outline_rounded,
          size: 72, color: Colors.red.shade500);
    }
    if (apiUnavailable) {
      return Icon(Icons.cloud_off_rounded,
          size: 72, color: Colors.orange.shade500);
    }
    return Icon(Icons.check_circle_rounded,
        size: 72, color: Colors.green.shade500);
  }

  Widget _progressBar(ThemeData theme, SyncProgress? progress) {
    final value = (progress?.total ?? 0) > 0
        ? (progress!.processed / progress.total).clamp(0.0, 1.0)
        : null;
    return ClipRRect(
      borderRadius: BorderRadius.circular(999),
      child: LinearProgressIndicator(
        value: value,
        minHeight: 8,
        backgroundColor: theme.colorScheme.surfaceContainerHighest,
        color: theme.colorScheme.primary,
      ),
    );
  }

  Widget _statChip(
      ThemeData theme, String label, IconData icon, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: color.withAlpha(25),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withAlpha(60)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              style: TextStyle(
                  fontSize: 12, fontWeight: FontWeight.w600, color: color),
            ),
          ),
        ],
      ),
    );
  }
}
