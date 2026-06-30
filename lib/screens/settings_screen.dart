import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/firestore_service.dart';
import 'audit_log_screen.dart';
import 'pipeline_debug_screen.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    this.onSignOut,
    this.userId,
    this.onSyncNow,
  });

  final VoidCallback? onSignOut;
  final String? userId;
  final Future<void> Function()? onSyncNow;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _firestore = FirestoreService();
  DateTime? _lastSynced;
  bool _syncing = false;
  double? _spendLimit;

  @override
  void initState() {
    super.initState();
    _loadLastSynced();
    _loadSpendLimit();
  }

  Future<void> _loadSpendLimit() async {
    final uid = widget.userId;
    if (uid == null) return;
    final limit = await _firestore.getMonthlySpendLimit(uid);
    if (mounted) setState(() => _spendLimit = limit);
  }

  Future<void> _editSpendLimit() async {
    final uid = widget.userId;
    if (uid == null) return;
    final controller = TextEditingController(
      text: _spendLimit != null ? _spendLimit!.toStringAsFixed(0) : '',
    );
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          'Monthly spend limit',
          style: GoogleFonts.spaceGrotesk(
            fontWeight: FontWeight.w800,
            color: const Color(0xFF0F172A),
          ),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Get an alert when your total monthly subscription spend goes '
              'over this amount. Leave empty to turn it off.',
              style: GoogleFonts.spaceGrotesk(
                color: const Color(0xFF64748B),
                height: 1.5,
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: controller,
              autofocus: true,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                prefixText: '\$ ',
                hintText: 'e.g. 100',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(
              'Cancel',
              style: GoogleFonts.spaceGrotesk(
                fontWeight: FontWeight.w600,
                color: const Color(0xFF64748B),
              ),
            ),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(
              'Save',
              style: GoogleFonts.spaceGrotesk(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );

    if (saved != true || !mounted) return;
    final text = controller.text.trim();
    final parsed = text.isEmpty ? null : double.tryParse(text);
    await _firestore.setMonthlySpendLimit(uid, parsed);
    if (mounted) setState(() => _spendLimit = parsed);
  }

  Future<void> _loadLastSynced() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('last_sync_timestamp');
    if (raw != null) {
      final dt = DateTime.tryParse(raw);
      if (dt != null && mounted) setState(() => _lastSynced = dt.toLocal());
    }
  }

  Future<void> _syncNow() async {
    if (_syncing || widget.onSyncNow == null) return;
    setState(() => _syncing = true);
    await widget.onSyncNow!();
    await _loadLastSynced();
    if (mounted) setState(() => _syncing = false);
  }

  Future<void> _confirmSignOut() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          'Sign out?',
          style: GoogleFonts.spaceGrotesk(
            fontWeight: FontWeight.w800,
            color: const Color(0xFF0F172A),
          ),
        ),
        content: Text(
          'You’ll need to sign in with Google again to access your subscriptions.',
          style: GoogleFonts.spaceGrotesk(
            color: const Color(0xFF64748B),
            height: 1.5,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(
              'Cancel',
              style: GoogleFonts.spaceGrotesk(
                fontWeight: FontWeight.w600,
                color: const Color(0xFF64748B),
              ),
            ),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: Colors.red.shade500,
            ),
            child: Text(
              'Sign out',
              style: GoogleFonts.spaceGrotesk(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );

    if (confirmed == true) widget.onSignOut?.call();
  }

  String _formatLastSynced(DateTime dt) {
    final diff = DateTime.now().difference(dt);
    if (diff.inSeconds < 60) return 'Just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes} min ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    if (diff.inDays == 1) return 'Yesterday';
    return '${dt.day}/${dt.month}/${dt.year}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF1F5F9),
      body: CustomScrollView(
        slivers: [
          _buildHeader(),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 24, 16, 120),
            sliver: SliverList(
              delegate: SliverChildListDelegate([
                _buildSection(
                  title: 'ACCOUNT',
                  tiles: [
                    _SettingsTile(
                      icon: Icons.person_rounded,
                      iconColor: const Color(0xFF1D4ED8),
                      label: 'Profile',
                      onTap: () {},
                    ),
                    _SettingsTile(
                      icon: Icons.logout_rounded,
                      iconColor: Colors.red.shade500,
                      label: 'Sign out',
                      onTap: widget.onSignOut == null ? () {} : _confirmSignOut,
                      isDestructive: true,
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                _buildSection(
                  title: 'NOTIFICATIONS',
                  tiles: [
                    _SettingsTile(
                      icon: Icons.notifications_rounded,
                      iconColor: const Color(0xFF7C3AED),
                      label: 'Push notifications',
                      trailing: _TrailingText('On'),
                      onTap: () {},
                    ),
                    _SettingsTile(
                      icon: Icons.schedule_rounded,
                      iconColor: const Color(0xFF059669),
                      label: 'Alert timing',
                      trailing: _TrailingText('Smart'),
                      onTap: () {},
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                _buildSection(
                  title: 'BUDGET',
                  tiles: [
                    _SettingsTile(
                      icon: Icons.account_balance_wallet_rounded,
                      iconColor: const Color(0xFFD97706),
                      label: 'Monthly spend limit',
                      trailing: _TrailingText(
                        _spendLimit != null
                            ? '\$${_spendLimit!.toStringAsFixed(0)}'
                            : 'Not set',
                      ),
                      onTap: widget.userId != null ? _editSpendLimit : () {},
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                _buildSection(
                  title: 'SYNC',
                  tiles: [
                    _SettingsTile(
                      icon: Icons.sync_rounded,
                      iconColor: const Color(0xFF0369A1),
                      label: 'Sync frequency',
                      trailing: _TrailingText('Every 15 min'),
                      onTap: () {},
                      showArrow: false,
                    ),
                    _SettingsTile(
                      icon: Icons.access_time_rounded,
                      iconColor: const Color(0xFF059669),
                      label: 'Last synced',
                      trailing: _TrailingText(
                        _lastSynced != null
                            ? _formatLastSynced(_lastSynced!)
                            : 'Never',
                      ),
                      onTap: () {},
                      showArrow: false,
                    ),
                    _SettingsTile(
                      icon: Icons.inbox_rounded,
                      iconColor: const Color(0xFFD97706),
                      label: 'Emails per scan',
                      trailing: _TrailingText('100'),
                      onTap: () {},
                      showArrow: false,
                    ),
                    _SyncNowTile(
                      syncing: _syncing,
                      onTap: _syncNow,
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                _buildSection(
                  title: 'PRIVACY',
                  tiles: [
                    _SettingsTile(
                      icon: Icons.shield_rounded,
                      iconColor: const Color(0xFF059669),
                      label: 'Activity Log',
                      onTap: widget.userId != null
                          ? () => Navigator.of(context).push(MaterialPageRoute(
                                builder: (_) =>
                                    AuditLogScreen(userId: widget.userId!),
                              ))
                          : () {},
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                _buildSection(
                  title: 'DEVELOPER',
                  tiles: [
                    _SettingsTile(
                      icon: Icons.biotech_rounded,
                      iconColor: const Color(0xFF7C3AED),
                      label: 'Pipeline Diagnostics',
                      onTap: widget.userId != null
                          ? () => Navigator.of(context).push(MaterialPageRoute(
                                builder: (_) =>
                                    PipelineDebugScreen(userId: widget.userId!),
                              ))
                          : () {},
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                _buildSection(
                  title: 'ABOUT',
                  tiles: [
                    _SettingsTile(
                      icon: Icons.info_rounded,
                      iconColor: const Color(0xFF94A3B8),
                      label: 'Version',
                      trailing: _TrailingText('1.0.0'),
                      onTap: () {},
                      showArrow: false,
                    ),
                  ],
                ),
              ]),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader() {
    return SliverToBoxAdapter(
      child: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            colors: [Color(0xFF0F172A), Color(0xFF1E3A8A), Color(0xFF1D4ED8)],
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
                width: 180,
                height: 180,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white.withValues(alpha: 0.05),
                ),
              ),
            ),
            Positioned(
              bottom: -20,
              left: -20,
              child: Container(
                width: 100,
                height: 100,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white.withValues(alpha: 0.04),
                ),
              ),
            ),
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 20, 24, 32),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'SETTINGS',
                      style: GoogleFonts.spaceGrotesk(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: Colors.white.withValues(alpha: 0.5),
                        letterSpacing: 1.5,
                      ),
                    ),
                    const SizedBox(height: 20),
                    Row(
                      children: [
                        Container(
                          width: 60,
                          height: 60,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.12),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.2),
                              width: 1.5,
                            ),
                          ),
                          child: const Icon(
                            Icons.person_rounded,
                            color: Colors.white,
                            size: 30,
                          ),
                        ),
                        const SizedBox(width: 16),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'My Account',
                              style: GoogleFonts.spaceGrotesk(
                                fontSize: 20,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              widget.userId != null &&
                                      widget.userId!.length > 12
                                  ? '${widget.userId!.substring(0, 12)}...'
                                  : (widget.userId ?? 'Not signed in'),
                              style: GoogleFonts.spaceGrotesk(
                                fontSize: 12,
                                color: Colors.white.withValues(alpha: 0.55),
                              ),
                            ),
                          ],
                        ),
                        const Spacer(),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(
                            color: const Color(0xFF059669).withValues(alpha: 0.2),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color:
                                  const Color(0xFF059669).withValues(alpha: 0.4),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 6,
                                height: 6,
                                decoration: const BoxDecoration(
                                  color: Color(0xFF34D399),
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 5),
                              Text(
                                'Auto sync on',
                                style: GoogleFonts.inter(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                  color: const Color(0xFF34D399),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSection({
    required String title,
    required List<Widget> tiles,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 8),
          child: Text(
            title,
            style: GoogleFonts.spaceGrotesk(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: const Color(0xFF94A3B8),
              letterSpacing: 1.2,
            ),
          ),
        ),
        Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.04),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Column(
            children: [
              for (int i = 0; i < tiles.length; i++) ...[
                tiles[i],
                if (i < tiles.length - 1)
                  const Divider(
                    height: 1,
                    indent: 56,
                    color: Color(0xFFF1F5F9),
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _SyncNowTile extends StatelessWidget {
  const _SyncNowTile({required this.syncing, required this.onTap});

  final bool syncing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      leading: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: const Color(0xFF0369A1).withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(10),
        ),
        child: syncing
            ? const Padding(
                padding: EdgeInsets.all(9),
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Color(0xFF0369A1),
                ),
              )
            : const Icon(Icons.play_arrow_rounded,
                color: Color(0xFF0369A1), size: 19),
      ),
      title: Text(
        syncing ? 'Syncing…' : 'Sync Now',
        style: GoogleFonts.spaceGrotesk(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          color: const Color(0xFF0369A1),
        ),
      ),
      trailing: syncing ? null : const Icon(
        Icons.chevron_right_rounded,
        size: 18,
        color: Color(0xFF94A3B8),
      ),
      onTap: syncing ? null : onTap,
    );
  }
}

class _TrailingText extends StatelessWidget {
  const _TrailingText(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: GoogleFonts.spaceGrotesk(
        fontSize: 13,
        color: const Color(0xFF94A3B8),
        fontWeight: FontWeight.w500,
      ),
    );
  }
}

class _SettingsTile extends StatelessWidget {
  const _SettingsTile({
    required this.icon,
    required this.iconColor,
    required this.label,
    required this.onTap,
    this.trailing,
    this.isDestructive = false,
    this.showArrow = true,
  });

  final IconData icon;
  final Color iconColor;
  final String label;
  final VoidCallback onTap;
  final Widget? trailing;
  final bool isDestructive;
  final bool showArrow;

  @override
  Widget build(BuildContext context) {
    final labelColor =
        isDestructive ? Colors.red.shade600 : const Color(0xFF0F172A);

    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      leading: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: iconColor.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(icon, color: iconColor, size: 19),
      ),
      title: Text(
        label,
        style: GoogleFonts.spaceGrotesk(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          color: labelColor,
        ),
      ),
      trailing: trailing ??
          (showArrow && !isDestructive
              ? const Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: Color(0xFF94A3B8),
                )
              : null),
      onTap: onTap,
    );
  }
}
