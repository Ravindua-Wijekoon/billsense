import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'firebase_options.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:googleapis/gmail/v1.dart' as gmail;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:workmanager/workmanager.dart';

import 'app_keys.dart';
import 'background_sync_task.dart';
import 'email_cleaner.dart';
import 'export_service.dart';
import 'export_summary_screen.dart';
import 'models/subscription.dart';
import 'screens/dashboard_screen.dart';
import 'screens/notifications_screen.dart';
import 'screens/onboarding_screen.dart';
import 'screens/settings_screen.dart';
import 'screens/subscription_detail_screen.dart';
import 'services/audit_log_service.dart';
import 'services/fcm_token_service.dart';
import 'services/firestore_service.dart';
import 'services/notification_banner_service.dart';
import 'services/sync_service.dart';
import 'widgets/pressable.dart';

// ── Firebase note ─────────────────────────────────────────────────────────────
// Run `flutterfire configure` in this directory to generate firebase_options.dart
// and place GoogleService-Info.plist (iOS) / google-services.json (Android)
// into their platform folders before building.
// ─────────────────────────────────────────────────────────────────────────────

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Load runtime config (e.g. EXTRACTION_API_URL). Non-fatal if missing —
  // services fall back to their built-in defaults.
  try {
    await dotenv.load(fileName: '.env');
  } catch (_) {}

  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
  } catch (_) {}

  await Workmanager().initialize(callbackDispatcher);

  final notificationService = NotificationService();
  await notificationService.initialize();
  final gmailService = GmailService(notificationService: notificationService);
  runApp(BillSenseApp(gmailService: gmailService));
}

class BillSenseApp extends StatelessWidget {
  const BillSenseApp({super.key, required this.gmailService});

  final GmailService gmailService;

  @override
  Widget build(BuildContext context) {
    final colorScheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF1D4ED8),
      brightness: Brightness.light,
    );

    return MaterialApp(
      scaffoldMessengerKey: scaffoldMessengerKey,
      title: 'BillSense',
      theme: ThemeData(
        colorScheme: colorScheme,
        scaffoldBackgroundColor: const Color(0xFFF8FAFC),
        useMaterial3: true,
        textTheme: GoogleFonts.spaceGroteskTextTheme(
          Theme.of(context).textTheme,
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: Colors.transparent,
          elevation: 0,
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFF1D4ED8),
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 24),
            textStyle: const TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w600,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(vertical: 15, horizontal: 24),
            side: const BorderSide(color: Color(0xFFCBD5F5), width: 1.2),
            textStyle: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
          ),
        ),
      ),
      home: WelcomeScreen(gmailService: gmailService),
    );
  }
}

class WelcomeScreen extends StatefulWidget {
  const WelcomeScreen({super.key, required this.gmailService});

  final GmailService gmailService;

  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends State<WelcomeScreen> {
  bool _isConnecting = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _attemptSilentSignIn();
  }

  Future<void> _attemptSilentSignIn() async {
    final account = await widget.gmailService.signInSilently();
    if (!mounted || account == null) return;
    _goToInbox();
  }

  Future<void> _handleConnect() async {
    setState(() {
      _isConnecting = true;
      _errorMessage = null;
    });
    final account = await widget.gmailService.signIn();
    if (!mounted) return;
    if (account == null) {
      setState(() {
        _isConnecting = false;
        _errorMessage = 'Sign-in cancelled or Gmail access was not granted.';
      });
      return;
    }
    setState(() {
      _isConnecting = false;
    });
    _goToInbox();
  }

  Future<void> _goToInbox() async {
    final account = widget.gmailService.currentAccount;
    if (account == null) return;
    final uid = FirebaseAuth.instance.currentUser?.uid ?? account.id;

    await AuditLogService.log(
      userId: uid,
      action: AuditAction.signIn,
      metadata: {'email': account.email, 'method': 'google'},
    );

    // Register background sync so new emails are processed even when app is closed.
    await registerBackgroundSync(uid);

    final done = await FirestoreService().hasCompletedOnboarding(uid);
    if (!mounted) return;
    if (!done) {
      final gmailService = widget.gmailService;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (ctx) => OnboardingScreen(
            account: account,
            onCompleted: () {
              Navigator.of(ctx).pushReplacement(
                MaterialPageRoute(
                  builder: (_) => MainShell(
                    key: mainShellKey,
                    account: account,
                    gmailService: gmailService,
                  ),
                ),
              );
            },
          ),
        ),
      );
    } else {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => MainShell(
            key: mainShellKey,
            account: account,
            gmailService: widget.gmailService,
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: Colors.white,
        body: Column(
          children: [
            // ── Hero section (45% of screen height) ─────────────────────────
            Expanded(
              flex: 45,
              child: _HeroSection(),
            ),
            // ── Content section ──────────────────────────────────────────────
            Expanded(
              flex: 55,
              child: _ContentSection(
                isConnecting: _isConnecting,
                errorMessage: _errorMessage,
                onConnect: _handleConnect,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HeroSection extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [Color(0xFF0F172A), Color(0xFF1D4ED8)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Stack(
        children: [
          // Background decorative circles
          Positioned(
            top: -40,
            right: -50,
            child: Container(
              width: 200,
              height: 200,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.05),
                shape: BoxShape.circle,
              ),
            ),
          ),
          Positioned(
            bottom: -60,
            left: -40,
            child: Container(
              width: 180,
              height: 180,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.04),
                shape: BoxShape.circle,
              ),
            ),
          ),
          Positioned(
            top: 30,
            left: 20,
            child: Container(
              width: 80,
              height: 80,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.03),
                shape: BoxShape.circle,
              ),
            ),
          ),
          // Central frosted-glass logo card
          Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 28,
                    vertical: 22,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(28),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.2),
                      width: 1.5,
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.receipt_long_rounded,
                        size: 48,
                        color: Colors.white.withValues(alpha: 0.95),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'BillSense',
                        style: GoogleFonts.spaceGrotesk(
                          fontSize: 26,
                          fontWeight: FontWeight.w800,
                          color: Colors.white.withValues(alpha: 0.95),
                          letterSpacing: -0.5,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          // Floating subscription badge chips
          Positioned(
            top: 32,
            right: 24,
            child: _SubscriptionChip(label: 'Netflix', color: const Color(0xFFE50914)),
          ),
          Positioned(
            bottom: 48,
            left: 20,
            child: _SubscriptionChip(label: 'Spotify', color: const Color(0xFF1DB954)),
          ),
          Positioned(
            bottom: 28,
            right: 28,
            child: _SubscriptionChip(label: 'Adobe', color: const Color(0xFFFF0000)),
          ),
        ],
      ),
    );
  }
}

class _SubscriptionChip extends StatelessWidget {
  const _SubscriptionChip({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Colors.white.withValues(alpha: 0.22), width: 1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: GoogleFonts.spaceGrotesk(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: Colors.white.withValues(alpha: 0.9),
            ),
          ),
        ],
      ),
    );
  }
}

class _ContentSection extends StatelessWidget {
  const _ContentSection({
    required this.isConnecting,
    required this.errorMessage,
    required this.onConnect,
  });

  final bool isConnecting;
  final String? errorMessage;
  final VoidCallback onConnect;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(28, 32, 28, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Never miss a\nbill again.',
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 32,
                  fontWeight: FontWeight.w800,
                  color: const Color(0xFF0F172A),
                  height: 1.15,
                  letterSpacing: -0.5,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'BillSense tracks your subscriptions automatically — renewals, failed payments, forgotten trials.',
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 14,
                  color: const Color(0xFF64748B),
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 28),
              _FeatureRow(
                icon: Icons.shield_rounded,
                label: 'End-to-end encrypted',
                color: const Color(0xFF1D4ED8),
              ),
              const SizedBox(height: 12),
              _FeatureRow(
                icon: Icons.auto_awesome_rounded,
                label: 'AI-powered detection',
                color: const Color(0xFF7C3AED),
              ),
              const SizedBox(height: 12),
              _FeatureRow(
                icon: Icons.notifications_active_rounded,
                label: 'Smart renewal alerts',
                color: const Color(0xFF059669),
              ),
              const SizedBox(height: 32),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: isConnecting ? null : onConnect,
                  child: isConnecting
                      ? const SizedBox(
                          height: 20,
                          width: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.5,
                            color: Colors.white,
                          ),
                        )
                      : Text(
                          'Continue with Google',
                          style: GoogleFonts.spaceGrotesk(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                ),
              ),
              if (errorMessage != null) ...[
                const SizedBox(height: 12),
                Text(
                  errorMessage!,
                  textAlign: TextAlign.center,
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 13,
                    color: Colors.red,
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Center(
                child: Text(
                  'By continuing you agree to our Terms & Privacy Policy',
                  textAlign: TextAlign.center,
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 11,
                    color: const Color(0xFF94A3B8),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FeatureRow extends StatelessWidget {
  const _FeatureRow({
    required this.icon,
    required this.label,
    required this.color,
  });

  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, size: 20, color: color),
        ),
        const SizedBox(width: 12),
        Text(
          label,
          style: GoogleFonts.spaceGrotesk(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: const Color(0xFF0F172A),
          ),
        ),
      ],
    );
  }
}

class EmailListScreen extends StatefulWidget {
  const EmailListScreen({super.key, required this.gmailService});

  final GmailService gmailService;

  @override
  State<EmailListScreen> createState() => _EmailListScreenState();
}

class _EmailListScreenState extends State<EmailListScreen> {
  bool _isLoading = true;
  bool _isRefreshing = false;
  String? _errorMessage;
  List<EmailMessage> _messages = [];
  Timer? _refreshTimer;
  int _loadedCount = 0;
  int _totalCount = 0;

  @override
  void initState() {
    super.initState();
    _loadMessages();
    _refreshTimer = Timer.periodic(
      const Duration(seconds: 60),
      (_) => _refreshMessages(showNotifications: true),
    );
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadMessages() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _loadedCount = 0;
      _totalCount = 0;
    });
    try {
      final messages = await widget.gmailService.fetchLatest(
        onProgress: (loaded, total) {
          if (!mounted) return;
          setState(() {
            _loadedCount = loaded;
            _totalCount = total;
          });
        },
      );
      if (!mounted) return;
      setState(() => _messages = messages);
    } catch (error) {
      if (!mounted) return;
      setState(() => _errorMessage = 'Unable to load emails. ${error.toString()}');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _refreshMessages({required bool showNotifications}) async {
    if (_isRefreshing) return;
    _isRefreshing = true;
    try {
      final messages = await widget.gmailService.refresh(
        showNotifications: showNotifications,
        onProgress: (loaded, total) {
          if (!mounted) return;
          setState(() {
            _loadedCount = loaded;
            _totalCount = total;
          });
        },
      );
      if (!mounted) return;
      setState(() => _messages = messages);
    } catch (error) {
      if (!mounted) return;
      setState(() => _errorMessage = 'Unable to refresh. ${error.toString()}');
    } finally {
      _isRefreshing = false;
    }
  }

  Future<void> _exportDatasets() async {
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final total = _messages.length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Export Dataset'),
        content: Text(
          'This will export $total emails as two dataset versions to your Downloads folder.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Export Both'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    if (mounted) {
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => const AlertDialog(
          content: Row(children: [
            CircularProgressIndicator(),
            SizedBox(width: 20),
            Text('Exporting…'),
          ]),
        ),
      );
    }
    try {
      final result = await ExportService().exportDatasets(
        emails: _messages
            .map((m) => ExportEmail(
                  id: m.id,
                  subject: m.subject,
                  bodyText: m.bodyPlain,
                  fromEmail: m.fromEmail,
                  receivedAt: m.receivedAt,
                ))
            .toList(),
      );
      nav.pop();
      messenger.showSnackBar(SnackBar(
        content: Text('Exported $total emails → A_raw: ${result.fileA} B_public: ${result.fileB}'),
      ));
      nav.push(MaterialPageRoute(builder: (_) => ExportSummaryScreen(result: result)));
    } catch (error) {
      nav.pop();
      messenger.showSnackBar(SnackBar(content: Text('Export failed: ${error.toString()}')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF1F5F9),
      body: CustomScrollView(
        slivers: [
          _buildHeader(),
          if (_isLoading)
            SliverFillRemaining(child: _buildLoader())
          else if (_errorMessage != null)
            SliverFillRemaining(child: _buildError())
          else
            _buildList(),
        ],
      ),
    );
  }

  Widget _buildHeader() {
    return SliverToBoxAdapter(
      child: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            colors: [Color(0xFF0F172A), Color(0xFF065F46), Color(0xFF059669)],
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
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Inbox',
                                style: GoogleFonts.inter(
                                  fontSize: 26,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                  letterSpacing: -0.5,
                                ),
                              ),
                              Text(
                                '${_messages.length} subscription emails',
                                style: GoogleFonts.inter(
                                  fontSize: 13,
                                  color: Colors.white.withValues(alpha: 0.65),
                                ),
                              ),
                            ],
                          ),
                        ),
                        _HeaderButton(
                          icon: Icons.download_rounded,
                          onTap: _exportDatasets,
                          tooltip: 'Export dataset',
                        ),
                        const SizedBox(width: 8),
                        _HeaderButton(
                          icon: Icons.refresh_rounded,
                          onTap: () => _refreshMessages(showNotifications: true),
                          tooltip: 'Refresh',
                        ),
                      ],
                    ),
                    if (!_isLoading && _messages.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                              color: Colors.white.withValues(alpha: 0.15)),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.mark_email_read_rounded,
                                color: const Color(0xFF34D399), size: 18),
                            const SizedBox(width: 8),
                            Text(
                              'Scanned from Gmail · Read-only access',
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                color: Colors.white.withValues(alpha: 0.75),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLoader() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: const Color(0xFF059669).withValues(alpha: 0.1),
              shape: BoxShape.circle,
            ),
            child: const CircularProgressIndicator(
              color: Color(0xFF059669),
              strokeWidth: 3,
            ),
          ),
          const SizedBox(height: 20),
          Text(
            _totalCount > 0
                ? 'Loading $_loadedCount / $_totalCount emails…'
                : 'Fetching inbox…',
            style: GoogleFonts.inter(
              fontSize: 14,
              color: const Color(0xFF64748B),
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildError() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline_rounded,
                size: 52, color: Color(0xFFDC2626)),
            const SizedBox(height: 12),
            Text(
              _errorMessage ?? '',
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(
                  fontSize: 13, color: const Color(0xFF64748B)),
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: _loadMessages,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildList() {
    if (_messages.isEmpty) {
      return SliverFillRemaining(
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.inbox_rounded,
                  size: 56, color: Color(0xFFCBD5E1)),
              const SizedBox(height: 12),
              Text(
                'No emails found',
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

    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 120),
      sliver: SliverList(
        delegate: SliverChildBuilderDelegate(
          (context, i) => _EmailCard(
            message: _messages[i],
            onTap: () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => EmailDetailScreen(message: _messages[i]),
            )),
          ),
          childCount: _messages.length,
        ),
      ),
    );
  }
}

class _HeaderButton extends StatelessWidget {
  const _HeaderButton(
      {required this.icon, required this.onTap, required this.tooltip});

  final IconData icon;
  final VoidCallback onTap;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Pressable(
        onTap: onTap,
        child: Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(10),
            border:
                Border.all(color: Colors.white.withValues(alpha: 0.15)),
          ),
          child: Icon(icon, color: Colors.white, size: 18),
        ),
      ),
    );
  }
}

class _EmailCard extends StatelessWidget {
  const _EmailCard({required this.message, required this.onTap});

  final EmailMessage message;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final initials = message.fromName.isNotEmpty
        ? message.fromName[0].toUpperCase()
        : '?';
    final avatarColor = _avatarColor(message.fromEmail);

    return Pressable(
      onTap: onTap,
      child: Container(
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
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      avatarColor,
                      avatarColor.withValues(alpha: 0.7)
                    ],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Center(
                  child: Text(
                    initials,
                    style: GoogleFonts.inter(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            message.fromName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: const Color(0xFF0F172A),
                            ),
                          ),
                        ),
                        Text(
                          _formatRelativeTime(message.receivedAt),
                          style: GoogleFonts.inter(
                            fontSize: 11,
                            color: const Color(0xFF94A3B8),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      message.subject,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: const Color(0xFF334155),
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      message.snippet,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        color: const Color(0xFF94A3B8),
                        height: 1.4,
                      ),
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

  Color _avatarColor(String seed) {
    const colors = [
      Color(0xFF3B82F6),
      Color(0xFF8B5CF6),
      Color(0xFF06B6D4),
      Color(0xFFEF4444),
      Color(0xFFF59E0B),
      Color(0xFF10B981),
      Color(0xFFEC4899),
      Color(0xFF6366F1),
    ];
    return colors[seed.hashCode.abs() % colors.length];
  }

  String _formatRelativeTime(DateTime dt) {
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes < 60) return '${diff.inMinutes}m';
    if (diff.inHours < 24) return '${diff.inHours}h';
    if (diff.inDays < 7) return '${diff.inDays}d';
    return '${dt.day}/${dt.month}';
  }
}

class EmailDetailScreen extends StatefulWidget {
  const EmailDetailScreen({super.key, required this.message});

  final EmailMessage message;

  @override
  State<EmailDetailScreen> createState() => _EmailDetailScreenState();
}

class _EmailDetailScreenState extends State<EmailDetailScreen> {
  bool _showDeveloper = false;

  @override
  Widget build(BuildContext context) {
    final msg = widget.message;
    final modelInput = buildModelInput(msg);
    final initials =
        msg.fromName.isNotEmpty ? msg.fromName[0].toUpperCase() : '?';
    const avatarColor = Color(0xFF059669);

    return Scaffold(
      backgroundColor: const Color(0xFFF1F5F9),
      body: CustomScrollView(
        slivers: [
          // ── Header ────────────────────────────────────────────────────────
          SliverToBoxAdapter(
            child: Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    Color(0xFF0F172A),
                    Color(0xFF065F46),
                    Color(0xFF059669)
                  ],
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
                      Pressable(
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
                        child: Text(
                          'Email',
                          style: GoogleFonts.inter(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                      ),
                      Pressable(
                        onTap: () async {
                          await Clipboard.setData(
                              ClipboardData(text: modelInput));
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                                content: Text('Model input copied to clipboard')),
                          );
                        },
                        child: Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(Icons.copy_rounded,
                              color: Colors.white, size: 16),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),

          // ── Content ───────────────────────────────────────────────────────
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 120),
            sliver: SliverList(
              delegate: SliverChildListDelegate([
                // Subject card
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(18),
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
                  child: Text(
                    msg.subject,
                    style: GoogleFonts.inter(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: const Color(0xFF0F172A),
                      height: 1.3,
                    ),
                  ),
                ),
                const SizedBox(height: 10),

                // Sender card
                Container(
                  padding: const EdgeInsets.all(14),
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
                  child: Row(
                    children: [
                      Container(
                        width: 46,
                        height: 46,
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [
                              avatarColor,
                              avatarColor.withValues(alpha: 0.7)
                            ],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                          borderRadius: BorderRadius.circular(13),
                        ),
                        child: Center(
                          child: Text(
                            initials,
                            style: GoogleFonts.inter(
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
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
                              msg.fromName,
                              style: GoogleFonts.inter(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: const Color(0xFF0F172A),
                              ),
                            ),
                            Text(
                              msg.fromEmail,
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                color: const Color(0xFF64748B),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            _formatDate(msg.receivedAt),
                            style: GoogleFonts.inter(
                              fontSize: 11,
                              color: const Color(0xFF94A3B8),
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          Text(
                            formatTime(msg.receivedAt),
                            style: GoogleFonts.inter(
                              fontSize: 11,
                              color: const Color(0xFF94A3B8),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),

                // Body card
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(18),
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
                  child: SelectableText(
                    msg.bodyPlain.trim().isEmpty
                        ? '(No plain text content)'
                        : msg.bodyPlain.trim(),
                    style: GoogleFonts.inter(
                      fontSize: 14,
                      color: const Color(0xFF334155),
                      height: 1.6,
                    ),
                  ),
                ),
                const SizedBox(height: 16),

                // Developer section (collapsible)
                Pressable(
                  onTap: () =>
                      setState(() => _showDeveloper = !_showDeveloper),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 12),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            color: const Color(0xFF7C3AED).withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Icon(Icons.code_rounded,
                              size: 17, color: Color(0xFF7C3AED)),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            'Developer · Model input',
                            style: GoogleFonts.inter(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: const Color(0xFF334155),
                            ),
                          ),
                        ),
                        Icon(
                          _showDeveloper
                              ? Icons.expand_less_rounded
                              : Icons.expand_more_rounded,
                          color: const Color(0xFF94A3B8),
                        ),
                      ],
                    ),
                  ),
                ),

                if (_showDeveloper) ...[
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0F172A),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: SelectableText(
                      modelInput,
                      style: GoogleFonts.sourceCodePro(
                        fontSize: 12,
                        color: const Color(0xFF34D399),
                        height: 1.5,
                      ),
                    ),
                  ),
                ],
              ]),
            ),
          ),
        ],
      ),
    );
  }

  String _formatDate(DateTime dt) {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
    ];
    return '${dt.day} ${months[dt.month - 1]} ${dt.year}';
  }
}

class GmailService {
  GmailService({required NotificationService notificationService})
      : _notificationService = notificationService;

  static const List<String> _gmailScopes = [
    gmail.GmailApi.gmailReadonlyScope,
  ];

  final GoogleSignIn _googleSignIn = GoogleSignIn(
    scopes: _gmailScopes,
    serverClientId: '933138532033-3bte4hungmig8s165jik6dckm7jfbf28.apps.googleusercontent.com',
  );
  final NotificationService _notificationService;
  GoogleSignInAccount? _account;

  GoogleSignInAccount? get currentAccount => _account;

  Future<GoogleSignInAccount?> signInSilently() async {
    _account = await _ensureAccount(interactive: false);
    return _account;
  }

  Future<GoogleSignInAccount?> signIn() async {
    _account = await _ensureAccount(interactive: true);
    return _account;
  }

  Future<void> signOut() async {
    _account = null;
    await _googleSignIn.signOut();
  }

  Future<GoogleSignInAccount?> _ensureAccount({
    required bool interactive,
  }) async {
    final account = _account ??
        (interactive
            ? await _googleSignIn.signIn()
            : await _googleSignIn.signInSilently());
    if (account == null) return null;

    // Request required scopes explicitly to avoid platform-specific crashes.
    final granted = await _googleSignIn.requestScopes(_gmailScopes);
    if (!granted) {
      return null;
    }

    // Sign into Firebase Auth so Firestore rules see request.auth.
    try {
      final auth = await account.authentication;
      if (auth.idToken != null) {
        final credential = GoogleAuthProvider.credential(
          idToken: auth.idToken,
          accessToken: auth.accessToken,
        );
        await FirebaseAuth.instance.signInWithCredential(credential);
      }
    } catch (_) {
      // Firebase Auth sign-in is best-effort; Gmail access still works.
    }

    _account = account;
    return account;
  }

  Future<List<EmailMessage>> fetchLatest({
    void Function(int loaded, int total)? onProgress,
  }) async {
    final account = await _ensureAccount(interactive: false);
    if (account == null) {
      throw StateError(
        'Gmail permission required. Please sign out and reconnect.',
      );
    }

    final headers = await account.authHeaders;
    final authClient = GoogleAuthClient(headers);
    final gmailApi = gmail.GmailApi(authClient);

    try {
      // Collect up to 500 most-recent message IDs.
      const maxEmails = 500;
      final messageIds = <String>[];
      String? pageToken;
      do {
        final remaining = maxEmails - messageIds.length;
        final response = await gmailApi.users.messages.list(
          'me',
          maxResults: remaining.clamp(1, 100),
          labelIds: ['INBOX'],
          pageToken: pageToken,
        );
        for (final ref in response.messages ?? []) {
          if (ref.id != null) messageIds.add(ref.id!);
        }
        pageToken = response.nextPageToken;
      } while (pageToken != null &&
          pageToken.isNotEmpty &&
          messageIds.length < maxEmails);

      // Fetch message details concurrently in batches of 10.
      const chunkSize = 10;
      final messages = <EmailMessage>[];
      for (int i = 0; i < messageIds.length; i += chunkSize) {
        final chunk = messageIds.sublist(
          i,
          min(i + chunkSize, messageIds.length),
        );
        final results = await Future.wait(
          chunk.map(
            (id) => gmailApi.users.messages.get('me', id, format: 'full'),
          ),
        );
        for (final msg in results) {
          messages.add(EmailMessage.fromGmail(msg));
        }
        onProgress?.call(messages.length, messageIds.length);
      }

      final uid = FirebaseAuth.instance.currentUser?.uid ?? account.id;
      await AuditLogService.log(
        userId: uid,
        action: AuditAction.gmailEmailsFetched,
        metadata: {
          'email_count': messages.length,
          'scope': 'gmail.readonly',
          'label': 'INBOX',
        },
      );

      return messages;
    } finally {
      authClient.close();
    }
  }

  Future<List<EmailMessage>> refresh({
    required bool showNotifications,
    void Function(int loaded, int total)? onProgress,
  }) async {
    final messages = await fetchLatest(onProgress: onProgress);
    if (showNotifications) {
      await _notificationService.notifyNewMessages(messages);
    }
    return messages;
  }
}

class GoogleAuthClient extends http.BaseClient {
  GoogleAuthClient(this._headers) : _client = http.Client();

  final Map<String, String> _headers;
  final http.Client _client;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    request.headers.addAll(_headers);
    return _client.send(request);
  }

  @override
  void close() {
    _client.close();
  }
}

class NotificationService {
  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  Future<void> initialize() async {
    const settings = InitializationSettings(
      iOS: DarwinInitializationSettings(
        requestAlertPermission: true,
        requestBadgePermission: true,
        requestSoundPermission: true,
      ),
    );
    await _plugin.initialize(settings);
  }

  Future<void> notifyNewMessages(List<EmailMessage> messages) async {
    final prefs = await SharedPreferences.getInstance();
    final seenIds = prefs.getStringList('seen_message_ids') ?? [];
    final seenSet = seenIds.toSet();

    final newMessages = messages.where((m) => !seenSet.contains(m.id)).toList();

    for (final message in newMessages) {
      await _plugin.show(
        message.id.hashCode,
        'New email: ${message.subject}',
        'From: ${message.fromName}',
        const NotificationDetails(
          iOS: DarwinNotificationDetails(),
        ),
      );
    }

    await prefs.setStringList(
      'seen_message_ids',
      messages.map((m) => m.id).toList(),
    );
  }
}

class EmailMessage {
  EmailMessage({
    required this.id,
    required this.subject,
    required this.fromName,
    required this.fromEmail,
    required this.snippet,
    required this.receivedAt,
    required this.bodyPlain,
    required this.rawJson,
  });

  final String id;
  final String subject;
  final String fromName;
  final String fromEmail;
  final String snippet;
  final DateTime receivedAt;
  final String bodyPlain;
  final Map<String, dynamic> rawJson;

  factory EmailMessage.fromGmail(gmail.Message message) {
    final headers = message.payload?.headers ?? [];
    final subject = _headerValue(headers, 'Subject') ?? '(No subject)';
    final fromHeader = _headerValue(headers, 'From') ?? '';
    final parsedFrom = parseFromHeader(fromHeader);
    final receivedAt = parseMessageDate(message, headers);
    final rawBody = extractPlainText(message.payload) ??
        '(No plain text body found in this message.)';
    final bodyPlain = stripForwardingHeader(rawBody);

    return EmailMessage(
      id: message.id ?? '',
      subject: subject,
      fromName: parsedFrom.name,
      fromEmail: parsedFrom.email,
      snippet: message.snippet ?? '',
      receivedAt: receivedAt,
      bodyPlain: bodyPlain,
      rawJson: message.toJson(),
    );
  }
}

String? _headerValue(List<gmail.MessagePartHeader> headers, String name) {
  for (final header in headers) {
    if ((header.name ?? '').toLowerCase() == name.toLowerCase()) {
      return header.value;
    }
  }
  return null;
}

ParsedFrom parseFromHeader(String header) {
  final emailMatch = RegExp(r'<([^>]+)>').firstMatch(header);
  final email = emailMatch?.group(1) ?? header;
  final name = header.replaceAll(RegExp(r'<[^>]+>'), '').trim();

  return ParsedFrom(
    name: name.isEmpty ? email : name,
    email: email,
  );
}

class ParsedFrom {
  const ParsedFrom({required this.name, required this.email});

  final String name;
  final String email;
}

DateTime parseMessageDate(
  gmail.Message message,
  List<gmail.MessagePartHeader> headers,
) {
  final internalDate = message.internalDate;
  if (internalDate != null) {
    final millis = int.tryParse(internalDate);
    if (millis != null) {
      return DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true).toLocal();
    }
  }

  final dateHeader = _headerValue(headers, 'Date');
  if (dateHeader != null) {
    try {
      return HttpDate.parse(dateHeader).toLocal();
    } catch (_) {}
  }

  return DateTime.now();
}

String? extractPlainText(gmail.MessagePart? part) {
  if (part == null) return null;

  if (part.mimeType == 'text/plain') {
    final data = part.body?.data;
    if (data != null) {
      return decodeBase64Url(data);
    }
  }

  final parts = part.parts ?? [];
  for (final subPart in parts) {
    final extracted = extractPlainText(subPart);
    if (extracted != null && extracted.trim().isNotEmpty) {
      return extracted;
    }
  }

  final fallbackData = part.body?.data;
  if (fallbackData != null) {
    return decodeBase64Url(fallbackData);
  }

  return null;
}

String decodeBase64Url(String data) {
  final normalized = base64Url.normalize(data);
  return utf8.decode(base64Url.decode(normalized));
}

String formatTime(DateTime dateTime) {
  final hour = dateTime.hour.toString().padLeft(2, '0');
  final minute = dateTime.minute.toString().padLeft(2, '0');
  return '$hour:$minute';
}

String formatDate(DateTime dateTime) {
  final year = dateTime.year.toString().padLeft(4, '0');
  final month = dateTime.month.toString().padLeft(2, '0');
  final day = dateTime.day.toString().padLeft(2, '0');
  return '$year-$month-$day';
}

String formatDateTime(DateTime dateTime) {
  return '${formatDate(dateTime)} ${formatTime(dateTime)}';
}

/// Exact text the extraction model receives for this email: subject prepended
/// to the preprocessed body. The sync pipeline runs PII sanitization on top of
/// this same string before sending it to the extractor.
String buildModelInput(EmailMessage message) {
  return 'SUBJECT: ${message.subject}\n${preprocessEmailBody(message.bodyPlain)}';
}

// ── Main shell — bottom nav wrapping Dashboard | Inbox | Settings ─────────────

class MainShell extends StatefulWidget {
  const MainShell({
    super.key,
    required this.account,
    required this.gmailService,
  });

  final GoogleSignInAccount account;
  final GmailService gmailService;

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int _selectedIndex = 0;
  final _syncService = SyncService();
  Timer? _autoSyncTimer;
  late final AppLifecycleListener _lifecycleListener;
  bool _syncing = false;
  StreamSubscription<String>? _fcmRefreshSub;

  static const _autoSyncInterval = Duration(minutes: 15);

  String get _userId =>
      FirebaseAuth.instance.currentUser?.uid ?? widget.account.id;

  /// Public — called via app_keys.onSwitchTab by NotificationBannerService
  /// and notification cards to switch the bottom-nav tab without importing main.dart.
  void switchToTab(int index) => setState(() => _selectedIndex = index);

  @override
  void initState() {
    super.initState();

    // Register navigation callbacks so services can drive tab switches and
    // route pushes without creating a circular import back to main.dart.
    onSwitchTab = switchToTab;
    onPushSubscriptionDetail = _pushSubscriptionDetail;

    // Register FCM token and listen for refreshes.
    FcmTokenService.registerToken(_userId);
    _fcmRefreshSub = FcmTokenService.listenForTokenRefresh(_userId);

    // Start the in-app banner service.
    NotificationBannerService.startListening(userId: _userId);

    _lifecycleListener = AppLifecycleListener(
      onResume: _onAppResume,
    );
    _autoSyncTimer = Timer.periodic(_autoSyncInterval, (_) => _runSilentSync());
    // Run once shortly after launch so the first open also catches new emails.
    Future.delayed(const Duration(seconds: 10), _runSilentSync);
  }

  @override
  void dispose() {
    // Clear navigation callbacks so they don't reference a disposed state.
    onSwitchTab = null;
    onPushSubscriptionDetail = null;

    _fcmRefreshSub?.cancel();
    NotificationBannerService.stopListening();
    _autoSyncTimer?.cancel();
    _lifecycleListener.dispose();
    super.dispose();
  }

  /// Fetches the subscription doc by ID and pushes SubscriptionDetailScreen.
  /// Called via app_keys.onPushSubscriptionDetail for subscription:{docId} deep links.
  Future<void> _pushSubscriptionDetail(String docId) async {
    if (!mounted) return;
    try {
      final doc = await FirebaseFirestore.instance
          .collection('subscriptions')
          .doc(docId)
          .get();
      if (!doc.exists || !mounted) return;
      final subscription = Subscription.fromFirestore(doc);
      if (!mounted) return;
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => SubscriptionDetailScreen(
            subscription: subscription,
            userId: _userId,
          ),
        ),
      );
    } catch (_) {
      // If the doc can't be loaded, fall back to the Alerts tab.
      switchToTab(2);
    }
  }

  void _onAppResume() => _runSilentSync();

  Future<void> _runSilentSync() async {
    if (_syncing) return;
    _syncing = true;
    try {
      final result = await _syncService.silentSync(
        account: widget.account,
        userId: _userId,
      );
      if (result.subscriptionsFound > 0 && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${result.subscriptionsFound} new subscription${result.subscriptionsFound == 1 ? '' : 's'} detected',
            ),
            behavior: SnackBarBehavior.floating,
            backgroundColor: const Color(0xFF059669),
            duration: const Duration(seconds: 3),
          ),
        );
      }
    } finally {
      _syncing = false;
    }
  }

  Future<void> _signOut() async {
    await AuditLogService.log(
      userId: _userId,
      action: AuditAction.signOut,
      metadata: {'email': widget.account.email},
    );
    await Future.wait([
      widget.gmailService.signOut(),
      FirebaseAuth.instance.signOut(),
      cancelBackgroundSync(),
      FcmTokenService.clearToken(_userId),
    ]);
    if (!mounted) { return; }
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(
        builder: (_) => WelcomeScreen(gmailService: widget.gmailService),
      ),
      (_) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      DashboardScreen(account: widget.account, userId: _userId, onSyncNow: _runSilentSync),
      EmailListScreen(gmailService: widget.gmailService),
      NotificationsScreen(userId: _userId),
      SettingsScreen(onSignOut: _signOut, userId: _userId, onSyncNow: _runSilentSync),
    ];

    return Scaffold(
      backgroundColor: const Color(0xFFF1F5F9),
      body: IndexedStack(index: _selectedIndex, children: pages),
      extendBody: true,
      bottomNavigationBar: _FloatingNavBar(
        selectedIndex: _selectedIndex,
        userId: _userId,
        onTap: (i) => setState(() => _selectedIndex = i),
      ),
    );
  }
}

class _FloatingNavBar extends StatelessWidget {
  const _FloatingNavBar({
    required this.selectedIndex,
    required this.userId,
    required this.onTap,
  });

  final int selectedIndex;
  final String userId;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
        child: Container(
          height: 64,
          decoration: BoxDecoration(
            color: const Color(0xFF0F172A),
            borderRadius: BorderRadius.circular(32),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF0F172A).withValues(alpha: 0.35),
                blurRadius: 24,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Row(
            children: [
              _NavItem(
                icon: Icons.grid_view_rounded,
                label: 'Dashboard',
                isSelected: selectedIndex == 0,
                onTap: () => onTap(0),
                activeColor: const Color(0xFF60A5FA),
              ),
              _NavItem(
                icon: Icons.mail_rounded,
                label: 'Inbox',
                isSelected: selectedIndex == 1,
                onTap: () => onTap(1),
                activeColor: const Color(0xFF34D399),
              ),
              _NavItemBadge(
                icon: Icons.notifications_rounded,
                label: 'Alerts',
                isSelected: selectedIndex == 2,
                onTap: () => onTap(2),
                activeColor: const Color(0xFFFBBF24),
                userId: userId,
              ),
              _NavItem(
                icon: Icons.person_rounded,
                label: 'Profile',
                isSelected: selectedIndex == 3,
                onTap: () => onTap(3),
                activeColor: const Color(0xFFC084FC),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.icon,
    required this.label,
    required this.isSelected,
    required this.onTap,
    required this.activeColor,
  });

  final IconData icon;
  final String label;
  final bool isSelected;
  final VoidCallback onTap;
  final Color activeColor;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Pressable(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeInOut,
          margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
          decoration: isSelected
              ? BoxDecoration(
                  color: activeColor.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(20),
                )
              : null,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 22,
                color: isSelected
                    ? activeColor
                    : Colors.white.withValues(alpha: 0.4),
              ),
              const SizedBox(height: 2),
              AnimatedDefaultTextStyle(
                duration: const Duration(milliseconds: 200),
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 10,
                  fontWeight:
                      isSelected ? FontWeight.w700 : FontWeight.w500,
                  color: isSelected
                      ? activeColor
                      : Colors.white.withValues(alpha: 0.4),
                ),
                child: Text(label),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NavItemBadge extends StatelessWidget {
  const _NavItemBadge({
    required this.icon,
    required this.label,
    required this.isSelected,
    required this.onTap,
    required this.activeColor,
    required this.userId,
  });

  final IconData icon;
  final String label;
  final bool isSelected;
  final VoidCallback onTap;
  final Color activeColor;
  final String userId;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Pressable(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeInOut,
          margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
          decoration: isSelected
              ? BoxDecoration(
                  color: activeColor.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(20),
                )
              : null,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              NotificationBadge(
                userId: userId,
                child: Icon(
                  icon,
                  size: 22,
                  color: isSelected
                      ? activeColor
                      : Colors.white.withValues(alpha: 0.4),
                ),
              ),
              const SizedBox(height: 2),
              AnimatedDefaultTextStyle(
                duration: const Duration(milliseconds: 200),
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 10,
                  fontWeight:
                      isSelected ? FontWeight.w700 : FontWeight.w500,
                  color: isSelected
                      ? activeColor
                      : Colors.white.withValues(alpha: 0.4),
                ),
                child: Text(label),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
