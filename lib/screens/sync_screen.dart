import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../services/sync_service.dart';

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
  final _scrollController = ScrollController();
  SyncProgress? _latest;
  bool _started = false;
  bool _canPop = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _start() {
    if (_started) return;
    _started = true;

    _syncService
        .sync(
          account: widget.account,
          userId: widget.userId,
          fullSync: widget.fullSync,
        )
        .listen(
          (progress) {
            if (!mounted) return;
            setState(() => _latest = progress);
            if (progress.isComplete) {
              setState(() => _canPop = true);
            }
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (_scrollController.hasClients) {
                _scrollController.animateTo(
                  _scrollController.position.maxScrollExtent,
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOut,
                );
              }
            });
          },
          onError: (e) {
            if (!mounted) return;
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
    final progress = _latest;
    final isComplete = progress?.isComplete ?? false;
    final log = progress?.emailLog ?? const [];

    return PopScope(
      canPop: _canPop,
      child: Scaffold(
        backgroundColor: const Color(0xFFF1F5F9),
        appBar: AppBar(
          backgroundColor: const Color(0xFF0F172A),
          foregroundColor: Colors.white,
          automaticallyImplyLeading: _canPop,
          title: Text(
            isComplete ? 'Sync complete' : 'Syncing emails…',
            style: GoogleFonts.spaceGrotesk(
              fontWeight: FontWeight.w700,
              color: Colors.white,
            ),
          ),
        ),
        body: Column(
          children: [
            _StatusHeader(progress: progress, isComplete: isComplete),

            Expanded(
              child: log.isEmpty
                  ? _EmptyLog(progress: progress)
                  : ListView.builder(
                      controller: _scrollController,
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                      itemCount: log.length,
                      itemBuilder: (_, i) => _EmailLogTile(
                        item: log[i],
                        isNewest: i == log.length - 1 && !isComplete,
                      ),
                    ),
            ),

            if (isComplete)
              SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                  child: SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF1D4ED8),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      onPressed: () => Navigator.of(context).pop(),
                      child: Text(
                        'Back to Dashboard',
                        style: GoogleFonts.spaceGrotesk(
                          fontWeight: FontWeight.w700,
                          fontSize: 15,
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
}

class _StatusHeader extends StatelessWidget {
  const _StatusHeader({required this.progress, required this.isComplete});

  final SyncProgress? progress;
  final bool isComplete;

  @override
  Widget build(BuildContext context) {
    final p = progress;
    final pct = (p != null && p.total > 0)
        ? (p.processed / p.total).clamp(0.0, 1.0)
        : null;

    return Container(
      color: const Color(0xFF0F172A),
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (!isComplete)
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Color(0xFF60A5FA),
                  ),
                )
              else
                const Icon(Icons.check_circle_rounded,
                    size: 16, color: Color(0xFF34D399)),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  p?.stage ?? 'Preparing…',
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 13,
                    color: Colors.white.withValues(alpha: 0.85),
                    fontWeight: FontWeight.w500,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (p != null && p.total > 0)
                Text(
                  '${p.processed} / ${p.total}',
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 12,
                    color: Colors.white.withValues(alpha: 0.5),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: pct,
              minHeight: 5,
              backgroundColor: Colors.white.withValues(alpha: 0.1),
              color: const Color(0xFF3B82F6),
            ),
          ),
          if (p != null && p.subscriptionsFound > 0) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                const Icon(Icons.check_circle_outline_rounded,
                    size: 13, color: Color(0xFF34D399)),
                const SizedBox(width: 5),
                Text(
                  '${p.subscriptionsFound} subscription${p.subscriptionsFound == 1 ? "" : "s"} found',
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 12,
                    color: const Color(0xFF34D399),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _EmptyLog extends StatelessWidget {
  const _EmptyLog({required this.progress});
  final SyncProgress? progress;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(
            width: 36,
            height: 36,
            child: CircularProgressIndicator(
              strokeWidth: 3,
              color: Color(0xFF3B82F6),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            progress?.stage ?? 'Initializing…',
            style: GoogleFonts.spaceGrotesk(
              fontSize: 14,
              color: const Color(0xFF64748B),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmailLogTile extends StatelessWidget {
  const _EmailLogTile({required this.item, required this.isNewest});

  final ProcessedEmail item;
  final bool isNewest;

  @override
  Widget build(BuildContext context) {
    final isSub = item.isSubscription;

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isNewest
              ? const Color(0xFF3B82F6).withValues(alpha: 0.4)
              : Colors.transparent,
          width: 1.5,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: isSub
                  ? const Color(0xFF059669).withValues(alpha: 0.1)
                  : const Color(0xFF94A3B8).withValues(alpha: 0.1),
              shape: BoxShape.circle,
            ),
            child: Icon(
              isSub
                  ? Icons.check_circle_rounded
                  : Icons.remove_circle_outline_rounded,
              size: 18,
              color: isSub
                  ? const Color(0xFF059669)
                  : const Color(0xFF94A3B8),
            ),
          ),
          const SizedBox(width: 12),

          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.subject,
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: const Color(0xFF0F172A),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if (isSub && item.serviceName != null)
                  Text(
                    item.serviceName!,
                    style: GoogleFonts.spaceGrotesk(
                      fontSize: 11,
                      color: const Color(0xFF059669),
                      fontWeight: FontWeight.w600,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),

          if (isSub && item.amount != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: const Color(0xFF059669).withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                '${item.amount} ${item.currency ?? ""}',
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: const Color(0xFF059669),
                ),
              ),
            )
          else
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: const Color(0xFFF1F5F9),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                isSub ? 'Subscription' : 'Not a bill',
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: isSub
                      ? const Color(0xFF059669)
                      : const Color(0xFF94A3B8),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
