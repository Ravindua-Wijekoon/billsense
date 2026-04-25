import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:googleapis/gmail/v1.dart' as gmail;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'email_cleaner.dart';
import 'export_service.dart';
import 'export_summary_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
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
      home: LandingScreen(gmailService: gmailService),
    );
  }
}

class LandingScreen extends StatelessWidget {
  const LandingScreen({super.key, required this.gmailService});

  final GmailService gmailService;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        children: [
          Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                colors: [Color(0xFFF8FAFF), Color(0xFFFDF2F8)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
            ),
          ),
          Positioned(
            top: -120,
            right: -80,
            child: Container(
              width: 240,
              height: 240,
              decoration: BoxDecoration(
                color: const Color(0xFFBFDBFE).withOpacity(0.35),
                shape: BoxShape.circle,
              ),
            ),
          ),
          Positioned(
            bottom: -140,
            left: -70,
            child: Container(
              width: 280,
              height: 280,
              decoration: BoxDecoration(
                color: const Color(0xFFFBCFE8).withOpacity(0.4),
                shape: BoxShape.circle,
              ),
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: Text(
                      'Gmail Intelligence Studio',
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: const Color(0xFF1E3A8A),
                          ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'BillSense',
                    style: Theme.of(context).textTheme.headlineLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Turn billing emails into clean, structured signals for model training.',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          color: Colors.black54,
                        ),
                  ),
                  const SizedBox(height: 28),
                  Expanded(
                    child: ListView(
                      children: const [
                        FeatureCard(
                          title: 'Faster dataset building',
                          description:
                              'Inspect raw Gmail payloads and extract model-ready text in seconds.',
                        ),
                        FeatureCard(
                          title: 'Private by design',
                          description:
                              'Use read-only scope and keep secrets out of version control.',
                        ),
                        FeatureCard(
                          title: 'Model input templates',
                          description:
                              'Copy a consistent format for classification and extraction.',
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: () {
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (context) =>
                                SignInScreen(gmailService: gmailService),
                          ),
                        );
                      },
                      child: const Text('Sign in with Gmail'),
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton(
                      onPressed: () {
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (context) =>
                                SignUpScreen(gmailService: gmailService),
                          ),
                        );
                      },
                      child: const Text('Create account'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class FeatureCard extends StatelessWidget {
  const FeatureCard({super.key, required this.title, required this.description});

  final String title;
  final String description;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.92),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x14000000),
            blurRadius: 12,
            offset: Offset(0, 6),
          )
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
          ),
          const SizedBox(height: 8),
          Text(
            description,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: Colors.black54,
                ),
          ),
        ],
      ),
    );
  }
}

class SignInScreen extends StatefulWidget {
  const SignInScreen({super.key, required this.gmailService});

  final GmailService gmailService;

  @override
  State<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends State<SignInScreen> {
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
        _errorMessage =
            'Sign-in was cancelled or Gmail access was not granted.';
      });
      return;
    }

    setState(() {
      _isConnecting = false;
    });

    _goToInbox();
  }

  void _goToInbox() {
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (context) => EmailListScreen(
          gmailService: widget.gmailService,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final buttonText = _isConnecting ? 'Connecting...' : 'Connect with Gmail';

    return Scaffold(
      appBar: AppBar(),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Welcome back',
                style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
              ),
              const SizedBox(height: 8),
              Text(
                'Sign in to sync your Gmail inbox and inspect billing emails.',
                style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                      color: Colors.black54,
                    ),
              ),
              const SizedBox(height: 32),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Google Sign-In',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Read-only access. You stay in control.',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: Colors.black54,
                          ),
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed: _isConnecting ? null : _handleConnect,
                        child: Text(buttonText),
                      ),
                    ),
                  ],
                ),
              ),
              if (_errorMessage != null) ...[
                const SizedBox(height: 16),
                Text(
                  _errorMessage ?? '',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.redAccent),
                ),
              ],
              const Spacer(),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: () {
                    Navigator.of(context).pushReplacement(
                      MaterialPageRoute(
                        builder: (context) =>
                            SignUpScreen(gmailService: widget.gmailService),
                      ),
                    );
                  },
                  child: const Text('Need an account? Create one.'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class SignUpScreen extends StatelessWidget {
  const SignUpScreen({super.key, required this.gmailService});

  final GmailService gmailService;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Create your workspace',
                style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
              ),
              const SizedBox(height: 12),
              Text(
                'Use Gmail to pull read-only billing data and build datasets faster.',
                style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                      color: Colors.black54,
                    ),
              ),
              const SizedBox(height: 24),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'What you get',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                    const SizedBox(height: 12),
                    const BenefitRow(text: 'Inspect raw Gmail JSON payloads'),
                    const BenefitRow(text: 'Copy model-ready input templates'),
                    const BenefitRow(text: 'Track new emails every minute'),
                  ],
                ),
              ),
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () {
                    Navigator.of(context).pushReplacement(
                      MaterialPageRoute(
                        builder: (context) =>
                            SignInScreen(gmailService: gmailService),
                      ),
                    );
                  },
                  child: const Text('Continue with Gmail'),
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: () {
                    Navigator.of(context).pushReplacement(
                      MaterialPageRoute(
                        builder: (context) =>
                            SignInScreen(gmailService: gmailService),
                      ),
                    );
                  },
                  child: const Text('Already have an account? Sign in'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class BenefitRow extends StatelessWidget {
  const BenefitRow({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            margin: const EdgeInsets.only(right: 12),
            decoration: BoxDecoration(
              color: const Color(0xFF1D4ED8),
              borderRadius: BorderRadius.circular(999),
            ),
          ),
          Expanded(
            child: Text(
              text,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
        ],
      ),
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
      setState(() {
        _messages = messages;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Unable to load emails. ${error.toString()}';
      });
    } finally {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
      });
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
      setState(() {
        _messages = messages;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Unable to refresh emails. ${error.toString()}';
      });
    } finally {
      _isRefreshing = false;
    }
  }

  Future<void> _signOut() async {
    await widget.gmailService.signOut();
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(
        builder: (context) => LandingScreen(gmailService: widget.gmailService),
      ),
      (_) => false,
    );
  }

  Future<void> _exportDatasets() async {
    // Capture before any await to avoid BuildContext-across-async-gap lint.
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);

    // Confirm export intent before writing dataset files.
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

    // Show a non-dismissible progress dialog while writing large datasets.
    if (mounted) {
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => const AlertDialog(
          content: Row(
            children: [
              CircularProgressIndicator(),
              SizedBox(width: 20),
              Text('Exporting…'),
            ],
          ),
        ),
      );
    }

    try {
      final exportService = ExportService();
      final result = await exportService.exportDatasets(
        emails: _messages
            .map(
              (message) => ExportEmail(
                id: message.id,
                subject: message.subject,
                bodyText: message.bodyPlain,
                fromEmail: message.fromEmail,
                receivedAt: message.receivedAt,
              ),
            )
            .toList(),
      );

      nav.pop(); // dismiss progress dialog
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            'Exported $total emails → A_raw: ${result.fileA} B_public: ${result.fileB}',
          ),
        ),
      );
      nav.push(
        MaterialPageRoute(
          builder: (context) => ExportSummaryScreen(result: result),
        ),
      );
    } catch (error) {
      nav.pop(); // dismiss progress dialog
      messenger.showSnackBar(
        SnackBar(content: Text('Export failed: ${error.toString()}')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Inbox'),
        actions: [
          IconButton(
            tooltip: 'Export dataset',
            onPressed: _exportDatasets,
            icon: const Icon(Icons.download_rounded),
          ),
          IconButton(
            tooltip: 'Sign out',
            onPressed: _signOut,
            icon: const Icon(Icons.logout),
          ),
        ],
      ),
      body: _isLoading
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const CircularProgressIndicator(),
                  const SizedBox(height: 16),
                  Text(
                    _totalCount > 0
                        ? 'Loading $_loadedCount / $_totalCount emails…'
                        : 'Fetching email list…',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ],
              ),
            )
          : RefreshIndicator(
              onRefresh: () => _refreshMessages(showNotifications: true),
              child: ListView.separated(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.symmetric(vertical: 8),
                itemCount: _messages.length + 1,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (context, index) {
                  if (index == 0 && _errorMessage != null) {
                    return Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        _errorMessage ?? '',
                        style: const TextStyle(color: Colors.redAccent),
                      ),
                    );
                  }

                  final messageIndex = _errorMessage == null ? index : index - 1;
                  if (messageIndex < 0 || messageIndex >= _messages.length) {
                    return const SizedBox.shrink();
                  }

                  final message = _messages[messageIndex];
                  return ListTile(
                    title: Text(
                      message.subject,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${message.fromName} <${message.fromEmail}>',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          message.snippet,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                    trailing: Text(
                      formatTime(message.receivedAt),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    onTap: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (context) =>
                              EmailDetailScreen(message: message),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
    );
  }
}

class EmailDetailScreen extends StatelessWidget {
  const EmailDetailScreen({super.key, required this.message});

  final EmailMessage message;

  @override
  Widget build(BuildContext context) {
    final rawJson = const JsonEncoder.withIndent('  ').convert(
      message.rawJson,
    );
    final modelInput = buildModelInput(message);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Email Detail'),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                message.subject,
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
              ),
              const SizedBox(height: 12),
              Text(
                '${message.fromName} <${message.fromEmail}>',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: Colors.black87,
                    ),
              ),
              const SizedBox(height: 4),
              Text(
                formatDateTime(message.receivedAt),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Colors.black54,
                    ),
              ),
              const SizedBox(height: 20),
              Text(
                'Plain Text Body',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
              ),
              const SizedBox(height: 8),
              Text(message.bodyPlain),
              const SizedBox(height: 20),
              Text(
                'Model Input',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
              ),
              const SizedBox(height: 4),
              Align(
                alignment: Alignment.centerRight,
                child: OutlinedButton.icon(
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: modelInput));
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Model input copied.')),
                    );
                  },
                  icon: const Icon(Icons.copy, size: 18),
                  label: const Text('Copy'),
                ),
              ),
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: SelectableText(
                  modelInput,
                  style: const TextStyle(
                    fontFamily: 'Courier',
                    fontSize: 12,
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Text(
                'Raw Gmail API JSON',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
              ),
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: SelectableText(
                  rawJson,
                  style: const TextStyle(
                    fontFamily: 'Courier',
                    fontSize: 12,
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

class GmailService {
  GmailService({required NotificationService notificationService})
      : _notificationService = notificationService;

  static const List<String> _gmailScopes = [
    gmail.GmailApi.gmailReadonlyScope,
  ];

  final GoogleSignIn _googleSignIn = GoogleSignIn(
    scopes: _gmailScopes,
  );
  final NotificationService _notificationService;
  GoogleSignInAccount? _account;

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
      // Collect up to 1500 most-recent message IDs via pagination.
      const maxEmails = 1500;
      final messageIds = <String>[];
      String? pageToken;
      do {
        final remaining = maxEmails - messageIds.length;
        final response = await gmailApi.users.messages.list(
          'me',
          maxResults: remaining.clamp(1, 500),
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

String buildModelInput(EmailMessage message) {
  return [
    'SUBJECT: ${message.subject}',
    'FROM: ${message.fromName} <${message.fromEmail}>',
    'DATE: ${formatDateTime(message.receivedAt)}',
    'BODY: ${message.bodyPlain.trim()}',
  ].join('\n');
}
