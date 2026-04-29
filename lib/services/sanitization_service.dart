// Two-stage on-device PII sanitization pipeline.
// Stage 1: Regex for structured PII (email, phone, card, postcode, URL).
// Stage 2: Pattern-based NER approximation for names, locations, orgs.

class SanitizationService {
  // Known subscription service names — preserved through both stages.
  static const _knownServices = {
    'netflix', 'spotify', 'amazon', 'apple', 'google', 'microsoft',
    'adobe', 'dropbox', 'slack', 'zoom', 'hulu', 'disney', 'youtube',
    'linkedin', 'github', 'notion', 'figma', 'canva', 'grammarly',
    'duolingo', 'headspace', 'calm', 'nytimes', 'medium', 'substack',
    'patreon', 'twitch', 'discord', 'atlassian', 'jira', 'confluence',
    'heroku', 'aws', 'azure', 'cloudflare', 'digitalocean', 'shopify',
    'wix', 'squarespace', 'wordpress', 'mailchimp', 'hubspot', 'salesforce',
    'docusign', 'evernote', 'todoist', 'trello', 'asana', 'monday',
    'intercom', 'zendesk', 'sendgrid', 'twilio', 'stripe', 'paypal',
    'audible', 'kindle', 'xbox', 'playstation', 'nintendo', 'steam',
    'paramount', 'hbomax', 'peacock', 'appletv', 'disneyplus', 'crunchyroll',
  };

  String sanitize(String text) {
    text = _stage1Regex(text);
    text = _stage2NerApprox(text);
    return text;
  }

  // ── Stage 1: Regex ────────────────────────────────────────────────────────

  String _stage1Regex(String text) {
    // Email addresses → [EMAIL]
    text = text.replaceAll(
      RegExp(r'[\w.+\-]+@[\w\-]+\.[\w.\-]+', caseSensitive: false),
      '[EMAIL]',
    );

    // URLs → [URL]
    text = text.replaceAll(
      RegExp(r'https?://\S+', caseSensitive: false),
      '[URL]',
    );

    // Full 16-digit card numbers → [CARD]
    text = text.replaceAll(
      RegExp(r'\b(?:\d[ \-]?){15}\d\b'),
      '[CARD]',
    );

    // "ending in XXXX" / "last 4 digits XXXX" card references → [CARD_LAST4]
    text = text.replaceAll(
      RegExp(
        r'\b(?:ending\s+in|ending|last\s+4\s+digits?|xxxx)[:\s]*\d{4}\b',
        caseSensitive: false,
      ),
      '[CARD_LAST4]',
    );

    // Phone numbers (international and local variants)
    text = text.replaceAll(
      RegExp(
        r'(\+\d{1,3}[\s\-]?)?\(?\d{2,4}\)?[\s\-]?\d{3,4}[\s\-]?\d{4,6}',
      ),
      '[PHONE]',
    );

    // UK postcodes  e.g. SW1A 1AA or EC2V 7JJ
    text = text.replaceAll(
      RegExp(r'\b[A-Z]{1,2}\d[A-Z\d]?\s?\d[A-Z]{2}\b'),
      '[POSTCODE]',
    );

    // US ZIP codes  e.g. 90210 or 10001-1234
    text = text.replaceAll(
      RegExp(r'\b\d{5}(?:-\d{4})?\b'),
      '[POSTCODE]',
    );

    return text;
  }

  // ── Stage 2: NER approximation ────────────────────────────────────────────

  String _stage2NerApprox(String text) {
    // PERSON: greeting patterns — "Dear John," / "Hi Sarah," / "Hello Mr Smith"
    text = text.replaceAllMapped(
      RegExp(
        r'\b(Dear|Hi|Hello|Hey)\s+(?:Mr\.?|Mrs\.?|Ms\.?|Dr\.?|Prof\.?)?\s*([A-Z][a-z]{1,20}(?:\s+[A-Z][a-z]{1,20})?)\s*[,!]',
        multiLine: true,
      ),
      (m) => '${m.group(1)} [NAME],',
    );

    // PERSON: title-prefixed names anywhere in text
    text = text.replaceAllMapped(
      RegExp(
        r'\b(Mr\.?|Mrs\.?|Ms\.?|Dr\.?|Prof\.?)\s+([A-Z][a-z]{1,20}(?:\s+[A-Z][a-z]{1,20})?)\b',
      ),
      (_) => '[NAME]',
    );

    // LOCATION: standalone country/city names (common list)
    final locations = _buildLocationPattern();
    if (locations.isNotEmpty) {
      text = text.replaceAllMapped(
        RegExp(r'\b(' + locations + r')\b', caseSensitive: false),
        (m) {
          final word = m.group(1)!.toLowerCase();
          if (_knownServices.contains(word)) return m.group(0)!;
          return '[LOCATION]';
        },
      );
    }

    // ORG: patterns like "... Ltd", "... Inc", "... LLC", "... Corp" that are
    // NOT known services
    text = text.replaceAllMapped(
      RegExp(
        r'\b([A-Z][A-Za-z0-9\s]{1,30})\s+(Ltd\.?|Limited|Inc\.?|LLC|Corp\.?|Corporation|GmbH|PLC|LLP)\b',
      ),
      (m) {
        final name = m.group(1)!.trim().toLowerCase();
        if (_knownServices.any((s) => name.contains(s))) return m.group(0)!;
        return '[ORG]';
      },
    );

    return text;
  }

  String _buildLocationPattern() {
    // A curated list of common countries and major cities.
    const places = [
      'Afghanistan', 'Albania', 'Algeria', 'Argentina', 'Australia', 'Austria',
      'Bangladesh', 'Belgium', 'Bolivia', 'Brazil', 'Bulgaria',
      'Cambodia', 'Cameroon', 'Canada', 'Chile', 'China', 'Colombia',
      'Croatia', 'Cuba', 'Czech', 'Denmark',
      'Ecuador', 'Egypt', 'Ethiopia',
      'Finland', 'France',
      'Germany', 'Ghana', 'Greece', 'Guatemala',
      'Hungary',
      'India', 'Indonesia', 'Iran', 'Iraq', 'Ireland', 'Israel', 'Italy',
      'Japan', 'Jordan',
      'Kazakhstan', 'Kenya', 'Kuwait',
      'Lebanon', 'Libya',
      'Malaysia', 'Mexico', 'Morocco', 'Myanmar',
      'Nepal', 'Netherlands', 'Nigeria', 'Norway',
      'Pakistan', 'Panama', 'Paraguay', 'Peru', 'Philippines', 'Poland',
      'Portugal',
      'Romania', 'Russia',
      'Saudi Arabia', 'Serbia', 'Singapore', 'Slovakia', 'South Africa',
      'South Korea', 'Spain', 'Sri Lanka', 'Sweden', 'Switzerland', 'Syria',
      'Taiwan', 'Thailand', 'Tunisia', 'Turkey',
      'Uganda', 'Ukraine', 'UAE', 'United Kingdom', 'United States',
      'Uruguay', 'Uzbekistan',
      'Venezuela', 'Vietnam',
      'Yemen',
      'Zimbabwe',
      // Major cities
      'London', 'Paris', 'Berlin', 'Madrid', 'Rome', 'Moscow', 'Beijing',
      'Shanghai', 'Tokyo', 'Seoul', 'Mumbai', 'Delhi', 'Karachi', 'Lagos',
      'Cairo', 'Tehran', 'Istanbul', 'Buenos Aires', 'Rio de Janeiro',
      'Sydney', 'Melbourne', 'Toronto', 'Montreal', 'Vancouver',
      'New York', 'Los Angeles', 'Chicago', 'Houston', 'Phoenix',
      'Philadelphia', 'San Antonio', 'San Diego', 'Dallas', 'San Jose',
      'Austin', 'Seattle', 'Denver', 'Boston', 'Miami',
      'Amsterdam', 'Brussels', 'Vienna', 'Warsaw', 'Prague', 'Budapest',
      'Bucharest', 'Stockholm', 'Oslo', 'Helsinki', 'Lisbon', 'Athens',
      'Dubai', 'Abu Dhabi', 'Riyadh', 'Doha', 'Muscat',
      'Colombo', 'Dhaka', 'Kathmandu', 'Islamabad',
      'Bangkok', 'Kuala Lumpur', 'Jakarta', 'Manila', 'Hanoi',
      'Nairobi', 'Accra', 'Addis Ababa', 'Johannesburg', 'Cape Town',
    ];
    return places.map(RegExp.escape).join('|');
  }
}
