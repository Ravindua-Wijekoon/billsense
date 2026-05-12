import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../services/audit_log_service.dart';

class AuditLogScreen extends StatelessWidget {
  const AuditLogScreen({super.key, required this.userId});

  final String userId;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF1F5F9),
      body: CustomScrollView(
        slivers: [
          _buildHeader(context),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 120),
            sliver: StreamBuilder<QuerySnapshot>(
              stream: AuditLogService.stream(userId),
              builder: (context, snap) {
                if (snap.connectionState == ConnectionState.waiting) {
                  return const SliverFillRemaining(
                    child: Center(child: CircularProgressIndicator()),
                  );
                }
                final docs = snap.data?.docs ?? [];
                if (docs.isEmpty) {
                  return SliverFillRemaining(
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.history_rounded,
                              size: 56, color: Color(0xFFCBD5E1)),
                          const SizedBox(height: 12),
                          Text(
                            'No activity yet',
                            style: GoogleFonts.inter(
                              fontSize: 16,
                              color: const Color(0xFF94A3B8),
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }
                return SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (context, i) => _AuditEntry(doc: docs[i]),
                    childCount: docs.length,
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    return SliverToBoxAdapter(
      child: Container(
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
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
            child: Row(
              children: [
                GestureDetector(
                  onTap: () => Navigator.of(context).pop(),
                  child: Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.arrow_back_ios_new_rounded,
                        color: Colors.white, size: 16),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Activity Log',
                        style: GoogleFonts.inter(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                      Text(
                        'Your security & data activity',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          color: Colors.white.withValues(alpha: 0.65),
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: const Color(0xFF60A5FA).withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                        color: const Color(0xFF60A5FA).withValues(alpha: 0.4)),
                  ),
                  child: Text(
                    'PRIVACY',
                    style: GoogleFonts.inter(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: const Color(0xFF60A5FA),
                      letterSpacing: 0.8,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AuditEntry extends StatelessWidget {
  const _AuditEntry({required this.doc});

  final QueryDocumentSnapshot doc;

  @override
  Widget build(BuildContext context) {
    final data = doc.data() as Map<String, dynamic>;
    final action = data['action'] as String? ?? '';
    final metadata = data['metadata'] as Map<String, dynamic>? ?? {};
    final ts = data['timestamp'];
    final platform = data['platform'] as String? ?? '';

    final (:icon, :color, :label) = _actionMeta(action);

    String timeStr = '';
    if (ts is Timestamp) {
      final dt = ts.toDate().toLocal();
      timeStr =
          '${dt.day}/${dt.month}/${dt.year}  ${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, color: color, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: GoogleFonts.inter(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: const Color(0xFF0F172A),
                    ),
                  ),
                  if (metadata.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      _formatMeta(metadata),
                      style: GoogleFonts.inter(
                        fontSize: 11,
                        color: const Color(0xFF64748B),
                      ),
                    ),
                  ],
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      if (timeStr.isNotEmpty)
                        Text(
                          timeStr,
                          style: GoogleFonts.inter(
                            fontSize: 10,
                            color: const Color(0xFF94A3B8),
                          ),
                        ),
                      if (timeStr.isNotEmpty && platform.isNotEmpty)
                        Text('  ·  ',
                            style: GoogleFonts.inter(
                                fontSize: 10, color: const Color(0xFF94A3B8))),
                      if (platform.isNotEmpty)
                        Text(
                          platform,
                          style: GoogleFonts.inter(
                            fontSize: 10,
                            color: const Color(0xFF94A3B8),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _formatMeta(Map<String, dynamic> m) {
    return m.entries
        .where((e) => e.value != null)
        .map((e) => '${e.key}: ${e.value}')
        .join('  ·  ');
  }

  ({IconData icon, Color color, String label}) _actionMeta(String action) {
    return switch (action) {
      'user.signed_in' => (
          icon: Icons.login_rounded,
          color: const Color(0xFF059669),
          label: 'Signed in'
        ),
      'user.signed_out' => (
          icon: Icons.logout_rounded,
          color: const Color(0xFFDC2626),
          label: 'Signed out'
        ),
      'user.terms_accepted' => (
          icon: Icons.check_circle_rounded,
          color: const Color(0xFF059669),
          label: 'Terms accepted'
        ),
      'user.terms_declined' => (
          icon: Icons.cancel_rounded,
          color: const Color(0xFFDC2626),
          label: 'Terms declined'
        ),
      'user.onboarding_completed' => (
          icon: Icons.celebration_rounded,
          color: const Color(0xFF7C3AED),
          label: 'Onboarding completed'
        ),
      'gmail.sync_started' => (
          icon: Icons.sync_rounded,
          color: const Color(0xFF0369A1),
          label: 'Gmail sync started'
        ),
      'gmail.sync_completed' => (
          icon: Icons.sync_rounded,
          color: const Color(0xFF059669),
          label: 'Gmail sync completed'
        ),
      'gmail.emails_fetched' => (
          icon: Icons.mark_email_read_rounded,
          color: const Color(0xFF0369A1),
          label: 'Emails scanned'
        ),
      'agent.run_started' => (
          icon: Icons.smart_toy_rounded,
          color: const Color(0xFF7C3AED),
          label: 'AI agent started'
        ),
      'agent.run_completed' => (
          icon: Icons.smart_toy_rounded,
          color: const Color(0xFF059669),
          label: 'AI agent completed'
        ),
      'agent.run_failed' => (
          icon: Icons.smart_toy_rounded,
          color: const Color(0xFFDC2626),
          label: 'AI agent failed'
        ),
      'notification.delivered' => (
          icon: Icons.notifications_rounded,
          color: const Color(0xFFF59E0B),
          label: 'Notification sent'
        ),
      'data.exported' => (
          icon: Icons.download_rounded,
          color: const Color(0xFF0369A1),
          label: 'Data exported'
        ),
      _ => (
          icon: Icons.history_rounded,
          color: const Color(0xFF94A3B8),
          label: action
        ),
    };
  }
}
