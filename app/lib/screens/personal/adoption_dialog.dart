import 'package:flutter/material.dart';

import '../../services/personal_service.dart';

typedef AdoptionChoice = ({String name, String? goal, bool repeatDaily});

Future<void> chooseAdoption(
  BuildContext context,
  List<String> starterGoals, {
  required Future<void> Function(AdoptionChoice) onAdopt,
}) async {
  final failure = await showDialog<(Object, StackTrace)>(
    useRootNavigator: false,
    context: context,
    builder: (_) =>
        _AdoptionDialog(starterGoals: starterGoals, onAdopt: onAdopt),
  );
  if (failure != null) Error.throwWithStackTrace(failure.$1, failure.$2);
}

class _AdoptionDialog extends StatefulWidget {
  const _AdoptionDialog({required this.starterGoals, required this.onAdopt});

  final List<String> starterGoals;
  final Future<void> Function(AdoptionChoice) onAdopt;

  @override
  State<_AdoptionDialog> createState() => _AdoptionDialogState();
}

class _AdoptionDialogState extends State<_AdoptionDialog> {
  String name = '星芽';
  String? selected;
  bool repeatDaily = false;
  bool saving = false;
  bool awaitingReceipt = false;

  Future<void> submit() async {
    if (saving || name.isEmpty) return;
    setState(() => saving = true);
    try {
      await widget.onAdopt((
        name: name,
        goal: selected,
        repeatDaily: repeatDaily,
      ));
      if (mounted) Navigator.pop(context);
    } catch (error, stack) {
      if (!mounted) return;
      if (!isPersonalConnectionFailure(error)) {
        Navigator.pop(context, (error, stack));
        return;
      }
      setState(() {
        saving = false;
        awaitingReceipt = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final editable = !saving && !awaitingReceipt;
    return PopScope(
      canPop: !saving,
      child: AlertDialog(
        scrollable: true,
        title: const Text('给伙伴取个名字'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextFormField(
              initialValue: '星芽',
              readOnly: !editable,
              maxLength: 24,
              textInputAction: TextInputAction.done,
              decoration: const InputDecoration(labelText: '伙伴名字'),
              onChanged: (v) => setState(() => name = v.trim()),
            ),
            if (widget.starterGoals.isNotEmpty) ...[
              const SizedBox(height: 12),
              const Text('第一件小事（可选）'),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  for (final title in widget.starterGoals)
                    ChoiceChip(
                      label: Text(title),
                      selected: selected == title,
                      onSelected: !editable
                          ? null
                          : (value) => setState(() {
                              selected = value ? title : null;
                              if (!value) repeatDaily = false;
                            }),
                    ),
                ],
              ),
              if (selected != null)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('每天重复'),
                  value: repeatDaily,
                  onChanged: !editable
                      ? null
                      : (value) => setState(() => repeatDaily = value),
                ),
            ],
            if (awaitingReceipt)
              Semantics(
                liveRegion: true,
                child: const Text('还没收到领养结果。可以原样重试，也可以返回首页查看。'),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: saving ? null : () => Navigator.pop(context),
            child: Text(awaitingReceipt ? '返回首页' : '取消'),
          ),
          FilledButton(
            onPressed: saving || name.isEmpty ? null : submit,
            child: Text(
              saving
                  ? '领养中…'
                  : awaitingReceipt
                  ? '重试领养'
                  : '确定',
            ),
          ),
        ],
      ),
    );
  }
}
