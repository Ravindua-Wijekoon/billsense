import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import 'email_cleaner.dart';

class ExportEmail {
  ExportEmail({
    required this.id,
    required this.subject,
    required this.bodyText,
    required this.fromEmail,
    required this.receivedAt,
  });

  final String id;
  final String subject;
  final String bodyText;
  final String fromEmail;
  final DateTime receivedAt;
}

class ExportStats {
  ExportStats({
    required this.total,
    required this.nameCount,
    required this.emailCount,
    required this.cardCount,
    required this.phoneCount,
    required this.noPiiCount,
  });

  final int total;
  final int nameCount;
  final int emailCount;
  final int cardCount;
  final int phoneCount;
  final int noPiiCount;
}

class ExportResult {
  ExportResult({
    required this.fileA,
    required this.fileB,
    required this.exportDate,
    required this.stats,
  });

  final String fileA;
  final String fileB;
  final String exportDate;
  final ExportStats stats;
}

class ExportService {
  Future<ExportResult> exportDatasets({
    required List<ExportEmail> emails,
  }) async {
    // Ensure the Downloads directory is writable before export.
    await _ensureStoragePermission();
    final downloadsDir = await _resolveDownloadsDirectory();

    final exportDate = _formatDate(DateTime.now());
    final fileAName = 'billsense_dataset_A_raw_$exportDate.json';
    final fileBName = 'billsense_dataset_B_public_$exportDate.json';

    final versionA = <Map<String, dynamic>>[];
    final versionB = <Map<String, dynamic>>[];

    int nameCount = 0;
    int emailCount = 0;
    int cardCount = 0;
    int phoneCount = 0;
    int noPiiCount = 0;

    for (final email in emails) {
      // Apply forwarding header stripping as the first pipeline step.
      final cleanBody = stripForwardingHeader(email.bodyText);
      final emailId = _stableEmailId(email.id);
      final emailDate = _formatDate(email.receivedAt);
      final senderDomain = _senderDomain(email.fromEmail);

      versionA.add({
        'id': emailId,
        'date': emailDate,
        'subject': email.subject,
        'body_text': cleanBody,
        'sender_domain': senderDomain,
        'email_type': null,
        'label': null,
        'version': 'A_raw',
        'note':
            'INTERNAL USE ONLY - contains real PII - do not publish or share externally',
      });

      final maskedBody = maskPersonalPII(cleanBody);
      final maskedSubject = maskPersonalPII(email.subject);

      versionB.add({
        'id': emailId,
        'date': emailDate,
        'subject': maskedSubject,
        'body_text': maskedBody,
        'sender_domain': senderDomain,
        'email_type': null,
        'label': null,
        'version': 'B_masked',
        'note':
            'PUBLIC RELEASE VERSION - PII masked - safe to publish',
      });

      final combined = '$maskedSubject\n$maskedBody';
      final hasName = combined.contains('[NAME]');
      final hasEmail = combined.contains('[EMAIL]');
      final hasCard = combined.contains('[CARD_NUM]');
      final hasPhone = combined.contains('[PHONE]');

      if (hasName) nameCount += 1;
      if (hasEmail) emailCount += 1;
      if (hasCard) cardCount += 1;
      if (hasPhone) phoneCount += 1;
      if (!hasName && !hasEmail && !hasCard && !hasPhone) {
        noPiiCount += 1;
      }
    }

    final metaA = {
      'metadata': {
        'project': 'BillSense',
        'version': 'A_raw',
        'export_date': exportDate,
        'total_emails': emails.length,
        'description':
            'Version A: Internal research dataset containing real PII. For training Model 2 (PII Detection) only. Do not publish.',
      }
    };
    final metaB = {
      'metadata': {
        'project': 'BillSense',
        'version': 'B_masked',
        'export_date': exportDate,
        'total_emails': emails.length,
        'description':
            'Version B: Public release dataset with personal PII masked. Safe for publication. For training Model 1 (Classifier) and Model 3 (Information Extraction).',
      }
    };

    final fileAPath = '${downloadsDir.path}/$fileAName';
    final fileBPath = '${downloadsDir.path}/$fileBName';

    // Write JSON arrays with metadata as the first element.
    await _writeJsonFile(fileAPath, [metaA, ...versionA]);
    await _writeJsonFile(fileBPath, [metaB, ...versionB]);

    final stats = ExportStats(
      total: emails.length,
      nameCount: nameCount,
      emailCount: emailCount,
      cardCount: cardCount,
      phoneCount: phoneCount,
      noPiiCount: noPiiCount,
    );

    return ExportResult(
      fileA: fileAName,
      fileB: fileBName,
      exportDate: exportDate,
      stats: stats,
    );
  }

  Future<void> _writeJsonFile(String path, List<dynamic> payload) async {
    // Persist a pretty-printed JSON payload to disk.
    final encoder = const JsonEncoder.withIndent('  ');
    final file = File(path);
    await file.writeAsString(encoder.convert(payload));
  }

  Future<Directory> _resolveDownloadsDirectory() async {
    // Prefer platform Downloads; fall back to app documents if unavailable.
    if (Platform.isAndroid) {
      final dir = Directory('/storage/emulated/0/Download');
      if (await dir.exists()) return dir;
    }
    if (Platform.isIOS) {
      final docs = await getApplicationDocumentsDirectory();
      if (!await docs.exists()) {
        await docs.create(recursive: true);
      }
      return docs;
    }
    final downloadsDir = await getDownloadsDirectory();
    if (downloadsDir != null) {
      if (!await downloadsDir.exists()) {
        await downloadsDir.create(recursive: true);
      }
      return downloadsDir;
    }
    final fallback = await getApplicationDocumentsDirectory();
    if (!await fallback.exists()) {
      await fallback.create(recursive: true);
    }
    return fallback;
  }

  Future<void> _ensureStoragePermission() async {
    // Request storage permission on Android before writing to Downloads.
    if (!Platform.isAndroid) return;
    final status = await Permission.storage.request();
    if (!status.isGranted) {
      throw StateError('Storage permission denied.');
    }
  }

  String _stableEmailId(String rawId) {
    // Generate a stable 12-character ID for cross-referencing.
    return rawId.length <= 12 ? rawId : rawId.substring(0, 12);
  }

  String _senderDomain(String fromEmail) {
    // Extract only the sender domain from the full email address.
    final atIndex = fromEmail.indexOf('@');
    if (atIndex == -1 || atIndex == fromEmail.length - 1) return '';
    return fromEmail.substring(atIndex + 1).toLowerCase();
  }

  String _formatDate(DateTime dateTime) {
    // Format date as YYYY-MM-DD.
    final year = dateTime.year.toString().padLeft(4, '0');
    final month = dateTime.month.toString().padLeft(2, '0');
    final day = dateTime.day.toString().padLeft(2, '0');
    return '$year-$month-$day';
  }
}
