import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api_error_helper.dart';
import '../../providers/auth_provider.dart';
import '../../providers/family_creation_provider.dart';
import '../../services/family_service.dart';
import '../../widgets/pickstarpet_button.dart';

enum TaskEditOutcome { saved, delete }

/// Own the draft until the server confirms the write. Loading a fresh list is
/// a separate operation on the board, so a failed GET never repeats the POST.
class TaskEditorDialog extends ConsumerStatefulWidget {
  const TaskEditorDialog({
    super.key,
    required this.actor,
    required this.family,
    required this.background,
    required this.onSave,
    required this.editing,
    this.creation,
    this.initialTitle,
    this.initialPoints,
  });

  final int actor, family;
  final Widget background;
  final bool editing;
  final FamilyCreationDraft? creation;
  final String? initialTitle;
  final int? initialPoints;
  final Future<bool> Function(String title, int points) onSave;

  @override
  ConsumerState<TaskEditorDialog> createState() => _TaskEditorDialogState();
}

class _TaskEditorDialogState extends ConsumerState<TaskEditorDialog> {
  late final _title = TextEditingController(text: widget.initialTitle);
  late final _points = TextEditingController(
    text: '${widget.initialPoints ?? 10}',
  );
  final _titleFocus = FocusNode();
  final _pointsFocus = FocusNode();
  String? _titleError, _pointsError, _saveError;
  bool _saving = false;
  bool _reviewOnly = false;
  double _inset = 0;

  @override
  void initState() {
    super.initState();
    _titleFocus.addListener(_showField);
    _pointsFocus.addListener(_showField);
  }

  @override
  void dispose() {
    _titleFocus.dispose();
    _pointsFocus.dispose();
    _title.dispose();
    _points.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final inset = MediaQuery.viewInsetsOf(context).bottom;
    if (inset != _inset) {
      _inset = inset;
      _showField();
    }
  }

  void _showField() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final focus = _titleFocus.hasFocus ? _titleFocus : _pointsFocus;
      final field = focus.context;
      if (field != null && field.mounted && focus.hasFocus) {
        Scrollable.ensureVisible(field, alignment: .5);
      }
    });
  }

  bool get _current {
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return false;
    final actor = ref.read(authProvider).user;
    return actor?.id == widget.actor &&
        actor?.familyId == widget.family &&
        actor?.isAdmin == true;
  }

  void _clearError(String _) {
    if (_titleError != null || _pointsError != null || _saveError != null) {
      setState(() => _titleError = _pointsError = _saveError = null);
    }
  }

  Future<void> _submit() async {
    if (_saving || _reviewOnly || !_current) return;
    final name = _title.text.trim();
    final points = int.tryParse(_points.text.trim());
    final unchanged = widget.editing && points == widget.initialPoints;
    final titleError = name.isEmpty
        ? '请输入任务名'
        : name.runes.length > 200
        ? '任务名最多 200 字'
        : null;
    final pointsError = points == null
        ? '请输入积分'
        : !unchanged && (points < 1 || points > 1000)
        ? '积分需在 1-1000 之间'
        : null;
    if (titleError != null || pointsError != null) {
      setState(() {
        _saveError = null;
        _titleError = titleError;
        _pointsError = pointsError;
      });
      (titleError != null ? _titleFocus : _pointsFocus).requestFocus();
      _showField();
      return;
    }
    setState(() {
      _saving = true;
      _saveError = null;
    });
    try {
      if (!await widget.onSave(name, points!)) {
        if (!mounted) return;
        if (widget.creation?.reviewRequested == true) {
          Navigator.of(context).pop();
          return;
        }
        setState(() {
          _saving = false;
          _reviewOnly = widget.creation?.requiresReview == true;
        });
        return;
      }
      if (!mounted) return;
      final route = ModalRoute.of(context);
      if (route?.isCurrent == true) {
        Navigator.of(context).pop(TaskEditOutcome.saved);
      } else if (route != null && route.isActive) {
        Navigator.of(context).removeRoute(route, TaskEditOutcome.saved);
      }
    } catch (failure) {
      debugPrint('保存家庭任务失败：${failure.runtimeType}');
      if (!mounted) return;
      final message = friendlyApiErrorMessage(
        failure,
        fallbackMessage: '请稍后重试',
      );
      setState(() {
        _saving = false;
        _reviewOnly = widget.creation?.requiresReview == true;
        _saveError = _reviewOnly
            ? '暂未收到确认，请先核对任务清单'
            : FamilyService.saveUnconfirmed(failure)
            ? widget.editing
                  ? '暂未收到确认，请先核对清单'
                  : '暂未收到确认，可重试或返回核对'
            : '未保存 · $message';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(
      authProvider.select(
        (s) => (s.user?.id, s.user?.familyId, s.user?.isAdmin),
      ),
      (_, user) {
        if (user == (widget.actor, widget.family, true)) return;
        final route = ModalRoute.of(context);
        if (route != null && route.isActive) {
          Navigator.of(context).removeRoute(route);
        }
      },
    );
    return PopScope(
      canPop: !_saving,
      child: SafeArea(
        minimum: const EdgeInsets.symmetric(horizontal: 4),
        child: Padding(
          padding: EdgeInsets.only(bottom: _inset),
          child: LayoutBuilder(
            builder: (context, box) {
              final compact = box.maxHeight < 430;
              final tiny = box.maxHeight < 180;
              final save = _actions();
              return Center(
                child: Material(
                  color: Colors.transparent,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      maxWidth: 430,
                      maxHeight: 560,
                    ),
                    child: Stack(
                      children: [
                        Positioned.fill(child: widget.background),
                        Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: compact ? 27 : 32,
                            vertical: tiny
                                ? 6
                                : compact
                                ? 20
                                : 32,
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(
                                child: SingleChildScrollView(
                                  physics: const ClampingScrollPhysics(),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      if (!compact || _inset == 0) ...[
                                        Text(
                                          widget.editing ? '编辑任务' : '添加任务',
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                            fontSize: compact ? 20 : 25,
                                            fontWeight: FontWeight.w900,
                                            color: const Color(0xFF4D3623),
                                          ),
                                        ),
                                        SizedBox(height: compact ? 8 : 18),
                                      ] else
                                        const SizedBox(height: 8),
                                      _input(
                                        '任务名',
                                        _title,
                                        _titleFocus,
                                        '整理玩具',
                                        _titleError,
                                      ),
                                      SizedBox(height: compact ? 12 : 18),
                                      _input(
                                        '任务分值',
                                        _points,
                                        _pointsFocus,
                                        '10',
                                        _pointsError,
                                        numeric: true,
                                      ),
                                      if (widget.editing)
                                        Center(
                                          child: TextButton.icon(
                                            onPressed: _saving
                                                ? null
                                                : () => Navigator.of(
                                                    context,
                                                  ).pop(TaskEditOutcome.delete),
                                            icon: Image.asset(
                                              'assets/images/ui/task_delete/trash.webp',
                                              width: 23,
                                              height: 26,
                                            ),
                                            style: TextButton.styleFrom(
                                              foregroundColor: const Color(
                                                0xff98362D,
                                              ),
                                              enableFeedback: false,
                                            ),
                                            label: const Text('删除任务'),
                                          ),
                                        ),
                                      if (tiny) save,
                                    ],
                                  ),
                                ),
                              ),
                              if (!tiny) save,
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _actions() => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (_saveError != null)
        Semantics(
          liveRegion: true,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 46),
            child: SingleChildScrollView(
              child: Text(
                _saveError!,
                style: const TextStyle(
                  inherit: false,
                  fontFamily: 'sans-serif',
                  fontSize: 14,
                  color: Color(0xff952D20),
                ),
              ),
            ),
          ),
        ),
      const SizedBox(height: 8),
      Row(
        children: [
          Expanded(
            flex: 2,
            child: PickStarPetButton(
              variant: PickStarPetButtonVariant.secondary,
              onPressed: _saving ? null : () => Navigator.of(context).pop(),
              label: '取消',
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            flex: 3,
            child: PickStarPetButton(
              onPressed: _saving
                  ? null
                  : _reviewOnly
                  ? () => Navigator.of(context).pop()
                  : _submit,
              label: _saving
                  ? '正在保存…'
                  : _reviewOnly
                  ? '回清单核对'
                  : widget.editing
                  ? '保存修改'
                  : '创建任务',
            ),
          ),
        ],
      ),
    ],
  );

  Widget _input(
    String label,
    TextEditingController controller,
    FocusNode focus,
    String hint,
    String? error, {
    bool numeric = false,
  }) {
    const ink = Color(0xff4d3623);
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(16),
      borderSide: const BorderSide(color: Color(0xff856040), width: 1.5),
    );
    return TextField(
      controller: controller,
      focusNode: focus,
      readOnly: _saving,
      onChanged: _clearError,
      maxLength: numeric ? null : 200,
      keyboardType: numeric ? TextInputType.number : TextInputType.text,
      textInputAction: numeric ? TextInputAction.done : TextInputAction.next,
      inputFormatters: numeric
          ? [
              TextInputFormatter.withFunction(
                (old, next) =>
                    RegExp(r'^-?[0-9]*$').hasMatch(next.text) ? next : old,
              ),
            ]
          : null,
      style: const TextStyle(
        inherit: false,
        fontFamily: 'sans-serif',
        textBaseline: TextBaseline.alphabetic,
        color: ink,
        fontSize: 17,
        fontWeight: FontWeight.w600,
      ),
      cursorColor: ink,
      decoration: InputDecoration(
        counterText: '',
        labelText: label,
        labelStyle: const TextStyle(color: ink, fontWeight: FontWeight.w700),
        floatingLabelBehavior: FloatingLabelBehavior.always,
        hintText: hint,
        hintStyle: const TextStyle(color: Color(0xff76563C)),
        filled: true,
        fillColor: const Color(0xfffff8E8),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 14,
        ),
        errorText: error,
        errorMaxLines: 2,
        errorStyle: const TextStyle(color: Color(0xff952D20)),
        border: border,
        enabledBorder: border,
        focusedBorder: border.copyWith(
          borderSide: const BorderSide(color: ink, width: 1.9),
        ),
      ),
    );
  }
}
