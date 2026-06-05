import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../services/audit_log_service.dart';
import '../widgets/pressable.dart';

// Terminal palette.
const _kBg = Color(0xFF0B0E14);
const _kBar = Color(0xFF11161F);
const _kText = Color(0xFFC9D1D9);
const _kDim = Color(0xFF6E7681);
const _kGreen = Color(0xFF3FB950);
const _kRed = Color(0xFFF85149);
const _kBlue = Color(0xFF58A6FF);
const _kYellow = Color(0xFFD29922);

TextStyle _mono({double size = 12, Color color = _kText, FontWeight weight = FontWeight.w400}) =>
    GoogleFonts.robotoMono(fontSize: size, color: color, fontWeight: weight, height: 1.45);

class AuditLogScreen extends StatelessWidget {
  const AuditLogScreen({super.key, required this.userId});

  final String userId;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _kBg,
      body: CustomScrollView(
        slivers: [
          _buildHeader(context),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 120),
            sliver: StreamBuilder<QuerySnapshot>(
              stream: AuditLogService.stream(userId),
              builder: (context, snap) {
                if (snap.connectionState == ConnectionState.waiting) {
                  return SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(child: Text('loading…', style: _mono(color: _kDim))),
                  );
                }
                final docs = snap.data?.docs ?? [];
                if (docs.isEmpty) {
                  return SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(
                      child: Text('// no activity logged yet',
                          style: _mono(color: _kDim)),
                    ),
                  );
                }
                return SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (context, i) => _AuditLine(doc: docs[i]),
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
        color: _kBar,
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Pressable(
                      onTap: () => Navigator.of(context).pop(),
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: Text('‹ back', style: _mono(color: _kDim, size: 13)),
                      ),
                    ),
                    const Spacer(),
                    Container(
                      width: 9,
                      height: 9,
                      decoration: const BoxDecoration(
                        color: _kGreen,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text('live', style: _mono(color: _kDim, size: 11)),
                  ],
                ),
                const SizedBox(height: 6),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(
                    r'$ tail -f activity.log',
                    style: _mono(color: _kText, size: 14, weight: FontWeight.w600),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(
                    '# security & data activity',
                    style: _mono(color: _kDim, size: 11),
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

class _AuditLine extends StatelessWidget {
  const _AuditLine({required this.doc});

  final QueryDocumentSnapshot doc;

  @override
  Widget build(BuildContext context) {
    final data = doc.data() as Map<String, dynamic>;
    final action = data['action'] as String? ?? '';
    final metadata = data['metadata'] as Map<String, dynamic>? ?? {};
    final ts = data['timestamp'];
    final platform = data['platform'] as String? ?? '';

    final (:color, :tag) = _level(action);

    String timeStr = '--/-- --:--:--';
    if (ts is Timestamp) {
      final dt = ts.toDate().toLocal();
      String two(int n) => n.toString().padLeft(2, '0');
      timeStr =
          '${two(dt.month)}-${two(dt.day)} ${two(dt.hour)}:${two(dt.minute)}:${two(dt.second)}';
    }

    final metaStr = _formatMeta(metadata);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: RichText(
        text: TextSpan(
          style: _mono(),
          children: [
            TextSpan(text: '$timeStr  ', style: _mono(color: _kDim)),
            TextSpan(text: '$tag ', style: _mono(color: color, weight: FontWeight.w700)),
            TextSpan(text: action, style: _mono(color: _kText, weight: FontWeight.w600)),
            if (metaStr.isNotEmpty)
              TextSpan(text: '  $metaStr', style: _mono(color: _kDim)),
            if (platform.isNotEmpty)
              TextSpan(text: '  [$platform]', style: _mono(color: _kDim)),
          ],
        ),
      ),
    );
  }

  String _formatMeta(Map<String, dynamic> m) {
    return m.entries
        .where((e) => e.value != null)
        .map((e) => '${e.key}=${e.value}')
        .join(' ');
  }

  // Map an action to a terminal log level + colour.
  ({Color color, String tag}) _level(String action) {
    if (action.endsWith('failed') || action.endsWith('declined')) {
      return (color: _kRed, tag: 'ERR ');
    }
    if (action.endsWith('completed') ||
        action.endsWith('accepted') ||
        action.endsWith('fetched') ||
        action == 'data.exported' ||
        action == 'user.signed_in' ||
        action == 'user.onboarding_completed') {
      return (color: _kGreen, tag: 'OK  ');
    }
    if (action == 'notification.delivered') {
      return (color: _kYellow, tag: 'WARN');
    }
    if (action.endsWith('started') || action == 'user.signed_out') {
      return (color: _kBlue, tag: 'INFO');
    }
    return (color: _kDim, tag: 'LOG ');
  }
}
