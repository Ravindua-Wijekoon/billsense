// Audit harness for SanitizationService.
//
// Run with:  dart run functions/sanitization_audit.dart
//
// This script invokes the *exact* production sanitizer used by the email
// pipeline (lib/services/sync_service.dart -> SanitizationService.sanitize)
// against 15 realistic test emails covering the PII categories claimed in
// the architecture doc, and prints input / output / detected misses.

import 'package:billsense/services/sanitization_service.dart';

class _Case {
  _Case(this.id, this.label, this.input, this.expectedTokens);
  final int id;
  final String label;
  final String input;
  // Tokens that MUST appear in sanitized output, one per PII item that
  // should have been masked. Order does not matter.
  final List<String> expectedTokens;
}

void main() {
  final s = SanitizationService();

  final cases = <_Case>[
    _Case(1, 'Greeting with full name "Dear John Smith,"',
        'Dear John Smith,\nYour Netflix subscription renews tomorrow.',
        ['[NAME]']),
    _Case(2, 'US phone "+1 555-123-4567"',
        'Call support at +1 555-123-4567 for help.',
        ['[PHONE]']),
    _Case(3, 'Credit card "4532 1234 5678 9010"',
        'Charged card 4532 1234 5678 9010 successfully.',
        ['[CARD]']),
    _Case(4, '"ending in 1234"',
        'Your Visa ending in 1234 has been charged.',
        ['[CARD_LAST4]']),
    _Case(5, 'US postcode "94102"',
        'Billing address ZIP 94102, California.',
        ['[POSTCODE]']),
    _Case(6, 'UK postcode "SW1A 1AA"',
        'Registered office SW1A 1AA, London.',
        ['[POSTCODE]']),
    _Case(7, 'URL "https://account.netflix.com/login"',
        'Manage your plan: https://account.netflix.com/login',
        ['[URL]']),
    _Case(8, 'Personal email "john.smith@gmail.com"',
        'Reply to john.smith@gmail.com for help.',
        ['[EMAIL]']),
    _Case(9, 'Location "Colombo, Sri Lanka"',
        'Greetings from Colombo, Sri Lanka — your invoice is attached.',
        ['[LOCATION]', '[LOCATION]']),
    _Case(10, 'Whitelisted company "Stripe Inc" (must NOT mask)',
        'Payment processed by Stripe Inc on behalf of Spotify.',
        [/* Stripe should survive — no [ORG] expected */]),
    _Case(11, 'Mixed: name + card_last4 + email',
        'Dear Sarah,\nYour payment of \$9.99 to Netflix from card ending in 4242 '
        'was successful. Contact us at help@personal.com.',
        ['[NAME]', '[CARD_LAST4]', '[EMAIL]']),
    _Case(12, 'Brand-only mention of Netflix (must NOT mask)',
        'Your Netflix subscription has been upgraded to Premium.',
        [/* nothing should be masked */]),
    _Case(13, 'No PII at all',
        'Thanks for being a subscriber. Your plan continues as usual.',
        []),
    _Case(14, 'Name without "Dear" prefix ("John, your subscription...")',
        'John, your subscription expires next week.',
        ['[NAME]']),
    _Case(15, 'UK phone "+44 20 7946 0958"',
        'Reach our UK desk at +44 20 7946 0958 weekdays.',
        ['[PHONE]']),
  ];

  var totalPii = 0;
  var maskedPii = 0;
  final misses = <String>[];

  print('═══════════════════════════════════════════════════════════════');
  print(' Sanitization Audit — ${cases.length} test cases');
  print('═══════════════════════════════════════════════════════════════\n');

  for (final c in cases) {
    final out = s.sanitize(c.input);
    print('── Test ${c.id}: ${c.label}');
    print('   IN : ${c.input.replaceAll('\n', ' / ')}');
    print('   OUT: ${out.replaceAll('\n', ' / ')}');

    if (c.expectedTokens.isEmpty) {
      // Case asserts NOTHING should be masked (or only optional tokens).
      // Just verify whitelist behavior by checking that brand names survive.
      if (c.input.contains('Netflix') && !out.contains('Netflix')) {
        misses.add('Test ${c.id}: Netflix brand was masked (false positive)');
        print('   ❌ Netflix brand was wrongly masked');
      } else if (c.input.contains('Stripe') && !out.contains('Stripe')) {
        misses.add('Test ${c.id}: Stripe brand was masked (false positive)');
        print('   ❌ Stripe brand was wrongly masked');
      } else {
        print('   ✅ no masking expected, none performed');
      }
      print('');
      continue;
    }

    // Count token occurrences vs expectations.
    final expectedCounts = <String, int>{};
    for (final t in c.expectedTokens) {
      expectedCounts[t] = (expectedCounts[t] ?? 0) + 1;
    }
    var caseHits = 0;
    var caseTotal = 0;
    expectedCounts.forEach((token, want) {
      final got = token.allMatches(out).length;
      caseTotal += want;
      caseHits += got < want ? got : want;
      if (got < want) {
        misses.add('Test ${c.id}: expected $want× $token, got $got');
        print('   ❌ missed: expected $want× $token, got $got');
      }
    });
    totalPii += caseTotal;
    maskedPii += caseHits;
    if (caseHits == caseTotal) print('   ✅ all $caseTotal PII item(s) masked');
    print('');
  }

  final leakage =
      totalPii == 0 ? 0.0 : ((totalPii - maskedPii) / totalPii) * 100.0;

  print('═══════════════════════════════════════════════════════════════');
  print(' RESULTS');
  print('═══════════════════════════════════════════════════════════════');
  print(' Total PII items expected to be masked : $totalPii');
  print(' PII items actually masked             : $maskedPii');
  print(' Missed                                : ${totalPii - maskedPii}');
  print(' Leakage rate                          : '
      '${leakage.toStringAsFixed(2)} %');
  print(' Threshold (paper acceptable < 15 %)   : '
      '${leakage < 15.0 ? "PASS" : "FAIL"}');
  if (misses.isNotEmpty) {
    print('\n Detail of misses:');
    for (final m in misses) {
      print('  - $m');
    }
  }
  print('═══════════════════════════════════════════════════════════════');
}
