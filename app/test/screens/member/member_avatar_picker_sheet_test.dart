import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/screens/member/widgets/member_avatar_picker_sheet.dart';
import 'package:pickstarpet/widgets/pickstarpet_button.dart';
import 'package:pickstarpet/widgets/user_avatar.dart';

void main() {
  testWidgets('orders avatar options by adult men women boys and girls', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return Center(
                child: ElevatedButton(
                  onPressed: () {
                    showMemberAvatarPickerSheet(
                      context,
                      nickname: '自己人',
                      initialAvatarValue: userDefaultAvatarAssetPath,
                    );
                  },
                  child: const Text('打开'),
                ),
              );
            },
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    final optionAssetPaths = tester
        .widgetList<CenteredAvatarAsset>(find.byType(CenteredAvatarAsset))
        .map((widget) => widget.assetPath)
        .skip(1)
        .toList();

    expect(optionAssetPaths, <String>[
      userDefaultAvatarAssetPath,
      userDadAvatarAssetPath,
      userMomAvatarAssetPath,
      userMomYellowAvatarAssetPath,
      userBoyAvatarAssetPath,
      userBoyGreenAvatarAssetPath,
      userGirlAvatarAssetPath,
      userGirlBobAvatarAssetPath,
    ]);
  });

  testWidgets('dismisses avatar picker when tapping outside the sheet', (
    tester,
  ) async {
    String? result = 'pending';

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return Center(
                child: ElevatedButton(
                  onPressed: () async {
                    result = await showMemberAvatarPickerSheet(
                      context,
                      nickname: '自己人',
                      initialAvatarValue: userDefaultAvatarAssetPath,
                    );
                  },
                  child: const Text('打开'),
                ),
              );
            },
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    expect(find.text('更换头像'), findsOneWidget);

    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();

    expect(find.text('更换头像'), findsNothing);
    expect(result, userDefaultAvatarAssetPath);
  });

  testWidgets('窄屏选择头像后可取消或保存', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    addTearDown(tester.view.reset);
    String? avatar = userDadAvatarAssetPath;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                avatar = await showMemberAvatarPickerSheet(
                  context,
                  nickname: '小雨',
                  initialAvatarValue: avatar,
                );
              },
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    for (final action in ['取消', '保存']) {
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      final option = find.byWidgetPredicate(
        (widget) =>
            widget is CenteredAvatarAsset &&
            widget.assetPath == userGirlBobAvatarAssetPath,
      );
      final card = find.ancestor(of: option, matching: find.byType(InkWell));
      expect(card.hitTestable(), findsOneWidget);
      await tester.tap(card);
      await tester.pumpAndSettle();
      expect(
        tester.widget<UserAvatar>(find.byType(UserAvatar)).avatarValue,
        userGirlBobAvatarAssetPath,
      );
      final button = find.widgetWithText(PickStarPetButton, action);
      expect(
        tester.widget<PickStarPetButton>(button).variant,
        action == '保存'
            ? PickStarPetButtonVariant.primary
            : PickStarPetButtonVariant.secondary,
      );
      expect(button.hitTestable(), findsOneWidget);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.text('更换头像'), findsNothing);
      expect(
        avatar,
        action == '保存' ? userGirlBobAvatarAssetPath : userDadAvatarAssetPath,
      );
      expect(tester.takeException(), isNull);
    }
  });
}
