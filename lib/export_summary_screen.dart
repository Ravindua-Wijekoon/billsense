import 'package:flutter/material.dart';

import 'export_service.dart';

class ExportSummaryScreen extends StatelessWidget {
  const ExportSummaryScreen({super.key, required this.result});

  final ExportResult result;

  @override
  Widget build(BuildContext context) {
    // Render the export summary layout with cards and stats.
    final stats = result.stats;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Export Complete'),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Export Complete',
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
              ),
              const SizedBox(height: 16),
              _SummaryCard(
                title: 'Version A — Internal Only',
                fileName: result.fileA,
                total: stats.total,
                bodyLines: const [
                  'Contains: Real PII (unmasked)',
                  'Use for: Training Model 2 (PII Detection)',
                ],
                footerIcon: Icons.warning_amber_rounded,
                footerText: 'Do not share outside research team',
                backgroundColor: const Color(0xFFFFF1E6),
                borderColor: const Color(0xFFF97316),
                footerColor: const Color(0xFFF97316),
              ),
              const SizedBox(height: 12),
              _SummaryCard(
                title: 'Version B — Public Release',
                fileName: result.fileB,
                total: stats.total,
                bodyLines: const [
                  'Contains: Personal PII masked',
                  'Use for: Training Model 1 and Model 3',
                ],
                footerIcon: Icons.verified_rounded,
                footerText: 'Safe to publish with research paper',
                backgroundColor: const Color(0xFFECFDF3),
                borderColor: const Color(0xFF16A34A),
                footerColor: const Color(0xFF16A34A),
              ),
              const SizedBox(height: 24),
              Text(
                'Masking Statistics',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
              ),
              const SizedBox(height: 12),
              _StatsTable(
                rows: [
                  _StatRow('Total emails processed', stats.total),
                  _StatRow('Emails containing [NAME]', stats.nameCount),
                  _StatRow('Emails containing [EMAIL]', stats.emailCount),
                  _StatRow('Emails containing [CARD_NUM]', stats.cardCount),
                  _StatRow('Emails containing [PHONE]', stats.phoneCount),
                  _StatRow('Emails with no PII detected', stats.noPiiCount),
                ],
              ),
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () {
                    // Return to the email list screen.
                    Navigator.of(context).pop();
                  },
                  child: const Text('Done'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({
    required this.title,
    required this.fileName,
    required this.total,
    required this.bodyLines,
    required this.footerIcon,
    required this.footerText,
    required this.backgroundColor,
    required this.borderColor,
    required this.footerColor,
  });

  final String title;
  final String fileName;
  final int total;
  final List<String> bodyLines;
  final IconData footerIcon;
  final String footerText;
  final Color backgroundColor;
  final Color borderColor;
  final Color footerColor;

  @override
  Widget build(BuildContext context) {
    // Build the visual summary card for one dataset version.
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderColor, width: 1.2),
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
          Text('Total emails exported: $total'),
          const SizedBox(height: 4),
          Text('File: $fileName'),
          const SizedBox(height: 8),
          for (final line in bodyLines) Text(line),
          const SizedBox(height: 12),
          Row(
            children: [
              Icon(footerIcon, color: footerColor),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  footerText,
                  style: TextStyle(
                    color: footerColor,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _StatsTable extends StatelessWidget {
  const _StatsTable({required this.rows});

  final List<_StatRow> rows;

  @override
  Widget build(BuildContext context) {
    // Render the tabular masking statistics.
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Table(
        columnWidths: const {
          0: FlexColumnWidth(3),
          1: FlexColumnWidth(1),
        },
        defaultVerticalAlignment: TableCellVerticalAlignment.middle,
        children: rows
            .map(
              (row) => TableRow(
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(row.label),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      row.value.toString(),
                      textAlign: TextAlign.right,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            )
            .toList(),
      ),
    );
  }
}

class _StatRow {
  _StatRow(this.label, this.value);

  final String label;
  final int value;
}
