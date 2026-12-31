import 'package:flutter/material.dart';

import '../../services/personal_service.dart';
import 'personal_theme.dart';
import 'piglet.dart';

typedef AdoptionChoice = ({String name, String? goal, bool repeatDaily});

Future<void> chooseAdoption(
  BuildContext context,
  List<String> starterGoals, {
  String coat = 'rose',
  required Future<void> Function(AdoptionChoice) onAdopt,
}) async {
  final failure = await showDialog<(Object, StackTrace)>(
    useRootNavigator: false,
    context: context,
    animationStyle: MediaQuery.disableAnimationsOf(context)
        ? AnimationStyle.noAnimation
        : null,
    builder: (_) => _AdoptionDialog(
      starterGoals: starterGoals,
      coat: coat,
      onAdopt: onAdopt,
    ),
  );
  if (failure != null) Error.throwWithStackTrace(failure.$1, failure.$2);
}

class _AdoptionDialog extends StatefulWidget {
  const _AdoptionDialog({
    required this.starterGoals,
    required this.coat,
    required this.onAdopt,
  });

  final String coat;
  final List<String> starterGoals;
  final Future<void> Function(AdoptionChoice) onAdopt;

  @override
  State<_AdoptionDialog> createState() => _AdoptionDialogState();
}

class _AdoptionDialogState extends State<_AdoptionDialog> {
  static const nickname = PersonalInput.name;
  static const title = PersonalInput.title;
  final nameField = GlobalKey();
  final goalField = GlobalKey();
  String name = '星芽';
  String? selected;
  bool writing = false;
  String custom = '';
  bool repeatDaily = false;
  bool saving = false;
  String? nameError, goalError, failure;
  AdoptionChoice? submitted;
  bool get editable => submitted == null;
  bool get valid =>
      nickname.error(name) == null && (!writing || title.error(custom) == null);
  late final suggestions = widget.starterGoals
      .map(title.normalize)
      .where((goal) => title.error(goal) == null)
      .toSet()
      .take(3);

  void choose(String? suggestion) {
    FocusScope.of(context).unfocus();
    setState(() {
      repeatDaily = false;
      failure = null;
      goalError = null;
      writing = suggestion == null && !writing;
      selected = selected == suggestion ? null : suggestion;
    });
  }

  Future<void> submit() async {
    if (saving || !valid) return;
    FocusScope.of(context).unfocus();
    final retry = submitted != null;
    // A delayed response may arrive after the server has created this pet.
    // Retries must describe the exact same name, goal and recurrence.
    submitted ??= (
      name: nickname.normalize(name),
      goal: writing ? title.normalize(custom) : selected,
      repeatDaily: repeatDaily,
    );
    setState(() {
      saving = true;
      nameError = null;
      goalError = null;
      failure = null;
    });
    try {
      await widget.onAdopt(submitted!);
      if (mounted) Navigator.pop(context);
    } catch (error, stack) {
      if (!mounted) return;
      if (isPersonalValidationFailure(error) && !retry) {
        setState(() {
          saving = false;
          submitted = null;
          nameError = personalFieldError(error, nickname);
          goalError = personalFieldError(error, title);
          if (goalError != null && selected != null) {
            custom = selected!;
            selected = null;
            writing = true;
          }
          if (nameError == null && (!writing || goalError == null)) {
            failure = personalError(error);
          }
        });
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          final target = nameError != null ? nameField : goalField;
          if (target.currentContext case final field?) {
            Scrollable.ensureVisible(field, alignment: 0.5);
          }
        });
        return;
      }
      if (!isPersonalConnectionFailure(error)) {
        Navigator.pop(context, (error, stack));
        return;
      }
      setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tones = PersonalSurfaces.of(context);
    final waiting = !editable && !saving;
    return PopScope(
      canPop: !saving,
      child: Dialog(
        backgroundColor: tones.surface,
        clipBehavior: Clip.antiAlias,
        insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
        constraints: const BoxConstraints(maxWidth: 448),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _Welcome(coat: widget.coat),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 22, 20, 12),
                      child: waiting ? _receipt(submitted!) : _form(),
                    ),
                  ],
                ),
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 16, 16),
              child: Row(
                children: [
                  Expanded(
                    flex: waiting ? 1 : 2,
                    child: TextButton(
                      onPressed: saving ? null : () => Navigator.pop(context),
                      child: Text(
                        waiting ? '返回首页' : '取消',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: waiting ? 1 : 3,
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 10,
                        ),
                      ),
                      onPressed: saving || !valid ? null : submit,
                      child: Text(
                        saving
                            ? '领养中…'
                            : waiting
                            ? '重试领养'
                            : '确定',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _receipt(AdoptionChoice choice) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Semantics(
        liveRegion: true,
        child: const Text('还没收到领养结果。可以原样重试，也可以返回首页查看。'),
      ),
      const SizedBox(height: 14),
      Text(choice.name, style: Theme.of(context).textTheme.titleLarge),
      if (choice.goal case final goal?)
        Text('$goal · ${choice.repeatDaily ? '每天重复' : '只做一次'}'),
    ],
  );

  Widget _form() {
    final tones = PersonalSurfaces.of(context);
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextFormField(
          key: nameField,
          initialValue: name,
          readOnly: !editable,
          textInputAction: TextInputAction.done,
          decoration: personalFieldDecoration(context, labelText: '伙伴名字')
              .copyWith(
                counterText: nickname.counter(name),
                errorText: nickname.error(name) ?? nameError,
                errorMaxLines: 8,
                floatingLabelBehavior: FloatingLabelBehavior.always,
              ),
          onChanged: (value) => setState(() {
            name = value;
            nameError = null;
            failure = null;
          }),
        ),
        const SizedBox(height: 20),
        Text(
          '第一件小事（可选）',
          style: text.titleMedium?.copyWith(fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 4),
        Text('选一件今天想做的，也可以稍后再选。', style: TextStyle(color: tones.muted)),
        const SizedBox(height: 10),
        for (final goal in suggestions) _option(goal),
        _option(null),
        if (writing)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: TextFormField(
              key: goalField,
              autofocus: editable,
              readOnly: !editable,
              initialValue: custom,
              minLines: 1,
              maxLines: 3,
              textInputAction: TextInputAction.done,
              decoration: personalFieldDecoration(context, labelText: '我的小事')
                  .copyWith(
                    floatingLabelBehavior: FloatingLabelBehavior.always,
                    counterText: title.counter(custom),
                    errorText:
                        (custom.isEmpty ? null : title.error(custom)) ??
                        goalError,
                    errorMaxLines: 8,
                  ),
              onChanged: (value) => setState(() {
                custom = value;
                goalError = null;
                failure = null;
              }),
            ),
          ),
        if (selected != null || writing)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('每天重复'),
            subtitle: repeatDaily ? null : const Text('只做一次'),
            value: repeatDaily,
            onChanged: editable
                ? (value) => setState(() => repeatDaily = value)
                : null,
          ),
        if (failure != null) Semantics(liveRegion: true, child: Text(failure!)),
      ],
    );
  }

  Widget _option(String? goal) {
    final tones = PersonalSurfaces.of(context);
    final active = goal == null ? writing : goal == selected;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Semantics(
        selected: active,
        button: true,
        child: Material(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: active ? tones.pine : tones.line),
          ),
          color: active ? tones.sage : tones.surface,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: editable ? () => choose(goal) : null,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 50),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    Icon(
                      active
                          ? Icons.check_circle_rounded
                          : goal == null
                          ? Icons.add_rounded
                          : Icons.circle_outlined,
                      color: active || goal == null
                          ? tones.pine
                          : const Color(0xff93b2a9),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        goal ?? '自己写一件',
                        style: TextStyle(
                          fontSize: 16,
                          color: active || goal == null
                              ? tones.pine
                              : PersonalPalette.ink,
                          fontWeight: active || goal == null
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Welcome extends StatelessWidget {
  const _Welcome({required this.coat});

  final String coat;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xffc7efff), Color(0xffecfbde)],
        ),
      ),
      child: Stack(
        children: [
          const Positioned(
            left: 8,
            top: 10,
            child: Icon(
              Icons.auto_awesome_rounded,
              color: Colors.white,
              size: 29,
            ),
          ),
          const Positioned(
            right: 18,
            bottom: 10,
            child: Icon(
              Icons.auto_awesome_rounded,
              color: Colors.white,
              size: 24,
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 20, 14),
            child: Row(
              children: [
                Piglet(size: 100, coat: coat, happy: true, animate: false),
                const SizedBox(width: 12),
                Expanded(
                  child: Semantics(
                    header: true,
                    namesRoute: true,
                    child: const Text(
                      '给小猪取个名字',
                      style: TextStyle(
                        fontSize: 23,
                        height: 1.3,
                        fontWeight: FontWeight.w800,
                        color: PersonalPalette.ink,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
