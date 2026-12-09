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
                  color: PersonalPalette.muted,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          Material(
            color: PersonalPalette.surface,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: const BorderSide(color: PersonalPalette.line),
            ),
            child: ListTileTheme(
              data: const ListTileThemeData(
                textColor: PersonalPalette.ink,
                iconColor: PersonalPalette.pine,
                contentPadding: EdgeInsets.symmetric(horizontal: 14),
                minVerticalPadding: 10,
                horizontalTitleGap: 12,
              ),
              child: Column(
                children: [
                  for (var i = 0; i < children.length; i++) ...[
                    if (i > 0)
                      const Divider(
                        height: 1,
                        indent: 14,
                        endIndent: 14,
                        color: PersonalPalette.line,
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
