import 'package:flutter/material.dart';
import 'personal_theme.dart';

class PersonalSettingsSection extends StatelessWidget {
  const PersonalSettingsSection({
    super.key,
    required this.title,
    required this.children,
  });
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final tones = PersonalSurfaces.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
            child: Semantics(
              header: true,
              child: Text(
                title,
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  color: tones.muted,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          Material(
            color: tones.surface,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: BorderSide(color: tones.line),
            ),
            child: ListTileTheme(
              data: ListTileThemeData(
                textColor: tones.ink,
                iconColor: tones.pine,
                contentPadding: const EdgeInsets.symmetric(horizontal: 14),
                minVerticalPadding: 10,
                horizontalTitleGap: 12,
              ),
              child: Column(
                children: [
                  for (var i = 0; i < children.length; i++) ...[
                    if (i > 0)
                      Divider(
                        height: 1,
                        indent: 14,
                        endIndent: 14,
                        color: tones.line,
                      ),
                    children[i],
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
