String stripForwardingHeader(String body) {
  // Remove common forwarded/original message header blocks if present.
  final patterns = [
    RegExp(
      r'-+\s*Forwarded message\s*-+.*?\n\s*\n',
      caseSensitive: false,
      dotAll: true,
    ),
    RegExp(
      r'-+\s*Original Message\s*-+.*?\n\s*\n',
      caseSensitive: false,
      dotAll: true,
    ),
  ];

  for (final pattern in patterns) {
    final match = pattern.firstMatch(body);
    if (match != null) {
      final cleaned = body.replaceRange(match.start, match.end, '');
      return cleaned.trim();
    }
  }

  return body;
}

String maskPersonalPII(String text) {
  // Rule 1: Mask person names in greetings.
  final greetingPattern = RegExp(
    r"\b(Dear|Hi|Hello)\s+([A-Z][A-Za-z'\-]+)\s*,",
    caseSensitive: false,
    multiLine: true,
  );
  text = text.replaceAllMapped(greetingPattern, (match) {
    return '${match.group(1)} [NAME],';
  });

  // Rule 2: Mask personal email addresses (personal provider domains only).
  const personalDomains = {
    'gmail.com',
    'yahoo.com',
    'hotmail.com',
    'outlook.com',
    'icloud.com',
    'live.com',
    'protonmail.com',
    'yahoo.co.uk',
    'hotmail.co.uk',
  };
  final emailPattern =
      RegExp(r'[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}');
  text = text.replaceAllMapped(emailPattern, (match) {
    final email = match.group(0) ?? '';
    final domain = email.split('@').last.toLowerCase();
    if (personalDomains.contains(domain)) {
      return '[EMAIL]';
    }
    return email;
  });

  // Rule 3: Mask card/account numbers near relevant keywords.
  final cardPattern = RegExp(
    r'\b(card|account|ending|number|last|digits?)\b[^0-9]{0,20}(\d{4,})',
    caseSensitive: false,
  );
  text = text.replaceAllMapped(cardPattern, (match) {
    final full = match.group(0) ?? '';
    final digits = match.group(2) ?? '';
    return full.replaceFirst(digits, '[CARD_NUM]');
  });

  // Rule 4: Mask phone numbers.
  final phonePattern = RegExp(
    r'(\+94\s?\d{9}|\b07\d{8}\b|\+1\s?\d{10}|\(?\d{3}\)?[\s\-]?\d{3}[\s\-]?\d{4,6}|\b\d{10,12}\b)',
  );
  text = text.replaceAllMapped(phonePattern, (_) => '[PHONE]');

  // Rule 5: Mask physical addresses with street indicators.
  final addressPattern = RegExp(
    r'\b(?:no\.|#|\d{1,5})\s+[^,\n]{0,80}\b'
    r'(street|st|road|rd|avenue|ave|lane|ln|drive|dr)\b'
    r'[^,\n]{0,80}(?:\b[A-Z][a-z]+|\b\d{4,6}\b)',
    caseSensitive: false,
    dotAll: true,
    multiLine: true,
  );
  text = text.replaceAllMapped(addressPattern, (_) => '[ADDRESS]');

  return text;
}
