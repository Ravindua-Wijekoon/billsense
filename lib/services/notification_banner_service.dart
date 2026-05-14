import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../app_keys.dart';
import '../models/app_notification.dart';

/// Listens for agent notifications created in the last 60 seconds and surfaces
/// them as styled floating cards without requiring the user to open the Alerts tab.
///
/// Priority mapping:
///   high   → 8-second floating card, red accent, View + dismiss button
///   medium → 5-second floating card, blue accent, View button
///   low    → 3-second floating card, slate accent, no action
///
/// Tab / route navigation uses the [onSwitchTab] and [onPushSubscriptionDetail]
/// callbacks defined in app_keys.dart (see that file for the rationale).
class NotificationBannerService {
  NotificationBannerService._();

  static StreamSubscription<QuerySnapshot>? _sub;

  /// IDs of notifications already shown this session — prevents duplicate banners
  /// if the snapshot fires multiple times for the same doc.
  static final _shownIds = <String>{};

  /// Start listening for new notifications for [userId].
  /// Safe to call again on user switch — cancels any previous subscription first.
  static void startListening({required String userId}) {
    _sub?.cancel();
    _shownIds.clear();

    // Only surface notifications created in the last 60 seconds so we don't
    // flash banners for old docs on app launch. 60s covers the longest agent
    // run (~50s with rate-limit delays). Limit 5 — agent produces max 3/run.
    final cutoff = Timestamp.fromDate(
      DateTime.now().subtract(const Duration(seconds: 60)),
    );

    _sub = FirebaseFirestore.instance
        .collection('notifications')
        .where('user_id', isEqualTo: userId)
        .where('created_at', isGreaterThan: cutoff)
        .orderBy('created_at', descending: true)
        .limit(5)
        .snapshots()
        .listen((snap) {
      for (final change in snap.docChanges) {
        if (change.type != DocumentChangeType.added) continue;
        final id = change.doc.id;
        if (_shownIds.contains(id)) continue;
        _shownIds.add(id);
        _show(AppNotification.fromFirestore(change.doc));
      }
    });
  }

  /// Stop listening — call from MainShell.dispose().
  static void stopListening() {
    _sub?.cancel();
    _sub = null;
  }

  // ── Private helpers ────────────────────────────────────────────────────────

  static void _show(AppNotification notification) {
    final messenger = scaffoldMessengerKey.currentState;
    if (messenger == null) return;

    final (accentColor, duration, showView) = switch (notification.priority) {
      'high'   => (const Color(0xFFDC2626), const Duration(seconds: 8), true),
      'medium' => (const Color(0xFF1D4ED8), const Duration(seconds: 5), true),
      _        => (const Color(0xFF475569), const Duration(seconds: 3), false),
    };

    messenger.showSnackBar(
      SnackBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        padding: EdgeInsets.zero,
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        duration: duration,
        behavior: SnackBarBehavior.floating,
        content: _BannerCard(
          notification: notification,
          accentColor: accentColor,
          showView: showView,
          onView: () {
            messenger.hideCurrentSnackBar();
            _navigate(notification.deepLink);
          },
          onDismiss: messenger.hideCurrentSnackBar,
        ),
      ),
    );
  }

  /// Routes a deep_link value to the correct tab or screen.
  ///
  /// Supported formats (matching what notification_sender.py writes):
  ///   billsense://notifications  → Alerts tab (index 2)
  ///   billsense://dashboard      → Dashboard tab (index 0)
  ///   tab:dashboard              → Dashboard tab (index 0)
  ///   tab:notifications          → Alerts tab (index 2)
  ///   tab:settings               → Settings tab (index 3)
  ///   subscription:{docId}       → SubscriptionDetailScreen via onPushSubscriptionDetail
  ///   null / anything else       → Alerts tab (index 2)
  static void _navigate(String? deepLink) {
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
}

// ── Custom banner card widget ─────────────────────────────────────────────────

class _BannerCard extends StatelessWidget {
  const _BannerCard({
    required this.notification,
    required this.accentColor,
    required this.showView,
    required this.onView,
    required this.onDismiss,
  });

  final AppNotification notification;
  final Color accentColor;
  final bool showView;
  final VoidCallback onView;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final icon = _typeIcon(notification.notificationType);

    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(14),
        border: Border(
          left: BorderSide(color: accentColor, width: 3),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.35),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            // Type icon
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: accentColor.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(9),
              ),
              child: Icon(icon, color: accentColor, size: 18),
            ),
            const SizedBox(width: 12),

            // Text content
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          notification.title,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            height: 1.2,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 6),
                      _PriorityPill(
                        label: notification.priority.toUpperCase(),
                        color: accentColor,
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    notification.body,
                    style: const TextStyle(
                      color: Color(0xFF94A3B8),
                      fontSize: 12,
                      height: 1.35,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),

            // Actions
            const SizedBox(width: 8),
            if (showView)
              _ActionButton(
                label: 'View',
                color: accentColor,
                onTap: onView,
              ),
            const SizedBox(width: 4),
            _DismissButton(onTap: onDismiss),
          ],
        ),
      ),
    );
  }
}

class _PriorityPill extends StatelessWidget {
  const _PriorityPill({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 9,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.4,
        ),
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.label,
    required this.color,
    required this.onTap,
  });

  final String label;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.18),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: color,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

class _DismissButton extends StatelessWidget {
  const _DismissButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 28,
        height: 28,
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.07),
          borderRadius: BorderRadius.circular(7),
        ),
        child: const Icon(
          Icons.close_rounded,
          color: Color(0xFF64748B),
          size: 15,
        ),
      ),
    );
  }
}

// ── Notification type → icon mapping ─────────────────────────────────────────
// Mirrors the _typeMap in notifications_screen.dart.

IconData _typeIcon(String type) => switch (type) {
      'payment_failed'          => Icons.credit_card_off_rounded,
      'trial_ending'            => Icons.timer_rounded,
      'renewal_reminder'        => Icons.calendar_today_rounded,
      'forgotten_subscription'  => Icons.hourglass_empty_rounded,
      'spending_alert'          => Icons.trending_up_rounded,
      'plan_change'             => Icons.swap_horiz_rounded,
      'summary'                 => Icons.bar_chart_rounded,
      _                         => Icons.notifications_rounded,
    };
