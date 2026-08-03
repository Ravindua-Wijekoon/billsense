import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import '../app_keys.dart';
import '../models/app_notification.dart';
import '../widgets/pressable.dart';

class _NotificationMeta {
  final IconData icon;
  final Color color;
  final String label;

  const _NotificationMeta(this.icon, this.color, this.label);
}

const _typeMap = <String, _NotificationMeta>{
  'payment_failed': _NotificationMeta(
    Icons.credit_card_off_rounded,
    Color(0xFFDC2626),
    'Payment Failed',
  ),
  'trial_ending': _NotificationMeta(
    Icons.timer_rounded,
    Color(0xFFD97706),
    'Trial Ending',
  ),
  'renewal_reminder': _NotificationMeta(
    Icons.calendar_today_rounded,
    Color(0xFF1D4ED8),
    'Renewal',
  ),
  'forgotten_subscription': _NotificationMeta(
    Icons.hourglass_empty_rounded,
    Color(0xFF7C3AED),
    'Forgotten',
  ),
  'spending_alert': _NotificationMeta(
    Icons.trending_up_rounded,
    Color(0xFFEA580C),
    'Spending',
  ),
  'plan_change': _NotificationMeta(
    Icons.swap_horiz_rounded,
    Color(0xFF0369A1),
    'Plan Changed',
  ),
  'summary': _NotificationMeta(
    Icons.bar_chart_rounded,
    Color(0xFF059669),
    'Summary',
  ),
};

_NotificationMeta _meta(String type) =>
    _typeMap[type] ??
    const _NotificationMeta(
        Icons.notifications_rounded, Color(0xFF64748B), 'Alert');

Color _priorityColor(String p) => switch (p) {
      'high' => const Color(0xFFDC2626),
      'medium' => const Color(0xFFD97706),
      _ => const Color(0xFF059669),
    };

class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key, required this.userId});

  final String userId;

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  /// Read ("Earlier") notifications fetched per scroll batch. Unread are
  /// always loaded in full and never paginated.
  static const _pageSize = 20;

  final ScrollController _scrollController = ScrollController();

  /// All unread notifications, shown at once under "New". Driven by a live
  /// Firestore stream so newly-arrived alerts appear without a manual refresh.
  final List<AppNotification> _unread = [];
  StreamSubscription<QuerySnapshot>? _unreadSub;
  bool _unreadLoaded = false;

  /// Read notifications, paginated in batches under "Earlier".
  final List<AppNotification> _read = [];

  DocumentSnapshot? _lastReadDoc;
  bool _isLoadingMore = false;
  bool _hasMoreRead = true;
  bool _initialLoadDone = false;
  Object? _error;

  String get userId => widget.userId;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _subscribeUnread();
    _loadReadInitial();
  }

  @override
  void dispose() {
    _unreadSub?.cancel();
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    // Trigger the next batch a little before the very bottom for a seamless feel.
    if (pos.pixels >= pos.maxScrollExtent - 300) {
      _loadMoreRead();
    }
  }

  /// Live stream of all unread notifications (shown in full under "New").
  void _subscribeUnread() {
    _unreadSub = FirebaseFirestore.instance
        .collection('notifications')
        .where('user_id', isEqualTo: userId)
        // Show every alert the user hasn't read, regardless of push-delivery
        // status. The server uses 'status' for delivery too ('pending' →
        // 'sent'/'failed_to_push'), but none of that should hide an alert —
        // only 'read' moves it to "Earlier". (On iOS push always fails, yet the
        // alert must still appear here.) A Firestore inequality filter requires
        // the first orderBy to be on that field, so we order by status then
        // created_at and re-sort by recency client-side in _onUnreadSnapshot.
        .where('status', isNotEqualTo: 'read')
        .orderBy('status')
        .orderBy('created_at', descending: true)
        .snapshots()
        .listen(_onUnreadSnapshot, onError: (Object e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _unreadLoaded = true;
      });
    });
  }

  void _onUnreadSnapshot(QuerySnapshot snap) {
    if (!mounted) return;
    // Exclude any item already moved to "Earlier" locally, so a just-read card
    // can't briefly reappear under "New" if the stream lags the write.
    final readIds = _read.map((n) => n.id).toSet();
    setState(() {
      _unread
        ..clear()
        ..addAll(snap.docs
            .map(AppNotification.fromFirestore)
            .where((n) => !readIds.contains(n.id)))
        // Query is ordered by status first (required by the inequality filter),
        // so re-sort by recency for display: newest alert on top.
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      _unreadLoaded = true;
      _error = null;
    });
  }

  /// First page of read ("Earlier") notifications on screen open.
  Future<void> _loadReadInitial() async {
    await _loadMoreRead(force: true);
    if (mounted) setState(() => _initialLoadDone = true);
  }

  Future<void> _loadMoreRead({bool force = false}) async {
    if (!force && (_isLoadingMore || !_hasMoreRead)) return;
    if (_isLoadingMore) return;
    setState(() => _isLoadingMore = true);

    try {
      Query query = FirebaseFirestore.instance
          .collection('notifications')
          .where('user_id', isEqualTo: userId)
          .where('status', isEqualTo: 'read')
          .orderBy('created_at', descending: true)
          .limit(_pageSize);
      if (_lastReadDoc != null) {
        query = query.startAfterDocument(_lastReadDoc!);
      }

      final snap = await query.get();
      final docs = snap.docs;
      if (docs.isNotEmpty) {
        _lastReadDoc = docs.last;
        _read.addAll(docs.map(AppNotification.fromFirestore));
      }
      if (docs.length < _pageSize) _hasMoreRead = false;
      _error = null;
    } catch (e) {
      _error = e;
    } finally {
      if (mounted) setState(() => _isLoadingMore = false);
    }
  }

  Future<void> _refresh() async {
    // Unread is live via the stream; pull-to-refresh only resets the paginated
    // "Earlier" list back to its first page.
    setState(() {
      _read.clear();
      _lastReadDoc = null;
      _hasMoreRead = true;
      _initialLoadDone = false;
      _error = null;
    });
    await _loadReadInitial();
  }

  /// Move a notification from "New" to "Earlier" locally so the card restyles
  /// without a full reload.
  void _markItemRead(String id) {
    final idx = _unread.indexWhere((n) => n.id == id);
    if (idx == -1) return;
    setState(() {
      final moved = _unread.removeAt(idx).copyWith(status: 'read');
      _read.insert(0, moved);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      body: RefreshIndicator(
        onRefresh: _refresh,
        color: const Color(0xFF1D4ED8),
        child: CustomScrollView(
          controller: _scrollController,
          slivers: [
            _buildAppBar(context),
            ..._buildBody(),
          ],
        ),
      ),
    );
  }

  Widget _buildAppBar(BuildContext context) {
    return SliverAppBar(
      expandedHeight: 160,
      pinned: true,
      backgroundColor: const Color(0xFF0F172A),
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      flexibleSpace: FlexibleSpaceBar(
        collapseMode: CollapseMode.pin,
        background: Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              colors: [Color(0xFF0F172A), Color(0xFF7C3AED), Color(0xFFA855F7)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
          child: Stack(
            children: [
              Positioned(
                top: -30,
                right: -30,
                child: Container(
                  width: 160,
                  height: 160,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white.withValues(alpha: 0.05),
                  ),
                ),
              ),
              SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 16, 24, 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          'AI POWERED',
                          style: GoogleFonts.spaceGrotesk(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: Colors.white.withValues(alpha: 0.9),
                            letterSpacing: 1.2,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Smart Alerts',
                        style: GoogleFonts.spaceGrotesk(
                          fontSize: 28,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                          height: 1.1,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Renewals, failed payments & more',
                        style: GoogleFonts.spaceGrotesk(
                          fontSize: 13,
                          color: Colors.white.withValues(alpha: 0.6),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        _MarkAllReadButton(userId: userId, onDone: _refresh),
        const SizedBox(width: 8),
      ],
    );
  }

  List<Widget> _buildBody() {
    // First load in progress — nothing to show yet.
    if ((!_initialLoadDone || !_unreadLoaded) && _unread.isEmpty && _read.isEmpty) {
      return const [SliverFillRemaining(child: _LoadingState())];
    }

    // First load failed with no cached items.
    if (_error != null && _unread.isEmpty && _read.isEmpty) {
      return [
        SliverFillRemaining(child: _ErrorState(error: _error.toString())),
      ];
    }

    if (_unread.isEmpty && _read.isEmpty) {
      return const [SliverFillRemaining(child: _EmptyState())];
    }

    final unread = _unread;
    final read = _read;

    return [
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        sliver: SliverList(
          delegate: SliverChildListDelegate([
            if (unread.isNotEmpty) ...[
              _SectionHeader(
                title: 'New',
                count: unread.length,
                color: const Color(0xFF1D4ED8),
              ),
              ...unread.map((n) => _NotificationCard(
                    notification: n,
                    userId: userId,
                    onRead: () => _markItemRead(n.id),
                  )),
            ],
            if (read.isNotEmpty) ...[
              _SectionHeader(
                title: 'Earlier',
                count: read.length,
                color: const Color(0xFF94A3B8),
              ),
              ...read.map((n) => _NotificationCard(
                    notification: n,
                    userId: userId,
                    onRead: () => _markItemRead(n.id),
                  )),
            ],
          ]),
        ),
      ),
      SliverToBoxAdapter(child: _buildFooter()),
    ];
  }

  Widget _buildFooter() {
    if (_isLoadingMore) {
      return const Padding(
        padding: EdgeInsets.fromLTRB(16, 8, 16, 28),
        child: Center(
          child: SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: Color(0xFF1D4ED8),
            ),
          ),
        ),
      );
    }
    if (!_hasMoreRead) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        child: Center(
          child: Text(
            "You're all caught up",
            style: GoogleFonts.spaceGrotesk(
              fontSize: 12,
              color: const Color(0xFF94A3B8),
            ),
          ),
        ),
      );
    }
    return const SizedBox(height: 24);
  }
}

class _MarkAllReadButton extends StatefulWidget {
  const _MarkAllReadButton({required this.userId, this.onDone});
  final String userId;
  final Future<void> Function()? onDone;

  @override
  State<_MarkAllReadButton> createState() => _MarkAllReadButtonState();
}

class _MarkAllReadButtonState extends State<_MarkAllReadButton> {
  bool _loading = false;

  Future<void> _markAll() async {
    if (_loading) return;
    setState(() => _loading = true);
    try {
      // Use whereIn instead of isNotEqualTo to avoid requiring a separate
      // composite index (the != operator needs its own index distinct from
      // the one the unread stream uses).
      final snap = await FirebaseFirestore.instance
          .collection('notifications')
          .where('user_id', isEqualTo: widget.userId)
          .where('status', whereIn: ['pending', 'sent', 'failed_to_push'])
          .get();

      if (snap.docs.isNotEmpty) {
        final batch = FirebaseFirestore.instance.batch();
        for (final doc in snap.docs) {
          batch.update(doc.reference, {'status': 'read'});
        }
        await batch.commit();
      }

      await widget.onDone?.call();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to mark all read: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: _loading ? null : () { _markAll(); },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.white.withValues(alpha: 0.2)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _loading
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.done_all_rounded, color: Colors.white, size: 14),
            const SizedBox(width: 5),
            Text(
              'Mark all read',
              style: GoogleFonts.spaceGrotesk(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Colors.white,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.title,
    required this.count,
    required this.color,
  });

  final String title;
  final int count;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 12, 4, 8),
      child: Row(
        children: [
          Text(
            title,
            style: GoogleFonts.spaceGrotesk(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: color,
              letterSpacing: 0.5,
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding:
                const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              '$count',
              style: GoogleFonts.spaceGrotesk(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _NotificationCard extends StatelessWidget {
  const _NotificationCard({
    required this.notification,
    required this.userId,
    this.onRead,
  });

  final AppNotification notification;
  final String userId;
  final VoidCallback? onRead;

  Future<void> _markRead() async {
    if (notification.isRead) return;
    onRead?.call();
    await FirebaseFirestore.instance
        .collection('notifications')
        .doc(notification.id)
        .update({'status': 'read'});
  }

  void _showDetail(BuildContext context) {
    _markRead();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _NotificationDetail(notification: notification),
    );
  }

  @override
  Widget build(BuildContext context) {
    final meta = _meta(notification.notificationType);
    final pColor = _priorityColor(notification.priority);
    final isUnread = !notification.isRead;

    return Pressable(
      onTap: () => _showDetail(context),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 300),
        margin: const EdgeInsets.only(bottom: 10),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isUnread
                ? pColor.withValues(alpha: 0.25)
                : const Color(0xFFE2E8F0),
            width: isUnread ? 1.5 : 1,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isUnread ? 0.06 : 0.03),
              blurRadius: isUnread ? 12 : 6,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: meta.color.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(meta.icon, color: meta.color, size: 22),
              ),
              const SizedBox(width: 14),

              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            notification.title,
                            style: GoogleFonts.spaceGrotesk(
                              fontSize: 14,
                              fontWeight: isUnread
                                  ? FontWeight.w700
                                  : FontWeight.w600,
                              color: const Color(0xFF0F172A),
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        _PriorityBadge(priority: notification.priority),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      notification.body,
                      style: GoogleFonts.spaceGrotesk(
                        fontSize: 13,
                        color: const Color(0xFF64748B),
                        height: 1.45,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: meta.color.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            meta.label,
                            style: GoogleFonts.spaceGrotesk(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: meta.color,
                              letterSpacing: 0.3,
                            ),
                          ),
                        ),
                        const Spacer(),
                        Text(
                          _timeAgo(notification.createdAt),
                          style: GoogleFonts.spaceGrotesk(
                            fontSize: 11,
                            color: const Color(0xFF94A3B8),
                          ),
                        ),
                        if (isUnread) ...[
                          const SizedBox(width: 8),
                          Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: pColor,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PriorityBadge extends StatelessWidget {
  const _PriorityBadge({required this.priority});
  final String priority;

  @override
  Widget build(BuildContext context) {
    final color = _priorityColor(priority);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        priority.toUpperCase(),
        style: GoogleFonts.spaceGrotesk(
          fontSize: 9,
          fontWeight: FontWeight.w800,
          color: color,
          letterSpacing: 0.5,
        ),
      ),
    );
  }
}

class _NotificationDetail extends StatelessWidget {
  const _NotificationDetail({required this.notification});
  final AppNotification notification;

  @override
  Widget build(BuildContext context) {
    final meta = _meta(notification.notificationType);

    return Container(
      margin: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(28, 16, 28, 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: const Color(0xFFE2E8F0),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 24),
            Row(
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    color: meta.color.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(meta.icon, color: meta.color, size: 26),
                ),
                const SizedBox(width: 16),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      notification.serviceName,
                      style: GoogleFonts.spaceGrotesk(
                        fontSize: 13,
                        color: const Color(0xFF64748B),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    _PriorityBadge(priority: notification.priority),
                  ],
                ),
                const Spacer(),
                Text(
                  _timeAgo(notification.createdAt),
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 12,
                    color: const Color(0xFF94A3B8),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            Text(
              notification.title,
              style: GoogleFonts.spaceGrotesk(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: const Color(0xFF0F172A),
                height: 1.3,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              notification.body,
              style: GoogleFonts.spaceGrotesk(
                fontSize: 15,
                color: const Color(0xFF475569),
                height: 1.6,
              ),
            ),
            if (notification.reasoning.isNotEmpty) ...[
              const SizedBox(height: 20),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.auto_awesome_rounded,
                        size: 16, color: Color(0xFF94A3B8)),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        notification.reasoning,
                        style: GoogleFonts.spaceGrotesk(
                          fontSize: 12,
                          color: const Color(0xFF64748B),
                          height: 1.5,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 24),
            if (notification.deepLink != null && notification.deepLink!.isNotEmpty)
              Row(
                children: [
                  Expanded(
                    child: FilledButton(
                      onPressed: () {
                        Navigator.pop(context);
                        _navigateDeepLink(notification.deepLink);
                      },
                      child: const Text('View'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Dismiss'),
                    ),
                  ),
                ],
              )
            else
            SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Dismiss'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(48),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 100,
              height: 100,
              decoration: BoxDecoration(
                color: const Color(0xFFF1F5F9),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.notifications_none_rounded,
                size: 44,
                color: Color(0xFFCBD5E1),
              ),
            ),
            const SizedBox(height: 24),
            Text(
              'All clear!',
              style: GoogleFonts.spaceGrotesk(
                fontSize: 22,
                fontWeight: FontWeight.w800,
                color: const Color(0xFF334155),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              'No notifications yet. The AI agent will alert you when something needs your attention.',
              textAlign: TextAlign.center,
              style: GoogleFonts.spaceGrotesk(
                fontSize: 14,
                color: const Color(0xFF94A3B8),
                height: 1.6,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LoadingState extends StatelessWidget {
  const _LoadingState();

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: CircularProgressIndicator(
        strokeWidth: 2,
        color: Color(0xFF1D4ED8),
      ),
    );
  }
}

class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.error});
  final String error;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(40),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.error_outline_rounded,
                size: 48, color: Color(0xFFDC2626)),
            const SizedBox(height: 16),
            Text(
              'Could not load notifications',
              style: GoogleFonts.spaceGrotesk(
                  fontWeight: FontWeight.w700,
                  color: const Color(0xFF0F172A)),
            ),
            const SizedBox(height: 8),
            Text(
              error,
              textAlign: TextAlign.center,
              style: GoogleFonts.spaceGrotesk(
                  fontSize: 12, color: const Color(0xFF94A3B8)),
            ),
          ],
        ),
      ),
    );
  }
}

class NotificationBadge extends StatelessWidget {
  const NotificationBadge({super.key, required this.userId, required this.child});

  final String userId;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot>(
      stream: FirebaseFirestore.instance
          .collection('notifications')
          .where('user_id', isEqualTo: userId)
          .where('status', isEqualTo: 'pending')
          .snapshots(),
      builder: (context, snap) {
        final count = snap.data?.docs.length ?? 0;
        if (count == 0) return child;
        return Badge(
          label: Text(count > 9 ? '9+' : '$count'),
          backgroundColor: const Color(0xFFDC2626),
          child: child,
        );
      },
    );
  }
}

/// Mirrors NotificationBannerService._navigate().
void _navigateDeepLink(String? deepLink) {
  if (deepLink != null && deepLink.startsWith('subscription:')) {
    final docId = deepLink.substring('subscription:'.length);
    if (docId.isNotEmpty) {
      onPushSubscriptionDetail?.call(docId);
      return;
    }
  }
  final tabIndex = switch (deepLink) {
    'billsense://dashboard' || 'tab:dashboard' => 0,
    'tab:settings' => 3,
    _ => 2,
  };
  onSwitchTab?.call(tabIndex);
}

String _timeAgo(DateTime dt) {
  final diff = DateTime.now().difference(dt);
  if (diff.inMinutes < 1) return 'Just now';
  if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
  if (diff.inHours < 24) return '${diff.inHours}h ago';
  if (diff.inDays < 7) return '${diff.inDays}d ago';
  return DateFormat('MMM d').format(dt);
}
