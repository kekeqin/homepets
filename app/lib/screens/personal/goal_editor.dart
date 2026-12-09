import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import '../../services/personal_service.dart';
import 'personal_theme.dart';

class GoalEditor extends StatefulWidget {
  const GoalEditor({
    super.key,
    required this.title,
    required this.weekdays,
    required this.editing,
    required this.supportsRetry,
    required this.onSave,
  });

  final String title, weekdays;
  final bool editing, supportsRetry;
  final Future<void> Function(Json data) onSave;

  @override
  State<GoalEditor> createState() => _GoalEditorState();
}

class _GoalEditorState extends State<GoalEditor> {
  late String name = widget.title;
  late String days = widget.weekdays.isEmpty || widget.weekdays == '1234567'
      ? widget.weekdays
      : 'custom';
  late final Set<int> selected =
      widget.weekdays.isNotEmpty && widget.weekdays != '1234567'
      ? widget.weekdays.split('').map(int.parse).toSet()
      : {1, 2, 3, 4, 5};
  bool saving = false;
  bool awaitingReceipt = false;
  bool needsRefresh = false;
  String? failure;

  Future<void> save() async {
    if (saving || needsRefresh) return;
    setState(() => saving = true);
    try {
      await widget.onSave({
        'title': name.trim(),
        'weekdays': days == 'custom'
            ? (selected.toList()..sort()).join()
            : days,
      });
      if (mounted) Navigator.pop(context);
    } catch (error) {
      debugPrint('Goal save failed: ${error.runtimeType}');
      if (!mounted) return;
      final status = error is DioException ? error.response?.statusCode : null;
      final uncertain = status == null || status >= 500 || status == 408;
      setState(() {
        saving = false;
        awaitingReceipt = uncertain;
        needsRefresh =
            status == 404 ||
            status == 409 ||
            (uncertain && !widget.supportsRetry);
        failure = uncertain
            ? (widget.supportsRetry
                  ? '还没收到保存结果。连接恢复后可以重试。'
                  : '还没收到保存结果。请先返回首页核对目标。')
            : personalError(error);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final editable = !saving && !awaitingReceipt && !needsRefresh;
    final text = Theme.of(context).textTheme;
    return PopScope(
      canPop: !saving,
      child: Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        backgroundColor: PersonalPalette.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(22),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Semantics(
                  header: true,
                  namesRoute: true,
                  child: Text(
                    widget.editing ? '编辑目标' : '选一件小事',
                    style: text.headlineSmall?.copyWith(
                      color: PersonalPalette.ink,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                TextFormField(
                  initialValue: widget.title,
                  readOnly: !editable,
                  maxLength: 100,
                  minLines: 1,
                  maxLines: 3,
                  decoration: personalFieldDecoration(labelText: '我想为自己做什么？')
                      .copyWith(
                        floatingLabelBehavior: FloatingLabelBehavior.always,
                      ),
                  onChanged: (v) => setState(() => name = v),
                ),
                const SizedBox(height: 12),
                Text(
                  '重复频率',
                  style: text.titleSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: PersonalPalette.pine,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 2,
                  children: [
                    for (final (value, label) in const [
                      ('', '做一次'),
                      ('1234567', '每天'),
                      ('custom', '选择星期'),
                    ])
                      ChoiceChip(
                        label: Text(label),
                        selected: days == value,
                        backgroundColor: PersonalPalette.surface,
                        selectedColor: PersonalPalette.sage,
                        checkmarkColor: PersonalPalette.pine,
                        labelStyle: days == value && editable
                            ? const TextStyle(color: PersonalPalette.pine)
                            : null,
                        onSelected: editable
                            ? (_) => setState(() => days = value)
                            : null,
                      ),
                  ],
                ),
                if (days == 'custom')
                  Wrap(
                    spacing: 6,
                    runSpacing: 2,
                    children: [
                      for (int i = 1; i <= 7; i++)
                        FilterChip(
                          label: Text('一二三四五六日'[i - 1]),
                          selected: selected.contains(i),
                          backgroundColor: PersonalPalette.surface,
                          selectedColor: PersonalPalette.sage,
                          checkmarkColor: PersonalPalette.pine,
                          labelStyle: selected.contains(i) && editable
                              ? const TextStyle(color: PersonalPalette.pine)
                              : null,
                          onSelected: editable
                              ? (v) => setState(() {
                                  if (v) {
                                    selected.add(i);
                                  } else {
                                    selected.remove(i);
                                  }
                                })
                              : null,
                        ),
                    ],
                  ),
                if (failure case final message?)
                  Semantics(
                    liveRegion: true,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(message),
                    ),
                  ),
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Divider(height: 1, color: PersonalPalette.line),
                ),
                OverflowBar(
                  alignment: MainAxisAlignment.end,
                  overflowAlignment: OverflowBarAlignment.end,
                  spacing: 8,
                  children: [
                    TextButton(
                      onPressed: saving ? null : () => Navigator.pop(context),
                      child: Text(
                        needsRefresh || awaitingReceipt ? '返回首页' : '取消',
                      ),
                    ),
                    if (!needsRefresh)
                      FilledButton(
                        onPressed:
                            saving ||
                                name.trim().isEmpty ||
                                (days == 'custom' && selected.isEmpty)
                            ? null
                            : save,
                        child: Text(
                          saving
                              ? '保存中…'
                              : awaitingReceipt
                              ? '重试保存'
                              : widget.editing
                              ? '保存修改'
                              : '加入目标',
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
