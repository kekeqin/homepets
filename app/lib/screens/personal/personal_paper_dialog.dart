import 'package:flutter/material.dart';

import 'personal_theme.dart';

class PersonalPaperDialog extends StatelessWidget {
  const PersonalPaperDialog({
    super.key,
    required this.title,
    required this.children,
    this.actions = const [],
  });

  final String title;
  final List<Widget> children, actions;

  @override
  Widget build(BuildContext context) {
    final tones = PersonalSurfaces.of(context);
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      backgroundColor: tones.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                header: true,
                namesRoute: true,
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    color: tones.ink,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              ...children,
              if (actions.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Divider(height: 1, color: tones.line),
                ),
                OverflowBar(
                  alignment: MainAxisAlignment.end,
                  overflowAlignment: OverflowBarAlignment.end,
                  spacing: 8,
                  children: actions,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class PersonalDialogOption extends StatelessWidget {
  const PersonalDialogOption({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.trailingIcon = Icons.chevron_right,
    required this.onTap,
  });

  final IconData icon, trailingIcon;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tones = PersonalSurfaces.of(context);
    return Material(
      color: tones.paper,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: tones.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 12),
        leading: Icon(icon, color: tones.pine),
        title: Text(title),
        subtitle: subtitle == null ? null : Text(subtitle!),
        trailing: Icon(trailingIcon, size: 20, color: tones.muted),
        onTap: onTap,
      ),
    );
  }
}
