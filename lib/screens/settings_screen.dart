import 'package:flutter/material.dart';
import 'pipeline_debug_screen.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key, this.onSignOut, this.userId});

  final VoidCallback? onSignOut;
  final String? userId;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      backgroundColor: theme.colorScheme.surfaceContainerLowest,
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _Section(
            title: 'Account',
            tiles: [
              _SettingsTile(
                icon: Icons.person_outline_rounded,
                label: 'Profile',
                onTap: () {},
              ),
              _SettingsTile(
                icon: Icons.logout_rounded,
                label: 'Sign out',
                onTap: onSignOut ?? () {},
                isDestructive: true,
              ),
            ],
          ),
          const SizedBox(height: 20),
          _Section(
            title: 'Sync',
            tiles: [
              _SettingsTile(
                icon: Icons.schedule_rounded,
                label: 'Sync frequency',
                trailing: const Text('Manual'),
                onTap: () {},
              ),
              _SettingsTile(
                icon: Icons.inbox_rounded,
                label: 'Max emails to scan',
                trailing: const Text('100'),
                onTap: () {},
              ),
            ],
          ),
          const SizedBox(height: 20),
          _Section(
            title: 'Developer',
            tiles: [
              _SettingsTile(
                icon: Icons.biotech_rounded,
                label: 'Pipeline Diagnostics',
                onTap: userId != null
                    ? () => Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => PipelineDebugScreen(userId: userId!),
                        ))
                    : () {},
              ),
            ],
          ),
          const SizedBox(height: 20),
          _Section(
            title: 'About',
            tiles: [
              _SettingsTile(
                icon: Icons.info_outline_rounded,
                label: 'Version',
                trailing: const Text('1.0.0'),
                onTap: () {},
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.tiles});
  final String title;
  final List<Widget> tiles;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 8),
          child: Text(
            title,
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: Theme.of(context).colorScheme.primary,
                  fontWeight: FontWeight.w700,
                ),
          ),
        ),
        Container(
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: Theme.of(context).colorScheme.outlineVariant,
              width: 0.8,
            ),
          ),
          child: Column(
            children: [
              for (int i = 0; i < tiles.length; i++) ...[
                tiles[i],
                if (i < tiles.length - 1)
                  Divider(
                    height: 1,
                    indent: 52,
                    endIndent: 0,
                    color: Theme.of(context).colorScheme.outlineVariant,
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _SettingsTile extends StatelessWidget {
  const _SettingsTile({
    required this.icon,
    required this.label,
    required this.onTap,
    this.trailing,
    this.isDestructive = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Widget? trailing;
  final bool isDestructive;

  @override
  Widget build(BuildContext context) {
    final color = isDestructive ? Colors.red.shade600 : null;
    return ListTile(
      leading: Icon(icon, color: color),
      title: Text(label, style: TextStyle(color: color)),
      trailing: trailing ??
          Icon(Icons.chevron_right_rounded,
              color: Theme.of(context).colorScheme.outline),
      onTap: onTap,
    );
  }
}
