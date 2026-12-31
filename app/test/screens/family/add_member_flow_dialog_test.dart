import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/models/pet_artwork.dart';
import 'package:pickstarpet/screens/family/dialogs/add_member_flow_dialog.dart';
import 'package:pickstarpet/widgets/pickstarpet_button.dart';

void main() {
  final nickname = find.byKey(const Key('family_add_member_nickname_field'));
  final petName = find.byKey(const Key('family_add_member_pet_name_field'));
  final adoptionName = find.byKey(const Key('family_select_pet_name_field'));
  final dog = find.byKey(const Key('family_add_member_pet_type_dog'));
  final cat = find.byKey(const Key('family_add_member_pet_type_cat'));
  final submit = find.byKey(const Key('family_add_member_submit_button'));
  final scroll = find.byKey(const Key('family_add_member_content_scroll'));
  final panel = find.byKey(const Key('family_add_member_panel'));
  final adopt = find.byKey(const Key('family_select_pet_submit_button'));
  final close = find.byKey(const Key('family_add_member_close_button'));
  final cancel = find.widgetWithText(PickStarPetButton, '取消');

  for (final adding in [true, false]) {
    testWidgets('大字和软键盘下可纠错也可稍后选择，添加成员=$adding', (tester) async {
      _setSurface(tester, const Size(360, 640));
      tester.view.padding = const FakeViewPadding(top: 24);
      addTearDown(tester.view.resetPadding);
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      Object? result;
      await _open(tester, (context) async {
        result = adding
            ? await showAddMemberFlowDialog(context)
            : await showSelectPetFlowDialog(context, memberName: '小雨');
      });
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      final field = adding ? nickname : adoptionName;
      final primary = adding ? submit : adopt;
      final leave = adding ? cancel : find.text('稍后选择');
      await tester.enterText(field, '');
      await tester.pumpAndSettle();
      expect(primary.hitTestable(), findsOneWidget);
      expect(tester.getRect(primary).bottom, lessThanOrEqualTo(340));
      await tester.tap(primary);
      await tester.pumpAndSettle();
      final error = find.text(adding ? '成员昵称不能为空' : '宠物名字不能为空');
      expect(error, findsOneWidget);
      final bounds = tester.getRect(error);
      final frame = tester.getRect(
        adding ? panel : find.byKey(const Key('family_select_pet_panel')),
      );
      // The hand-painted outline has clear margins at the top and bottom.
      final clearMargin = frame.height * .04;
      expect(
        tester.getRect(primary).bottom,
        lessThanOrEqualTo(frame.bottom - clearMargin),
      );
      if (adding) {
        expect(
          tester.getRect(find.text('添加成员')).top,
          greaterThanOrEqualTo(frame.top + clearMargin),
        );
      }
      expect(bounds.bottom, lessThanOrEqualTo(tester.getRect(primary).top));
      expect(bounds.top, greaterThanOrEqualTo(24));
      expect(field.hitTestable(), findsOneWidget);
      expect(primary.hitTestable(), findsOneWidget);
      expect(leave.hitTestable(), findsOneWidget);
      await tester.tap(leave);
      await tester.pumpAndSettle();
      expect(primary, findsNothing);
      expect(result, isNull);
      expect(tester.takeException(), isNull);
    });
  }

  for (final size in const [
    Size(280, 568),
    Size(320, 568),
    Size(568, 320),
    Size(390, 844),
  ]) {
    testWidgets('focus follows the keyboard and Next at $size', (tester) async {
      _setSurface(tester, size);
      tester.view.padding = const FakeViewPadding(top: 24);
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.view.resetViewInsets);
      await _open(tester);

      void checkFocus(Finder field) {
        final input = find.descendant(
          of: field,
          matching: find.byType(EditableText),
        );
        expect(tester.widget<EditableText>(input).focusNode.hasFocus, isTrue);
        expect(field.hitTestable(), findsOneWidget);
        final viewport = tester.getRect(scroll);
        expect(
          tester.getRect(field).top,
          greaterThanOrEqualTo(viewport.top - 0.01),
        );
        expect(
          tester.getRect(field).bottom,
          lessThanOrEqualTo(viewport.bottom + 0.01),
        );
      }

      checkFocus(nickname);
      tester.view.viewInsets = const FakeViewPadding(bottom: 140);
      await tester.pump();
      final landscape = size.width > size.height;
      tester.view.viewInsets = FakeViewPadding(bottom: landscape ? 220 : 320);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      checkFocus(nickname);
      await _closeAndReopenKeyboard(tester);
      checkFocus(nickname);
      await tester.enterText(nickname, '小宝');
      await tester.testTextInput.receiveAction(TextInputAction.next);
      await tester.pumpAndSettle();
      checkFocus(petName);
      await tester.enterText(petName, '团团');
      await tester.pumpAndSettle();
      if (landscape) {
        await tester.drag(scroll, const Offset(0, -100));
        await tester.pumpAndSettle();
      }
      expect(submit.hitTestable(), findsOneWidget);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(find.byType(AddMemberFlowDialog), findsNothing);
    });
  }

  for (final width in [280.0, 320.0]) {
    testWidgets('add member actions fit at width $width with the keyboard', (
      tester,
    ) async {
      _setSurface(tester, Size(width, 568));
      tester.view.padding = const FakeViewPadding(top: 24);
      addTearDown(tester.view.resetPadding);
      await _open(tester);

      void checkActions() {
        expect(tester.takeException(), isNull);
        expect(cancel.hitTestable(), findsOneWidget);
        expect(submit.hitTestable(), findsOneWidget);
        final viewport = tester.getRect(scroll);
        expect(
          tester.getRect(cancel).left,
          greaterThanOrEqualTo(viewport.left),
        );
        expect(
          tester.getRect(submit).left - tester.getRect(cancel).right,
          closeTo(10, 0.01),
        );
        expect(
          tester.getRect(submit).right,
          lessThanOrEqualTo(viewport.right + 0.01),
        );
        expect(
          tester.getRect(submit).bottom,
          lessThanOrEqualTo(viewport.bottom + 0.01),
        );
      }

      checkActions();
      await tester.enterText(nickname, '小宝');
      await tester.enterText(petName, '团团');
      addTearDown(tester.view.resetViewInsets);
      tester.view.viewInsets = const FakeViewPadding(bottom: 140);
      await tester.pump();
      tester.view.viewInsets = const FakeViewPadding(bottom: 320);
      await tester.pumpAndSettle();

      checkActions();
      expect(petName.hitTestable(), findsOneWidget);
      expect(tester.getRect(submit).bottom, lessThanOrEqualTo(568 - 320));
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(find.byType(AddMemberFlowDialog), findsNothing);
    });
  }

  testWidgets('collects nickname, pet type, and pet name in one dialog', (
    tester,
  ) async {
    AddMemberFlowResult? result;

    await _open(tester, (context) async {
      result = await showAddMemberFlowDialog(context);
    });

    expect(tester.widget<TextField>(nickname).focusNode?.hasFocus, isTrue);
    expect(tester.widget<TextField>(petName).controller?.text, isEmpty);

    await tester.enterText(nickname, '小宝');

    await tester.tap(dog);
    await tester.pumpAndSettle();

    final petNameField = tester.widget<TextField>(petName);
    expect(petNameField.controller?.text, '小狗');

    await tester.enterText(petName, '团团');

    await tester.tap(submit);
    await tester.pumpAndSettle();

    expect(result, isNotNull);
    expect(result?.nickname, '小宝');
    expect(result?.petType, 'dog');
    expect(result?.petName, '团团');
  });

  testWidgets('collects pet type and pet name for an existing member', (
    tester,
  ) async {
    _setSurface(tester, const Size(320, 568));
    SelectPetFlowResult? result;

    await _open(tester, (context) async {
      result = await showSelectPetFlowDialog(context, memberName: ' 家长 ');
    });

    expect(find.text('给 家长 选择一位伙伴'), findsOneWidget);
    expect(find.text('取消'), findsNothing);
    expect(close, findsNothing);
    expect(nickname, findsNothing);
    expect(tester.widget<TextField>(adoptionName).controller?.text, '小猫');
    expect(
      tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus,
      isTrue,
    );

    expect(dog.hitTestable(), findsOneWidget);
    await tester.tap(dog);
    await tester.pumpAndSettle();

    final petNameField = tester.widget<TextField>(adoptionName);
    expect(petNameField.controller?.text, '小狗');
    final selected = find.byWidgetPredicate(
      (widget) => widget is Semantics && widget.properties.selected == true,
    );
    expect(find.descendant(of: selected, matching: dog), findsOneWidget);
    expect(find.descendant(of: selected, matching: cat), findsNothing);

    await tester.enterText(adoptionName, '米米');

    await tester.tap(adopt);
    await tester.pumpAndSettle();

    expect(result, isNotNull);
    expect(result?.petType, 'dog');
    expect(result?.petName, '米米');
    expect(tester.takeException(), isNull);
  });

  testWidgets('lays existing member pet choices in two compact rows on phone', (
    tester,
  ) async {
    _setSurface(tester, const Size(390, 844));

    await _open(
      tester,
      (context) => showSelectPetFlowDialog(context, memberName: 'parent'),
    );

    final rows = <double>[];
    for (final petType in selectablePetTypes) {
      final card = find.byKey(Key('family_add_member_pet_type_$petType'));
      final pose = deterministicPetPoseIndex(petType, petType.hashCode);
      final image = AssetImage(petAvatarAssetPath(petType, pose));
      expect(
        find.descendant(of: card, matching: find.image(image)),
        findsOneWidget,
      );
      final rect = tester.getRect(card);
      if (!rows.any((top) => (top - rect.top).abs() < 4)) {
        rows.add(rect.top);
      }
    }

    expect(rows.length, 2);
    expect(tester.getRect(adopt).bottom, lessThan(844));
  });

  testWidgets('uses a compact floating close button on phone', (tester) async {
    _setSurface(tester, const Size(390, 844));

    await _open(tester);

    final closeRect = tester.getRect(close);
    final firstFieldRect = tester.getRect(nickname);

    expect(closeRect.width, 44);
    expect(closeRect.height, 44);
    expect(closeRect.top, greaterThanOrEqualTo(0));
    expect(closeRect.right, lessThanOrEqualTo(390));
    expect(closeRect.bottom, lessThan(firstFieldRect.top));

    final panelRect = tester.getRect(panel);
    final submitRect = tester.getRect(submit);
    expect(submitRect.bottom, lessThanOrEqualTo(panelRect.bottom));
    expect(submitRect.size, const Size(150, 42));
    expect(tester.getSize(cancel), const Size(96, 42));

    await tester.tap(close);
    await tester.pumpAndSettle();
    expect(find.byType(AddMemberFlowDialog), findsNothing);
  });

  testWidgets('validates both names, keeps a custom name, and can cancel', (
    tester,
  ) async {
    _setSurface(tester, const Size(430, 932));
    late Future<AddMemberFlowResult?> pending;
    await _open(
      tester,
      (context) => pending = showAddMemberFlowDialog(context),
    );

    expect(tester.getSize(cancel), const Size(112, 50));
    expect(tester.getSize(submit), const Size(174, 50));
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(find.text('成员昵称不能为空'), findsOneWidget);
    expect(find.text('宠物名字不能为空'), findsOneWidget);

    await tester.enterText(nickname, '小宝');
    await tester.tap(dog);
    await tester.pumpAndSettle();
    expect(find.text('成员昵称不能为空'), findsNothing);
    expect(find.text('宠物名字不能为空'), findsNothing);
    await tester.enterText(petName, ' 小狗 ');
    await tester.tap(cat);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(petName).controller?.text, '小猫');
    await tester.enterText(petName, '团团');
    await tester.tap(dog);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(petName).controller?.text, '团团');

    await tester.tap(cancel);
    await tester.pumpAndSettle();
    expect(find.byType(AddMemberFlowDialog), findsNothing);
    expect(await pending, isNull);
  });

  testWidgets('existing member can name a pet and submit with the keyboard', (
    tester,
  ) async {
    _setSurface(tester, const Size(280, 568));
    late Future<SelectPetFlowResult?> pending;
    await _open(
      tester,
      (context) => pending = showSelectPetFlowDialog(context, memberName: ' '),
    );
    expect(find.text('给 这个成员 选择一位伙伴'), findsOneWidget);

    await tester.enterText(adoptionName, ' ');
    await tester.tap(adopt);
    await tester.pumpAndSettle();
    expect(find.text('宠物名字不能为空'), findsOneWidget);
    await tester.enterText(adoptionName, ' 米米 ');
    await tester.tap(dog);
    await tester.pumpAndSettle();
    expect(find.text('宠物名字不能为空'), findsNothing);
    expect(tester.widget<TextField>(adoptionName).controller?.text, ' 米米 ');

    tester.view.viewInsets = const FakeViewPadding(bottom: 320);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    expect(adoptionName.hitTestable(), findsOneWidget);
    expect(adopt.hitTestable(), findsOneWidget);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.byType(SelectPetFlowDialog), findsNothing);
    final result = await pending;
    expect(result?.petType, 'dog');
    expect(result?.petName, '米米');
  });

  testWidgets(
    'a short landscape viewport keeps adoption and text entry reachable',
    (tester) async {
      _setSurface(tester, const Size(568, 320));
      tester.view.padding = const FakeViewPadding(top: 24);
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.view.resetViewInsets);
      await _open(
        tester,
        (context) => showSelectPetFlowDialog(context, memberName: '小宝'),
      );

      tester.view.viewInsets = const FakeViewPadding(bottom: 220);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(adoptionName.hitTestable(), findsOneWidget);
      await _closeAndReopenKeyboard(tester);
      expect(adoptionName.hitTestable(), findsOneWidget);
      expect(
        tester.widget<TextField>(adoptionName).focusNode?.hasFocus,
        isTrue,
      );
      await tester.enterText(adoptionName, '米米');
      await tester.pumpAndSettle();
      await tester.drag(
        find.byKey(const Key('family_select_pet_content_scroll')),
        const Offset(0, -100),
      );
      await tester.pumpAndSettle();
      expect(adopt.hitTestable(), findsOneWidget);
      await tester.tap(adopt);
      await tester.pumpAndSettle();
      expect(find.byType(SelectPetFlowDialog), findsNothing);
    },
  );

  testWidgets('uses the member name field style for all text inputs', (
    tester,
  ) async {
    _setSurface(tester, const Size(390, 844));

    await _open(tester);

    final nicknameField = tester.widget<TextField>(nickname);
    final petNameField = tester.widget<TextField>(petName);

    expect(petNameField.style, nicknameField.style);
    expect(
      petNameField.decoration?.contentPadding,
      nicknameField.decoration?.contentPadding,
    );
    expect(
      petNameField.decoration?.fillColor,
      nicknameField.decoration?.fillColor,
    );
    expect(
      petNameField.decoration?.hintStyle,
      nicknameField.decoration?.hintStyle,
    );
  });

  testWidgets('does not overflow when keyboard is open', (tester) async {
    _setSurface(tester, const Size(390, 844));
    tester.view.viewInsets = const FakeViewPadding(bottom: 320);
    addTearDown(tester.view.resetViewInsets);

    await _open(tester);

    expect(tester.takeException(), isNull);
    expect(submit, findsOneWidget);
    final petNameRect = tester.getRect(petName);
    final scrollRect = tester.getRect(scroll);
    final submitRect = tester.getRect(submit);
    expect(petNameRect.bottom, lessThanOrEqualTo(scrollRect.bottom));
    expect(petNameRect.bottom, lessThanOrEqualTo(submitRect.top));

    final panelBeforeDrag = tester.getRect(panel);
    await tester.drag(scroll, const Offset(0, -120));
    await tester.pumpAndSettle();

    final panelAfterDrag = tester.getRect(panel);
    expect(panelAfterDrag.top, closeTo(panelBeforeDrag.top, 0.01));
    expect(panelAfterDrag.bottom, closeTo(panelBeforeDrag.bottom, 0.01));
  });
}

Future<void> _closeAndReopenKeyboard(WidgetTester tester) async {
  final height = tester.view.viewInsets.bottom;
  for (final inset in [0.0, height]) {
    tester.view.viewInsets = FakeViewPadding(bottom: inset);
    await tester.pump();
    expect(
      tester.takeException(),
      isNull,
      reason: 'first frame at inset $inset',
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }
}

Future<void> _open(
  WidgetTester tester, [
  void Function(BuildContext) show = showAddMemberFlowDialog,
]) async {
  await tester.pumpWidget(const MaterialApp(home: Scaffold()));
  show(tester.element(find.byType(Scaffold)));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 240));
  await tester.pumpAndSettle();
}

void _setSurface(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}
