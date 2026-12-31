import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api_error_helper.dart';
import '../../../core/ui/sprite_atlas.dart';
import '../../../models/pet_artwork.dart';
import '../../../providers/auth_provider.dart';
import '../../../providers/family_creation_provider.dart';
import '../../../services/family_service.dart';
import '../../../widgets/app_modal_shell.dart';
import '../../../widgets/pickstarpet_button.dart';
import '../../home/task_panel_sprite_catalog.dart';
import '../widgets/family_sprite_slice.dart';

class AddMemberFlowResult {
  const AddMemberFlowResult({
    required this.nickname,
    required this.petType,
    required this.petName,
  });

  final String nickname;
  final String petType;
  final String petName;
}

class SelectPetFlowResult {
  const SelectPetFlowResult({required this.petType, required this.petName});

  final String petType;
  final String petName;
}

typedef FamilyEditorOwner = ({int? actor, int? family});

Widget _guardEditor(FamilyEditorOwner? owner, Widget editor) {
  if (owner == null) return editor;
  return Consumer(
    builder: (context, ref, _) {
      ref.listen(
        authProvider.select(
          (s) => (s.user?.id, s.user?.familyId, s.user?.isAdmin),
        ),
        (_, current) {
          if (current == (owner.actor, owner.family, true)) return;
          final route = ModalRoute.of(context);
          if (route != null && route.isActive) {
            Navigator.of(context).removeRoute(route);
          }
        },
      );
      return editor;
    },
  );
}

Future<AddMemberFlowResult?> showAddMemberFlowDialog(
  BuildContext context, {
  FamilyEditorOwner? owner,
  FamilyCreationDraft? creation,
  Future<bool> Function(AddMemberFlowResult)? onSave,
}) {
  return showDialog<AddMemberFlowResult>(
    context: context,
    barrierColor: const Color(0x4D5A3A21),
    builder: (_) => _guardEditor(
      owner,
      AddMemberFlowDialog(creation: creation, onSave: onSave),
    ),
  );
}

final _petOptions = [
  for (final type in selectablePetTypes)
    (
      type: type,
      label: petTypeLabel(type),
      avatar: AssetImage(
        petAvatarAssetPath(
          type,
          deterministicPetPoseIndex(type, type.hashCode),
        ),
      ),
    ),
];

Future<void> precacheAddMemberFlowAssets(BuildContext context) async {
  final assets = [
    const AssetImage(FamilyPopupAssets.mainPanel),
    const AssetImage(FamilyPopupAssets.mainPanelOutline),
    const AssetImage(FamilyPopupAssets.closeButton),
    const AssetImage(FamilyPopupAssets.cardPanel),
    AssetImage(TaskListSheetSpriteCatalog.atlasAsset.imageAsset),
    AssetImage(TaskEditorSheetSpriteCatalog.atlasAsset.imageAsset),
    for (final pet in _petOptions) pet.avatar,
  ];
  await Future.wait(assets.map((asset) => precacheImage(asset, context)));
}

Future<SelectPetFlowResult?> showSelectPetFlowDialog(
  BuildContext context, {
  required String memberName,
  FamilyEditorOwner? owner,
  Future<void> Function(SelectPetFlowResult)? onSave,
}) {
  return showDialog<SelectPetFlowResult>(
    context: context,
    barrierColor: const Color(0x4D5A3A21),
    builder: (_) => _guardEditor(
      owner,
      SelectPetFlowDialog(memberName: memberName, onSave: onSave),
    ),
  );
}

class AddMemberFlowDialog extends StatefulWidget {
  const AddMemberFlowDialog({super.key, this.creation, this.onSave});
  final FamilyCreationDraft? creation;
  final Future<bool> Function(AddMemberFlowResult)? onSave;

  @override
  State<AddMemberFlowDialog> createState() => _MemberPetDialogState();
}

class SelectPetFlowDialog extends StatefulWidget {
  const SelectPetFlowDialog({super.key, required this.memberName, this.onSave});
  final Future<void> Function(SelectPetFlowResult)? onSave;

  final String memberName;

  @override
  State<SelectPetFlowDialog> createState() => _MemberPetDialogState();
}

class _MemberPetDialogState<T extends StatefulWidget> extends State<T> {
  String? get _memberName => switch (widget) {
    SelectPetFlowDialog(:final memberName) => memberName,
    _ => null,
  };
  bool get _addingMember => _memberName == null;
  FamilyCreationDraft? get _creation => switch (widget) {
    AddMemberFlowDialog(:final creation) => creation,
    _ => null,
  };

  bool _saving = false;
  bool _reviewOnly = false;
  String? _saveError;
  final _saveFailure = GlobalKey();
  final _nicknameField = GlobalKey();
  final _petNameField = GlobalKey();
  final _petNameFocusNode = FocusNode();
  late final _nicknameController = _addingMember
      ? TextEditingController()
      : null;
  late final _nicknameFocusNode = _addingMember ? FocusNode() : null;
  late final _petNameController = TextEditingController(
    text: _addingMember ? null : petTypeLabel(_selectedPetType),
  );
  String _selectedPetType = selectablePetTypes.first;
  String? _nicknameError;
  String? _petNameError;
  double _keyboardInset = 0;

  @override
  void initState() {
    super.initState();
    _petNameFocusNode.addListener(_revealFocusedField);
    _nicknameFocusNode?.addListener(_revealFocusedField);
    if (_addingMember) {
      Future<void>.delayed(const Duration(milliseconds: 240), () {
        if (mounted) _nicknameFocusNode?.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _nicknameController?.dispose();
    _nicknameFocusNode?.dispose();
    _petNameController.dispose();
    _petNameFocusNode.dispose();
    super.dispose();
  }

  void _selectPetType(String petType) {
    final name = _petNameController.text.trim();
    setState(() {
      if (name.isEmpty || name == petTypeLabel(_selectedPetType)) {
        final label = petTypeLabel(petType);
        _petNameController.value = TextEditingValue(
          text: label,
          selection: TextSelection.collapsed(offset: label.length),
        );
        _petNameError = null;
      }
      _selectedPetType = petType;
    });
  }

  Future<void> _submit() async {
    if (_saving || _reviewOnly || ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    final nickname = _nicknameController?.text.trim();
    final petName = _petNameController.text.trim();
    if (nickname == '' || petName.isEmpty) {
      setState(() {
        _nicknameError = nickname == '' ? '成员昵称不能为空' : null;
        _petNameError = petName.isEmpty ? '宠物名字不能为空' : null;
      });
      final focus = nickname == '' ? _nicknameFocusNode : _petNameFocusNode;
      focus?.requestFocus();
      _revealFocusedField(force: true);
      return;
    }

    if (widget case SelectPetFlowDialog(:final onSave)) {
      await _save<SelectPetFlowResult>(
        SelectPetFlowResult(petType: _selectedPetType, petName: petName),
        onSave == null
            ? null
            : (result) async {
                await onSave(result);
                return true;
              },
      );
    } else {
      await _save(
        AddMemberFlowResult(
          nickname: nickname!,
          petType: _selectedPetType,
          petName: petName,
        ),
        (widget as AddMemberFlowDialog).onSave,
      );
    }
  }

  Future<void> _save<R extends Object>(
    R result,
    Future<bool> Function(R)? save,
  ) async {
    if (save != null) {
      FocusScope.of(context).unfocus();
      setState(() {
        _saving = true;
        _saveError = null;
      });
      try {
        if (!await save(result)) {
          if (!mounted) return;
          if (_creation?.reviewRequested == true) {
            Navigator.of(context).pop();
            return;
          }
          setState(() {
            _saving = false;
            _reviewOnly = _creation?.requiresReview == true;
          });
          return;
        }
      } catch (error) {
        debugPrint('保存家庭成员或宠物失败：${error.runtimeType}');
        if (!mounted) return;
        final message = friendlyApiErrorMessage(
          error,
          fallbackMessage: '请稍后重试',
        );
        setState(() {
          _saving = false;
          _reviewOnly = _creation?.requiresReview == true;
          _saveError = _reviewOnly
              ? '暂未收到确认，请先核对成员清单'
              : FamilyService.saveUnconfirmed(error)
              ? _addingMember
                    ? '暂未收到确认，可重试或返回核对'
                    : '暂未收到确认，请先核对家庭成员'
              : '未保存 · $message';
        });
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final failure = _saveFailure.currentContext;
          if (failure != null && failure.mounted) {
            Scrollable.ensureVisible(failure);
          }
        });
        return;
      }
    }
    if (!mounted) return;
    final route = ModalRoute.of(context);
    if (route == null || !route.isActive) return;
    if (route.isCurrent) {
      Navigator.of(context).pop(result);
    } else {
      Navigator.of(context).removeRoute(route);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final previousInset = _keyboardInset;
    _keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
    if (_keyboardInset != previousInset) _revealFocusedField();
  }

  void _revealFocusedField({bool force = false}) {
    if (_keyboardInset == 0 && !force) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final nicknameFocused = _nicknameFocusNode?.hasFocus ?? false;
      final focus = nicknameFocused ? _nicknameFocusNode : _petNameFocusNode;
      if (focus == null || !focus.hasFocus) return;
      // Include validation text below the editable rectangle.
      final field =
          (nicknameFocused ? _nicknameField : _petNameField).currentContext;
      if (field == null || !field.mounted) return;
      Scrollable.ensureVisible(field, alignment: nicknameFocused ? .9 : .5);
    });
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: AbsorbPointer(
      absorbing: _saving,
      child: LayoutBuilder(builder: _buildDialog),
    ),
  );

  Widget _buildDialog(BuildContext context, BoxConstraints constraints) {
    final viewportHeight = MediaQuery.sizeOf(context).height;
    final keyboardOpen = _keyboardInset > 0;
    final dense = viewportHeight < 900;
    final dialogWidth = dense ? 388.0 : 420.0;
    final heightFraction = dense && viewportHeight >= 600 ? 0.84 : 0.88;
    final availableHeight = constraints.maxHeight - _keyboardInset;
    final scrollTitle =
        availableHeight < 270 ||
        (availableHeight < 360 &&
            MediaQuery.textScalerOf(context).scale(16) > 20);
    final pinActions = availableHeight >= 180;
    final contentPadding = dense
        ? const EdgeInsets.symmetric(horizontal: 16, vertical: 24)
        : const EdgeInsets.fromLTRB(22, 30, 22, 28);
    final padding = EdgeInsets.symmetric(
      horizontal: PickStarPetDialogGutter.large,
      vertical: scrollTitle ? 4 : 14,
    );
    final maxDialogHeight = math.max(
      0.0,
      math.min(
        viewportHeight * heightFraction,
        availableHeight - padding.vertical,
      ),
    );
    final heading = [
      Center(
        child: _DialogTitle(dense: dense, memberName: _memberName?.trim()),
      ),
      SizedBox(height: dense ? 8 : 18),
    ];

    return Dialog(
      backgroundColor: Colors.transparent,
      // 标题位置和可用高度须在同一帧跟随系统键盘变化。
      insetAnimationDuration: Duration.zero,
      insetPadding: padding,
      constraints: BoxConstraints(
        maxWidth: dialogWidth,
        maxHeight: maxDialogHeight,
      ),
      child: SizedBox(
        key: _addingMember
            ? const Key('family_add_member_panel')
            : const Key('family_select_pet_panel'),
        width: dialogWidth,
        height: keyboardOpen ? maxDialogHeight : null,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            _FamilyPageDialogBackground(
              child: Padding(
                padding: scrollTitle
                    ? EdgeInsets.symmetric(
                        horizontal: 16,
                        // Leave the transparent margin outside the scrollable form.
                        vertical: pinActions ? maxDialogHeight * .05 : 0,
                      )
                    : contentPadding,
                child: Column(
                  mainAxisSize: keyboardOpen
                      ? MainAxisSize.max
                      : MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (!scrollTitle) ...heading,
                    Flexible(
                      child: _buildForm(
                        dense,
                        scrollTitle ? heading : const [],
                        pinActions,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (_addingMember && !_saving)
              Positioned(
                top: 6,
                right: 8,
                child: _DialogCloseButton(
                  key: const Key('family_add_member_close_button'),
                  dense: dense,
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildForm(bool dense, List<Widget> heading, bool pinActions) {
    final actions = Padding(
      padding: EdgeInsets.symmetric(vertical: dense ? 6 : 8),
      child: Center(child: _buildActions(dense)),
    );
    return Column(
      key: _addingMember
          ? const Key('family_add_member_content_scroll')
          : const Key('family_select_pet_content_scroll'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: SingleChildScrollView(
            physics: const ClampingScrollPhysics(),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ...heading,
                if (_addingMember) ...[
                  _SectionLabel(text: '成员名称', dense: dense),
                  SizedBox(height: dense ? 5 : 8),
                  _DialogFormControl(
                    key: _nicknameField,
                    dense: dense,
                    child: TextField(
                      key: const Key('family_add_member_nickname_field'),
                      controller: _nicknameController,
                      maxLength: 20,
                      focusNode: _nicknameFocusNode,
                      textInputAction: TextInputAction.next,
                      style: _addMemberInputTextStyle,
                      onChanged: (_) {
                        if (_nicknameError != null) {
                          setState(() => _nicknameError = null);
                        }
                      },
                      decoration: _addMemberInputDecoration(
                        dense: dense,
                        hintText: '小宝',
                        errorText: _nicknameError,
                      ),
                    ),
                  ),
                  _DashedDivider(dense: dense),
                  _SectionLabel(text: '选择宠物', dense: dense),
                  SizedBox(height: dense ? 6 : 10),
                ],
                _PetOptionGrid(
                  dense: dense,
                  selectedPetType: _selectedPetType,
                  onSelect: _selectPetType,
                ),
                SizedBox(height: dense ? 12 : 18),
                _DashedDivider(dense: dense),
                _SectionLabel(text: '宠物名字', dense: dense),
                SizedBox(height: dense ? 5 : 8),
                _DialogFormControl(
                  key: _petNameField,
                  dense: dense,
                  child: TextField(
                    key: _addingMember
                        ? const Key('family_add_member_pet_name_field')
                        : const Key('family_select_pet_name_field'),
                    controller: _petNameController,
                    focusNode: _petNameFocusNode,
                    maxLength: 20,
                    autofocus: !_addingMember,
                    textInputAction: TextInputAction.done,
                    style: _addMemberInputTextStyle,
                    onChanged: (_) {
                      if (_petNameError != null) {
                        setState(() => _petNameError = null);
                      }
                    },
                    onSubmitted: (_) => _submit(),
                    decoration: _addMemberInputDecoration(
                      dense: dense,
                      hintText: '团团',
                      errorText: _petNameError,
                    ),
                  ),
                ),
                if (_saveError case final message?)
                  Semantics(
                    key: _saveFailure,
                    liveRegion: true,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        message,
                        style: const TextStyle(
                          color: Color(0xff952D20),
                          fontFamily: 'sans-serif',
                          fontSize: 14,
                        ),
                      ),
                    ),
                  ),
                if (!pinActions) actions,
              ],
            ),
          ),
        ),
        if (pinActions) actions,
      ],
    );
  }

  Widget _buildActions(bool dense) {
    final cancelWidth = _addingMember
        ? (dense ? 96 : 112)
        : (dense ? 126 : 148);
    final submitWidth = dense ? 150 : 174;
    final height = dense ? 42.0 : 50.0;
    final submit = PickStarPetButton(
      key: _addingMember
          ? const Key('family_add_member_submit_button')
          : const Key('family_select_pet_submit_button'),
      width: submitWidth.toDouble(),
      height: height,
      label: _saving
          ? '保存中…'
          : _reviewOnly
          ? '回清单核对'
          : (_addingMember ? '确认添加' : '确认领养'),
      onPressed: _saving
          ? null
          : _reviewOnly
          ? () => Navigator.of(context).pop()
          : _submit,
    );

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          flex: cancelWidth,
          child: PickStarPetButton(
            width: cancelWidth.toDouble(),
            height: height,
            label: _addingMember ? '取消' : '稍后选择',
            variant: PickStarPetButtonVariant.secondary,
            onPressed: _saving ? null : () => Navigator.of(context).pop(),
          ),
        ),
        SizedBox(width: dense ? 10 : 12),
        Flexible(flex: submitWidth, child: submit),
      ],
    );
  }
}

class _AddMemberPalette {
  const _AddMemberPalette._();

  static const ink = Color(0xFF5A3A21);
  static const line = Color(0xFF9B7A5C);
  static const mutedLine = Color(0xFFE3CBAE);
  static const error = Color(0xFFB0483D);
}

class _FamilyPageDialogBackground extends StatelessWidget {
  const _FamilyPageDialogBackground({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.passthrough,
      children: [
        Positioned.fill(
          child: Image.asset(
            FamilyPopupAssets.mainPanel,
            fit: BoxFit.fill,
            filterQuality: FilterQuality.medium,
            isAntiAlias: true,
          ),
        ),
        Positioned.fill(
          child: IgnorePointer(
            child: Image.asset(
              FamilyPopupAssets.mainPanelOutline,
              fit: BoxFit.fill,
              filterQuality: FilterQuality.medium,
              isAntiAlias: true,
            ),
          ),
        ),
        child,
      ],
    );
  }
}

class _DialogFormControl extends StatelessWidget {
  const _DialogFormControl({
    super.key,
    required this.dense,
    required this.child,
  });

  final bool dense;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(left: _dialogFormLeadingInset(dense)),
      child: Align(
        alignment: Alignment.centerLeft,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: dense ? 272 : 292),
          child: child,
        ),
      ),
    );
  }
}

double _dialogFormLeadingInset(bool dense) => dense ? 8 : 12;

const TextStyle _addMemberInputTextStyle = TextStyle(
  color: _AddMemberPalette.ink,
  fontSize: 17,
  fontWeight: FontWeight.w800,
);

InputDecoration _addMemberInputDecoration({
  required bool dense,
  required String hintText,
  required String? errorText,
}) {
  final borderRadius = BorderRadius.circular(18);

  return InputDecoration(
    hintText: hintText,
    errorText: errorText,
    errorMaxLines: 2,
    counterText: '',
    isDense: true,
    hintStyle: TextStyle(
      color: const Color(0xff78583F),
      fontSize: dense ? 15 : 16,
      fontWeight: FontWeight.w900,
    ),
    errorStyle: const TextStyle(
      color: _AddMemberPalette.error,
      fontSize: 12,
      fontWeight: FontWeight.w800,
    ),
    filled: true,
    fillColor: const Color(0xFFFFFCF7),
    contentPadding: EdgeInsets.symmetric(
      horizontal: dense ? 15 : 17,
      vertical: dense ? 10 : 14,
    ),
    border: OutlineInputBorder(
      borderRadius: borderRadius,
      borderSide: const BorderSide(color: _AddMemberPalette.line, width: 1.6),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: borderRadius,
      borderSide: const BorderSide(color: _AddMemberPalette.line, width: 1.6),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: borderRadius,
      borderSide: const BorderSide(color: _AddMemberPalette.line, width: 1.8),
    ),
    errorBorder: OutlineInputBorder(
      borderRadius: borderRadius,
      borderSide: const BorderSide(color: _AddMemberPalette.error, width: 1.6),
    ),
    focusedErrorBorder: OutlineInputBorder(
      borderRadius: borderRadius,
      borderSide: const BorderSide(color: _AddMemberPalette.error, width: 1.8),
    ),
  );
}

class _DialogTitle extends StatelessWidget {
  const _DialogTitle({required this.dense, required this.memberName});

  final bool dense;
  final String? memberName;

  @override
  Widget build(BuildContext context) {
    final name = memberName;
    final size = dense ? 24.0 : 28.0;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          name == null ? '添加成员' : '选择宠物',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: _AddMemberPalette.ink,
            fontSize: name == null ? size : size - 1,
            fontWeight: FontWeight.w900,
            height: 1,
          ),
        ),
        if (name != null) ...[
          SizedBox(height: dense ? 5 : 7),
          Text(
            '给 ${name.isEmpty ? '这个成员' : name} 选择一位伙伴',
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: _AddMemberPalette.ink,
              fontSize: dense ? 12 : 13,
              fontWeight: FontWeight.w800,
              height: 1.1,
            ),
          ),
        ],
      ],
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel({required this.text, required this.dense});

  final String text;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(left: _dialogFormLeadingInset(dense)),
      child: Text(
        text,
        style: TextStyle(
          color: _AddMemberPalette.ink,
          fontSize: dense ? 16 : 18,
          fontWeight: FontWeight.w900,
          height: 1.1,
        ),
      ),
    );
  }
}

class _PetOptionGrid extends StatelessWidget {
  const _PetOptionGrid({
    required this.dense,
    required this.selectedPetType,
    required this.onSelect,
  });

  final bool dense;
  final String selectedPetType;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final spacing = constraints.maxWidth < 300 ? 7.0 : 8.0;
        final cardWidth = ((constraints.maxWidth - spacing * 2) / 3)
            .clamp(64.0, dense ? 78.0 : 84.0)
            .toDouble();

        return SizedBox(
          width: double.infinity,
          child: Wrap(
            alignment: WrapAlignment.center,
            spacing: spacing,
            runSpacing: dense ? 7 : 9,
            children: [
              for (final pet in _petOptions)
                _PetOptionCard(
                  width: cardWidth,
                  height: dense ? 68 : 78,
                  pet: pet,
                  selected: selectedPetType == pet.type,
                  onTap: () => onSelect(pet.type),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _PetOptionCard extends StatelessWidget {
  const _PetOptionCard({
    required this.width,
    required this.height,
    required this.pet,
    required this.selected,
    required this.onTap,
  });

  final double width;
  final double height;
  final ({String type, String label, AssetImage avatar}) pet;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: '选择${pet.label}',
      child: GestureDetector(
        key: Key('family_add_member_pet_type_${pet.type}'),
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: width,
          height: height,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              AnimatedContainer(
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                width: width,
                height: height,
                padding: const EdgeInsets.fromLTRB(6, 4, 6, 6),
                decoration: BoxDecoration(
                  image: DecorationImage(
                    image: const AssetImage(FamilyPopupAssets.cardPanel),
                    fit: BoxFit.fill,
                    filterQuality: FilterQuality.medium,
                    colorFilter: selected
                        ? const ColorFilter.mode(
                            Color(0xFFFFDE99),
                            BlendMode.modulate,
                          )
                        : null,
                  ),
                ),
                child: Padding(
                  padding: EdgeInsets.only(top: selected ? 1 : 3),
                  child: Image(
                    image: pet.avatar,
                    fit: BoxFit.contain,
                    filterQuality: FilterQuality.high,
                  ),
                ),
              ),
              if (selected)
                Positioned(
                  top: 0,
                  right: 0,
                  width: 18,
                  height: 18,
                  child: FutureBuilder<SpriteAtlas>(
                    future: TaskListSheetSpriteCatalog.atlasAsset.load(),
                    builder: (context, snapshot) {
                      if (!snapshot.hasData) return const SizedBox.shrink();
                      final sheet = TaskListSheetSpriteCatalog(
                        snapshot.requireData,
                      );
                      return SpriteFrameImage(
                        imageAsset: sheet.imageAsset,
                        sheetSize: sheet.sheetSize,
                        frame: sheet.checkboxChecked,
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DialogCloseButton extends StatelessWidget {
  const _DialogCloseButton({
    super.key,
    required this.dense,
    required this.onPressed,
  });

  final bool dense;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final hitSize = dense ? 44.0 : 48.0;
    final visualSize = dense ? 36.0 : 40.0;

    return Tooltip(
      message: '关闭',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onPressed,
        child: SizedBox(
          width: hitSize,
          height: hitSize,
          child: Center(
            child: Image.asset(
              FamilyPopupAssets.closeButton,
              width: visualSize,
              height: visualSize,
              fit: BoxFit.contain,
              filterQuality: FilterQuality.high,
              isAntiAlias: true,
            ),
          ),
        ),
      ),
    );
  }
}

class _DashedDivider extends StatelessWidget {
  const _DashedDivider({required this.dense});

  final bool dense;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.symmetric(vertical: dense ? 8 : 16),
      child: SizedBox(
        height: 2,
        width: double.infinity,
        child: const CustomPaint(painter: _DashedDividerPainter()),
      ),
    );
  }
}

class _DashedDividerPainter extends CustomPainter {
  const _DashedDividerPainter();

  @override
  void paint(Canvas canvas, Size size) {
    const dashWidth = 10.0;
    const dashGap = 7.0;
    final paint = Paint()
      ..color = _AddMemberPalette.mutedLine
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 2;

    var startX = 0.0;
    final y = size.height / 2;
    while (startX < size.width) {
      final endX = (startX + dashWidth).clamp(0.0, size.width);
      canvas.drawLine(Offset(startX, y), Offset(endX, y), paint);
      startX += dashWidth + dashGap;
    }
  }

  @override
  bool shouldRepaint(covariant _DashedDividerPainter oldDelegate) => false;
}
