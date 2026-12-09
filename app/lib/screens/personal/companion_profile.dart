import 'package:flutter/material.dart';

import '../../services/personal_service.dart';
import 'personal_paper_dialog.dart';
import 'personal_theme.dart';

class CompanionProfile extends StatefulWidget {
  const CompanionProfile({
    super.key,
    required this.name,
    required this.growth,
    required this.portrait,
    this.adoptedOn,
    this.onRename,
  });

  final String name, growth;
  final Widget portrait;
  final DateTime? adoptedOn;
  final Future<void> Function(String name)? onRename;

  @override
  State<CompanionProfile> createState() => _CompanionProfileState();
}

class _CompanionProfileState extends State<CompanionProfile> {
  late String draft = widget.name;
  bool editing = false;
  bool saving = false;
  bool conflict = false;
  String? error;

  Future<void> save() async {
    final rename = widget.onRename;
    if (saving || conflict || rename == null || draft.trim().isEmpty) return;
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await rename(draft.trim());
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        saving = false;
        conflict = isPersonalConflict(e);
        error = personalError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final firstDay = widget.adoptedOn;
    final text = Theme.of(context).textTheme;
    return PopScope(
      canPop: !saving,
      child: PersonalPaperDialog(
        title: editing ? '给伙伴改名' : '${widget.name}的成长',
        actions: [
          if (!editing && widget.onRename != null)
            TextButton(
              onPressed: () => setState(() => editing = true),
              child: const Text('修改名字'),
            ),
          if (editing && !conflict) ...[
            TextButton(
              onPressed: saving ? null : () => Navigator.of(context).pop(),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed:
                  saving || draft.trim().isEmpty || draft.trim() == widget.name
                  ? null
                  : save,
              child: Text(saving ? '保存中' : '保存名字'),
            ),
          ] else
            FilledButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('好'),
            ),
        ],
        children: [
          if (editing)
            TextFormField(
              initialValue: widget.name,
              autofocus: true,
              readOnly: saving || conflict,
              maxLength: 24,
              onChanged: (value) => setState(() => draft = value),
              decoration: personalFieldDecoration(labelText: '伙伴名字'),
            )
          else ...[
            DecoratedBox(
              decoration: BoxDecoration(
                color: PersonalPalette.sage,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                children: [
                  ExcludeSemantics(child: widget.portrait),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                    child: Text(
                      widget.growth,
                      textAlign: TextAlign.center,
                      style: text.titleSmall?.copyWith(
                        color: PersonalPalette.pine,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (firstDay != null)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Text(
                  '我们相遇在 ${firstDay.year}年${firstDay.month}月${firstDay.day}日',
                  style: text.bodyMedium?.copyWith(
                    color: PersonalPalette.muted,
                  ),
                ),
              ),
          ],
          if (error != null) Semantics(liveRegion: true, child: Text(error!)),
        ],
      ),
    );
  }
}
