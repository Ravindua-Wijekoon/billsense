import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../services/audit_log_service.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Onboarding entry point
// ─────────────────────────────────────────────────────────────────────────────

class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({
    super.key,
    required this.account,
    required this.onCompleted,
  });

  final GoogleSignInAccount account;
  final VoidCallback onCompleted;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen>
    with SingleTickerProviderStateMixin {
  final _pageController = PageController();
  final _termsScrollController = ScrollController();
  int _currentPage = 0;
  bool _termsReachedBottom = false;
  bool _isSaving = false;

  static const _pageCount = 3;
  static const _pageColors = [
    Color(0xFF1D4ED8),
    Color(0xFF6D28D9),
    Color(0xFF0369A1),
  ];

  @override
  void initState() {
    super.initState();
    _termsScrollController.addListener(_onTermsScroll);
  }

  @override
  void dispose() {
    _pageController.dispose();
    _termsScrollController.dispose();
    super.dispose();
  }

  void _onTermsScroll() {
    if (_termsScrollController.position.pixels >=
        _termsScrollController.position.maxScrollExtent - 40) {
      if (!_termsReachedBottom) setState(() => _termsReachedBottom = true);
    }
  }

  void _nextPage() {
    _pageController.nextPage(
      duration: const Duration(milliseconds: 450),
      curve: Curves.easeInOutCubic,
    );
  }

  Future<void> _acceptTerms() async {
    setState(() => _isSaving = true);
    try {
      final uid = FirebaseAuth.instance.currentUser?.uid ?? widget.account.id;
      await FirebaseFirestore.instance.collection('users').doc(uid).set({
        'uid': uid,
        'email': widget.account.email,
        'display_name': widget.account.displayName,
        'photo_url': widget.account.photoUrl,
        'registered_at': FieldValue.serverTimestamp(),
        'terms_accepted': true,
        'terms_accepted_at': FieldValue.serverTimestamp(),
        'onboarding_completed': true,
      }, SetOptions(merge: true));

      await FirebaseFirestore.instance.collection('notifications').add({
        'user_id': uid,
        'title': 'Welcome to BillSense 👋',
        'body':
            'Your account is all set. We\'ll scan your inbox and alert you about renewals, payment issues, and forgotten subscriptions.',
        'type': 'welcome',
        'priority': 'normal',
        'status': 'pending',
        'created_at': FieldValue.serverTimestamp(),
      });

      await AuditLogService.log(
        userId: uid,
        action: AuditAction.termsAccepted,
        metadata: {'email': widget.account.email, 'terms_version': 'v1.0'},
      );
      await AuditLogService.log(
        userId: uid,
        action: AuditAction.onboardingCompleted,
        metadata: {'email': widget.account.email},
      );
    } catch (e) {
      if (mounted) {
        setState(() => _isSaving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not save preferences: $e'),
            backgroundColor: Colors.red.shade700,
          ),
        );
      }
      return;
    }
    widget.onCompleted();
  }

  Future<void> _declineTerms() async {
    final uid = FirebaseAuth.instance.currentUser?.uid ?? widget.account.id;
    await FirebaseFirestore.instance.collection('users').doc(uid).set({
      'uid': uid,
      'email': widget.account.email,
      'display_name': widget.account.displayName,
      'registered_at': FieldValue.serverTimestamp(),
      'terms_accepted': false,
      'onboarding_completed': false,
    }, SetOptions(merge: true));
    await AuditLogService.log(
      userId: uid,
      action: AuditAction.termsDeclined,
      metadata: {'email': widget.account.email, 'terms_version': 'v1.0'},
    );

    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => const ThankYouScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: Colors.white,
        body: Stack(
          children: [
            PageView(
              controller: _pageController,
              physics: const NeverScrollableScrollPhysics(),
              onPageChanged: (i) => setState(() => _currentPage = i),
              children: [
                _WhatIsPage(onNext: _nextPage),
                _PrivacyPage(onNext: _nextPage),
                _TermsPage(
                  scrollController: _termsScrollController,
                  canAccept: _termsReachedBottom,
                  isSaving: _isSaving,
                  onAccept: _isSaving ? null : _acceptTerms,
                  onDecline: _declineTerms,
                ),
              ],
            ),
            _PageIndicator(
              current: _currentPage,
              count: _pageCount,
              colors: _pageColors,
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Dot progress indicator
// ─────────────────────────────────────────────────────────────────────────────

class _PageIndicator extends StatelessWidget {
  const _PageIndicator({
    required this.current,
    required this.count,
    required this.colors,
  });

  final int current;
  final int count;
  final List<Color> colors;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 20),
          child: Row(
            children: List.generate(count, (i) {
              final isActive = i == current;
              final color = colors[i];
              return AnimatedContainer(
                duration: const Duration(milliseconds: 350),
                curve: Curves.easeInOut,
                margin: const EdgeInsets.only(right: 6),
                height: 4,
                width: isActive ? 36 : 12,
                decoration: BoxDecoration(
                  color: isActive ? color : color.withValues(alpha: 0.25),
                  borderRadius: BorderRadius.circular(2),
                ),
              );
            }),
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Page 1 — What is BillSense?
// ─────────────────────────────────────────────────────────────────────────────

class _WhatIsPage extends StatefulWidget {
  const _WhatIsPage({required this.onNext});
  final VoidCallback onNext;

  @override
  State<_WhatIsPage> createState() => _WhatIsPageState();
}

class _WhatIsPageState extends State<_WhatIsPage>
    with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;
  late Animation<double> _fade;
  late Animation<Offset> _slide;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 700));
    _fade = CurvedAnimation(parent: _ctrl, curve: Curves.easeOut);
    _slide = Tween(begin: const Offset(0, 0.12), end: Offset.zero)
        .animate(CurvedAnimation(parent: _ctrl, curve: Curves.easeOutCubic));
    _ctrl.forward();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        // Fixed-height illustration
        SizedBox(
          height: 260,
          child: _BillSenseIllustration(),
        ),

        // Scrollable content + pinned button
        Expanded(
          child: Column(
            children: [
              Expanded(
                child: FadeTransition(
                  opacity: _fade,
                  child: SlideTransition(
                    position: _slide,
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(28, 20, 28, 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 6),
                            decoration: BoxDecoration(
                              color: const Color(0xFF1D4ED8).withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              'WELCOME',
                              style: GoogleFonts.spaceGrotesk(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: const Color(0xFF1D4ED8),
                                letterSpacing: 1.5,
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'Never Miss a\nSubscription Again',

                            style: GoogleFonts.spaceGrotesk(
                              fontSize: 28,
                              fontWeight: FontWeight.w800,
                              color: const Color(0xFF0F172A),
                              height: 1.15,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            'BillSense reads your Gmail inbox and automatically discovers every subscription — Netflix, Spotify, Adobe, and more. See everything in one place.',
                            style: GoogleFonts.spaceGrotesk(
                              fontSize: 14,
                              color: const Color(0xFF64748B),
                              height: 1.5,
                            ),
                          ),
                          const SizedBox(height: 24),
                          _FeatureRow(
                            icon: Icons.auto_awesome_rounded,
                            color: const Color(0xFF1D4ED8),
                            text: 'AI-powered email scanning',
                          ),
                          const SizedBox(height: 10),
                          _FeatureRow(
                            icon: Icons.notifications_active_rounded,
                            color: const Color(0xFF7C3AED),
                            text: 'Smart renewal reminders',
                          ),
                          const SizedBox(height: 10),
                          _FeatureRow(
                            icon: Icons.trending_down_rounded,
                            color: const Color(0xFF059669),
                            text: 'Spot forgotten subscriptions',
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),

              // Pinned button
              Padding(
                padding: const EdgeInsets.fromLTRB(28, 8, 28, 36),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: widget.onNext,
                    child: const Text('Get Started'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _FeatureRow extends StatelessWidget {
  const _FeatureRow({
    required this.icon,
    required this.color,
    required this.text,
  });

  final IconData icon;
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(icon, size: 17, color: color),
        ),
        const SizedBox(width: 12),
        Text(
          text,
          style: GoogleFonts.spaceGrotesk(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: const Color(0xFF334155),
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Page 1 Illustration — floating subscription cards
// ─────────────────────────────────────────────────────────────────────────────

class _BillSenseIllustration extends StatefulWidget {
  @override
  State<_BillSenseIllustration> createState() => _BillSenseIllustrationState();
}

class _BillSenseIllustrationState extends State<_BillSenseIllustration>
    with SingleTickerProviderStateMixin {
  late AnimationController _float;

  @override
  void initState() {
    super.initState();
    _float = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 3),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _float.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF1E40AF), Color(0xFF3B82F6), Color(0xFF60A5FA)],
        ),
      ),
      child: Stack(
        children: [
          // Background blobs
          Positioned(
            top: -40,
            right: -40,
            child: Container(
              width: 200,
              height: 200,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white.withValues(alpha: 0.07),
              ),
            ),
          ),
          Positioned(
            bottom: -20,
            left: -30,
            child: Container(
              width: 150,
              height: 150,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white.withValues(alpha: 0.06),
              ),
            ),
          ),

          // Central phone mockup
          Center(
            child: AnimatedBuilder(
              animation: _float,
              builder: (ctx, child) {
                final dy = math.sin(_float.value * math.pi) * 8;
                return Transform.translate(
                  offset: Offset(0, dy),
                  child: child,
                );
              },
              child: _PhoneMockup(),
            ),
          ),

          // Floating badge cards
          AnimatedBuilder(
            animation: _float,
            builder: (ctx, _) {
              final dy = math.sin(_float.value * math.pi) * 6;
              return Stack(
                children: [
                  Positioned(
                    top: 70 + dy,
                    left: 28,
                    child: _FloatingBadge(
                      icon: Icons.play_circle_fill_rounded,
                      color: const Color(0xFFE50914),
                      label: 'Netflix',
                      amount: '\$15.99',
                    ),
                  ),
                  Positioned(
                    top: 110 - dy * 0.8,
                    right: 24,
                    child: _FloatingBadge(
                      icon: Icons.music_note_rounded,
                      color: const Color(0xFF1DB954),
                      label: 'Spotify',
                      amount: '\$9.99',
                    ),
                  ),
                  Positioned(
                    bottom: 80 - dy * 0.6,
                    left: 36,
                    child: _FloatingBadge(
                      icon: Icons.cloud_rounded,
                      color: const Color(0xFF0061FF),
                      label: 'Dropbox',
                      amount: '\$11.99',
                    ),
                  ),
                  Positioned(
                    bottom: 60 + dy * 0.7,
                    right: 28,
                    child: _FloatingBadge(
                      icon: Icons.brush_rounded,
                      color: const Color(0xFFFF0000),
                      label: 'Adobe',
                      amount: '\$54.99',
                    ),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _PhoneMockup extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Container(
      width: 120,
      height: 200,
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: Colors.white.withValues(alpha: 0.3), width: 1.5),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.2),
            blurRadius: 30,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.receipt_long_rounded,
              color: Colors.white, size: 36),
          const SizedBox(height: 8),
          Text(
            'BillSense',
            style: GoogleFonts.spaceGrotesk(
              color: Colors.white,
              fontWeight: FontWeight.w700,
              fontSize: 13,
            ),
          ),
          const SizedBox(height: 16),
          Container(
            width: 72,
            height: 3,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.4),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(height: 6),
          Container(
            width: 56,
            height: 3,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.25),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(height: 6),
          Container(
            width: 64,
            height: 3,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.25),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ],
      ),
    );
  }
}

class _FloatingBadge extends StatelessWidget {
  const _FloatingBadge({
    required this.icon,
    required this.color,
    required this.label,
    required this.amount,
  });

  final IconData icon;
  final Color color;
  final String label;
  final String amount;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.12),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, size: 15, color: color),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: const Color(0xFF0F172A),
                ),
              ),
              Text(
                amount,
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 10,
                  color: const Color(0xFF64748B),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Page 2 — Privacy First
// ─────────────────────────────────────────────────────────────────────────────

class _PrivacyPage extends StatefulWidget {
  const _PrivacyPage({required this.onNext});
  final VoidCallback onNext;

  @override
  State<_PrivacyPage> createState() => _PrivacyPageState();
}

class _PrivacyPageState extends State<_PrivacyPage>
    with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;
  late Animation<double> _fade;
  late Animation<Offset> _slide;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 700));
    _fade = CurvedAnimation(parent: _ctrl, curve: Curves.easeOut);
    _slide = Tween(begin: const Offset(0, 0.12), end: Offset.zero)
        .animate(CurvedAnimation(parent: _ctrl, curve: Curves.easeOutCubic));
    Future.delayed(const Duration(milliseconds: 100), () {
      if (mounted) _ctrl.forward();
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        // Fixed-height illustration
        SizedBox(
          height: 260,
          child: _PrivacyIllustration(),
        ),

        // Scrollable content + pinned button
        Expanded(
          child: Column(
            children: [
              Expanded(
                child: FadeTransition(
                  opacity: _fade,
                  child: SlideTransition(
                    position: _slide,
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(28, 20, 28, 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 6),
                            decoration: BoxDecoration(
                              color: const Color(0xFF6D28D9).withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              'PRIVACY',
                              style: GoogleFonts.spaceGrotesk(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: const Color(0xFF6D28D9),
                                letterSpacing: 1.5,
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'Your Data Stays\nOn Your Device',
                            style: GoogleFonts.spaceGrotesk(
                              fontSize: 28,
                              fontWeight: FontWeight.w800,
                              color: const Color(0xFF0F172A),
                              height: 1.15,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            'We take privacy seriously. Your emails are processed locally using on-device AI — they never leave your phone or get sent to any server.',
                            style: GoogleFonts.spaceGrotesk(
                              fontSize: 14,
                              color: const Color(0xFF64748B),
                              height: 1.5,
                            ),
                          ),
                          const SizedBox(height: 24),
                          _PrivacyPill(
                            icon: Icons.phonelink_lock_rounded,
                            color: const Color(0xFF6D28D9),
                            text: 'On-device AI classification',
                          ),
                          const SizedBox(height: 10),
                          _PrivacyPill(
                            icon: Icons.visibility_off_rounded,
                            color: const Color(0xFF0369A1),
                            text: 'PII masked before any processing',
                          ),
                          const SizedBox(height: 10),
                          _PrivacyPill(
                            icon: Icons.lock_rounded,
                            color: const Color(0xFF059669),
                            text: 'Read-only Gmail access',
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),

              // Pinned button
              Padding(
                padding: const EdgeInsets.fromLTRB(28, 8, 28, 36),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: widget.onNext,
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF6D28D9),
                    ),
                    child: const Text('I Understand'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _PrivacyPill extends StatelessWidget {
  const _PrivacyPill({
    required this.icon,
    required this.color,
    required this.text,
  });

  final IconData icon;
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.15)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 12),
          Text(
            text,
            style: GoogleFonts.spaceGrotesk(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: const Color(0xFF1E293B),
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Page 2 Illustration — Privacy shield
// ─────────────────────────────────────────────────────────────────────────────

class _PrivacyIllustration extends StatefulWidget {
  @override
  State<_PrivacyIllustration> createState() => _PrivacyIllustrationState();
}

class _PrivacyIllustrationState extends State<_PrivacyIllustration>
    with SingleTickerProviderStateMixin {
  late AnimationController _pulse;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF4C1D95), Color(0xFF7C3AED), Color(0xFFA78BFA)],
        ),
      ),
      child: Stack(
        children: [
          Positioned(
            top: -50,
            left: -50,
            child: Container(
              width: 220,
              height: 220,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white.withValues(alpha: 0.06),
              ),
            ),
          ),
          Positioned(
            bottom: -30,
            right: -30,
            child: Container(
              width: 160,
              height: 160,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white.withValues(alpha: 0.07),
              ),
            ),
          ),
          Center(
            child: AnimatedBuilder(
              animation: _pulse,
              builder: (ctx, child) {
                return Stack(
                  alignment: Alignment.center,
                  children: [
                    // Pulse rings
                    Container(
                      width: 170 + _pulse.value * 20,
                      height: 170 + _pulse.value * 20,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Colors.white
                            .withValues(alpha: 0.05 * (1 - _pulse.value)),
                      ),
                    ),
                    Container(
                      width: 140 + _pulse.value * 10,
                      height: 140 + _pulse.value * 10,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Colors.white
                            .withValues(alpha: 0.08 * (1 - _pulse.value)),
                      ),
                    ),
                    child!,
                  ],
                );
              },
              child: CustomPaint(
                size: const Size(110, 128),
                painter: _ShieldPainter(),
                child: const SizedBox(
                  width: 110,
                  height: 128,
                  child: Center(
                    child: Icon(
                      Icons.lock_rounded,
                      color: Colors.white,
                      size: 38,
                    ),
                  ),
                ),
              ),
            ),
          ),
          // Corner badges
          Positioned(
            top: 60,
            right: 30,
            child: _PrivacyChip(label: 'On-Device'),
          ),
          Positioned(
            bottom: 70,
            left: 28,
            child: _PrivacyChip(label: 'Encrypted'),
          ),
          Positioned(
            bottom: 115,
            right: 36,
            child: _PrivacyChip(label: 'No Upload'),
          ),
        ],
      ),
    );
  }
}

class _ShieldPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white.withValues(alpha: 0.2)
      ..style = PaintingStyle.fill;

    final borderPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.5)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5;

    final path = Path();
    final w = size.width;
    final h = size.height;

    path.moveTo(w * 0.5, 0);
    path.lineTo(w, h * 0.18);
    path.lineTo(w, h * 0.55);
    path.quadraticBezierTo(w, h * 0.82, w * 0.5, h);
    path.quadraticBezierTo(0, h * 0.82, 0, h * 0.55);
    path.lineTo(0, h * 0.18);
    path.close();

    canvas.drawPath(path, paint);
    canvas.drawPath(path, borderPaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _PrivacyChip extends StatelessWidget {
  const _PrivacyChip({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.2),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withValues(alpha: 0.4)),
      ),
      child: Text(
        label,
        style: GoogleFonts.spaceGrotesk(
          color: Colors.white,
          fontSize: 11,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Page 3 — Terms & Conditions
// ─────────────────────────────────────────────────────────────────────────────

class _TermsPage extends StatelessWidget {
  const _TermsPage({
    required this.scrollController,
    required this.canAccept,
    required this.isSaving,
    required this.onAccept,
    required this.onDecline,
  });

  final ScrollController scrollController;
  final bool canAccept;
  final bool isSaving;
  final VoidCallback? onAccept;
  final VoidCallback onDecline;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        // Compact hero
        Container(
          height: 220,
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF0C4A6E), Color(0xFF0369A1), Color(0xFF38BDF8)],
            ),
          ),
          child: _TermsIllustration(),
        ),

        // T&C content
        Expanded(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(28, 24, 28, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0369A1).withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        'LEGAL',
                        style: GoogleFonts.spaceGrotesk(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: const Color(0xFF0369A1),
                          letterSpacing: 1.5,
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'Terms & Conditions',
                      style: GoogleFonts.spaceGrotesk(
                        fontSize: 26,
                        fontWeight: FontWeight.w800,
                        color: const Color(0xFF0F172A),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Please read and scroll to the bottom to accept.',
                      style: GoogleFonts.spaceGrotesk(
                        fontSize: 13,
                        color: const Color(0xFF94A3B8),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 28),
                  child: Container(
                    decoration: BoxDecoration(
                      color: const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: SingleChildScrollView(
                      controller: scrollController,
                      padding: const EdgeInsets.all(20),
                      child: Text(
                        _termsText,
                        style: GoogleFonts.spaceGrotesk(
                          fontSize: 13,
                          color: const Color(0xFF475569),
                          height: 1.65,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(28, 16, 28, 32),
                child: Column(
                  children: [
                    if (!canAccept)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(Icons.arrow_downward_rounded,
                                size: 14, color: Color(0xFF94A3B8)),
                            const SizedBox(width: 6),
                            Text(
                              'Scroll to read all terms',
                              style: GoogleFonts.spaceGrotesk(
                                fontSize: 12,
                                color: const Color(0xFF94A3B8),
                              ),
                            ),
                          ],
                        ),
                      ),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed: canAccept ? onAccept : null,
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFF0369A1),
                          disabledBackgroundColor:
                              const Color(0xFF0369A1).withValues(alpha: 0.35),
                        ),
                        child: isSaving
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Text('I Accept & Continue'),
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton(
                        onPressed: onDecline,
                        style: OutlinedButton.styleFrom(
                          side: const BorderSide(color: Color(0xFFCBD5E1)),
                          foregroundColor: const Color(0xFF64748B),
                        ),
                        child: const Text('No Thanks'),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _TermsIllustration extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Positioned(
          top: -30,
          right: -30,
          child: Container(
            width: 150,
            height: 150,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.white.withValues(alpha: 0.07),
            ),
          ),
        ),
        Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 80,
                height: 80,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(24),
                  border:
                      Border.all(color: Colors.white.withValues(alpha: 0.3), width: 1.5),
                ),
                child: const Icon(
                  Icons.gavel_rounded,
                  color: Colors.white,
                  size: 38,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Our Agreement',
                style: GoogleFonts.spaceGrotesk(
                  color: Colors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Simple, transparent, fair',
                style: GoogleFonts.spaceGrotesk(
                  color: Colors.white.withValues(alpha: 0.75),
                  fontSize: 13,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

const _termsText = '''
Last updated: May 2026

1. ACCEPTANCE OF TERMS

By using BillSense, you agree to these Terms and Conditions. If you do not agree, please do not use the app.

2. DESCRIPTION OF SERVICE

BillSense is a personal finance application that helps you track subscription payments by analysing your Gmail inbox using artificial intelligence. The service provides insights into your spending habits and notifies you of upcoming renewals, payment failures, and potential savings opportunities.

3. GMAIL ACCESS & PERMISSIONS

BillSense requests read-only access to your Gmail inbox (gmail.readonly scope). This permission:
• Does NOT allow us to send, delete, or modify your emails.
• Is used solely to identify subscription-related emails.
• Can be revoked at any time from your Google Account settings.

4. DATA PROCESSING & PRIVACY

a) On-Device Processing: Your emails are classified entirely on your device using a locally stored AI model. Email content is never transmitted to our servers for classification.

b) PII Masking: Before any email text is processed for field extraction, personally identifiable information (names, addresses, card numbers, phone numbers) is automatically masked and replaced with placeholders.

c) Firestore Storage: Extracted subscription data (service names, amounts, renewal dates) is stored in Firebase Firestore associated with your account. Raw email content is never stored.

d) No Selling of Data: We do not sell, rent, or share your personal data with third parties for advertising or marketing purposes.

5. USER RESPONSIBILITIES

You agree to:
• Provide accurate information during sign-up.
• Use the app only for lawful purposes.
• Not attempt to reverse-engineer, decompile, or modify the application.
• Keep your account credentials secure.

6. INTELLECTUAL PROPERTY

All content, trademarks, and intellectual property within BillSense are owned by the developer. You may not reproduce or distribute any part of the app without written permission.

7. DISCLAIMER OF WARRANTIES

BillSense is provided "as is" without warranties of any kind. We do not guarantee that:
• All subscriptions will be detected accurately.
• The service will be error-free or uninterrupted.
• Extracted billing information will always be correct.

Always verify important financial information with your bank or subscription provider.

8. LIMITATION OF LIABILITY

To the maximum extent permitted by law, the developer shall not be liable for any indirect, incidental, or consequential damages arising from your use of BillSense.

9. CHANGES TO TERMS

We reserve the right to modify these terms at any time. Continued use of the app after changes constitutes acceptance of the new terms.

10. CONTACT

For questions about these terms, contact us through the app's support channel.

By tapping "I Accept & Continue", you acknowledge that you have read, understood, and agree to be bound by these Terms and Conditions.
''';

// ─────────────────────────────────────────────────────────────────────────────
// Thank You Screen — shown when user declines T&C
// ─────────────────────────────────────────────────────────────────────────────

class ThankYouScreen extends StatelessWidget {
  const ThankYouScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: Colors.white,
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(40),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Spacer(),
                // Illustration
                Container(
                  width: 120,
                  height: 120,
                  decoration: BoxDecoration(
                    color: const Color(0xFFF1F5F9),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.waving_hand_rounded,
                    size: 52,
                    color: Color(0xFF64748B),
                  ),
                ),
                const SizedBox(height: 36),
                Text(
                  'Thank You',
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 34,
                    fontWeight: FontWeight.w800,
                    color: const Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'We respect your decision. You can always come back and accept the terms when you\'re ready.',
                  textAlign: TextAlign.center,
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 16,
                    color: const Color(0xFF64748B),
                    height: 1.6,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'Thank you for considering BillSense.',
                  textAlign: TextAlign.center,
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 15,
                    color: const Color(0xFF94A3B8),
                  ),
                ),
                const Spacer(),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: () => SystemNavigator.pop(),
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF0F172A),
                    ),
                    child: const Text('Close App'),
                  ),
                ),
                const SizedBox(height: 12),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(
                    'Go back and reconsider',
                    style: GoogleFonts.spaceGrotesk(
                      color: const Color(0xFF1D4ED8),
                      fontWeight: FontWeight.w600,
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
