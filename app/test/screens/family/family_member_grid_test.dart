import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/models/pet.dart';
import 'package:pickstarpet/models/pet_artwork.dart';
import 'package:pickstarpet/screens/family/models/family_member_view_data.dart';
import 'package:pickstarpet/screens/family/widgets/family_member_card.dart';
import 'package:pickstarpet/screens/family/widgets/family_member_grid.dart';

void main() {
  group('FamilyMemberGrid', () {
    for (final admin in [true, false]) {
      testWidgets('一人相框垂直居中并按权限显示添加家人，管理员=$admin', (tester) async {
        var additions = 0;
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(1.8)),
              child: Scaffold(
                body: SizedBox(
                  width: 254,
                  height: 338,
                  child: FamilyMemberGrid(
                    members: const [
                      FamilyMemberViewData(
                        id: 1,
                        nickname: '我们全家最爱一起玩游戏的小太阳',
                        role: 'member',
                      ),
                    ],
                    entryAnimation: const AlwaysStoppedAnimation<double>(1),
                    canAddMembers: admin,
                    onAddMemberTap: () => additions++,
                  ),
                ),
              ),
            ),
          ),
        );
        final member = find.byType(FamilyMemberCard);
        expect(find.text('我们全家最爱…'), findsOneWidget);
        expect(find.bySemanticsLabel('我们全家最爱一起玩游戏的小太阳'), findsOneWidget);
        expect(tester.getCenter(member).dy, closeTo(169, 1));
        expect(tester.getSize(member).width, greaterThan(110));
        expect(find.text('1 / 1 页'), findsNothing);
        final add = find.text('添加家人');
        if (admin) {
          expect(add.hitTestable(), findsOneWidget);
          expect(
            tester.getSize(find.bySemanticsLabel('添加家人')),
            tester.getSize(member),
          );
          await tester.tap(add);
          expect(additions, 1);
        } else {
          expect(add, findsNothing);
          await tester.tap(find.text('请家长添加家人'));
          expect(additions, 0);
        }
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('横屏满八人每次只显示四张卡，同前缀长昵称保留编号且点按可读全名', (tester) async {
      final names = [
        '小星爱跟朋友一起去看雪',
        '小星爱跟朋友一起去摘果',
        '小雨',
        '小风',
        '小蓝',
        '小橙',
        '小月',
        '小松',
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1.6)),
            child: Scaffold(
              body: SizedBox(
                width: 580,
                height: 226,
                child: FamilyMemberGrid(
                  members: [
                    for (final (index, name) in names.indexed)
                      FamilyMemberViewData(
                        id: index + 1,
                        nickname: name,
                        role: 'child',
                      ),
                  ],
                  entryAnimation: const AlwaysStoppedAnimation<double>(1),
                  canAddMembers: false,
                  onAddMemberTap: () {},
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.byType(FamilyMemberCard), findsNWidgets(4));
      expect(find.text('小星爱… #1'), findsOneWidget);
      expect(find.text('小星爱… #2'), findsOneWidget);
      expect(find.bySemanticsLabel('${names.first} #1'), findsOneWidget);
      await tester.tap(find.text('小星爱… #1'));
      await tester.pumpAndSettle();
      expect(find.text('${names.first} #1'), findsOneWidget);
      await tester.tap(find.byKey(const Key('family_member_grid_next')));
      await tester.pumpAndSettle();
      expect(find.byType(FamilyMemberCard), findsNWidgets(4));
      expect(find.text('小松'), findsOneWidget);
      expect(find.text('2 / 2 页'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('减少动态时成员卡直接出现，翻页即刻切换', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: Scaffold(
              body: FamilyMemberGrid(
                members: List.generate(
                  5,
                  (index) => FamilyMemberViewData(
                    id: index + 1,
                    nickname: '小星$index',
                    role: 'member',
                  ),
                ),
                entryAnimation: const AlwaysStoppedAnimation(0),
                canAddMembers: false,
                onAddMemberTap: () {},
              ),
            ),
          ),
        ),
      );
      expect(find.text('小星0'), findsOneWidget);
      await tester.tap(find.byKey(const Key('family_member_grid_next')));
      await tester.pump();
      expect(find.text('小星4'), findsOneWidget);
      expect(find.text('小星0'), findsNothing);
      expect(
        find.descendant(
          of: find.byType(FamilyMemberGrid),
          matching: find.byType(SlideTransition),
        ),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });
    testWidgets('跨页重名使用任务里的成员编号，长昵称保留编号和读屏全名，操作仍传原对象', (tester) async {
      const longName = '小星星喜欢在周末和伙伴们一起去公园';
      const members = [
        FamilyMemberViewData(id: 2, nickname: '小雨', role: 'child'),
        FamilyMemberViewData(id: 71, nickname: longName, role: 'child'),
        FamilyMemberViewData(id: 12, nickname: '小禾', role: 'child'),
        FamilyMemberViewData(id: 42, nickname: '家长', role: 'admin'),
        FamilyMemberViewData(id: 3, nickname: '小雨', role: 'child'),
        FamilyMemberViewData(id: 700, nickname: longName, role: 'child'),
        FamilyMemberViewData(id: 6, nickname: '小雨 #2', role: 'child'),
      ];
      FamilyMemberViewData? selected;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 292,
              height: 410,
              child: FamilyMemberGrid(
                members: members,
                entryAnimation: const AlwaysStoppedAnimation<double>(1),
                canAddMembers: true,
                onAddMemberTap: () {},
                canEditAvatar: (_) => true,
                onAvatarEditTap: (member) => selected = member,
                onMissingPetTap: (member) => selected = member,
                canDeleteMember: (_) => true,
                onMemberLongPress: (member) => selected = member,
              ),
            ),
          ),
        ),
      );
      expect(find.text('小雨 #2'), findsOneWidget);
      expect(find.text('小禾'), findsOneWidget);
      expect(find.textContaining('小禾 #'), findsNothing);
      expect(find.semantics.byLabel('$longName #71'), findsOneWidget);
      tester.semantics.longPress(find.semantics.byLabel('小雨 #2'));
      expect(selected, same(members[0]));
      selected = null;
      tester.semantics.tap(find.semantics.byLabel('更换小雨 #2的头像'));
      expect(selected, same(members[0]));
      await tester.drag(
        find.byKey(const Key('family_member_grid_swipe_area')),
        const Offset(-120, 0),
      );
      await tester.pumpAndSettle();
      expect(find.text('小雨 #3'), findsOneWidget);
      expect(find.textContaining(' #6'), findsOneWidget);
      expect(find.semantics.byLabel('「小雨 #2」 #6'), findsOneWidget);
      expect(find.textContaining('… #700'), findsOneWidget);
      expect(find.semantics.byLabel('$longName #700'), findsOneWidget);
      tester.semantics.tap(find.semantics.byLabel('小雨 #3，还没有宠物'));
      expect(selected, same(members[4]));
      expect(selected!.nickname, '小雨');
      expect(tester.takeException(), isNull);
    });

    testWidgets('新增定位按返回编号和成员顺序计算，普通刷新保留手动选页', (tester) async {
      Future<void> render(List<int> ids, int? focus) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 360,
                  height: 480,
                  child: FamilyMemberGrid(
                    members: [
                      for (final id in ids)
                        FamilyMemberViewData(
                          id: id,
                          nickname: '小雨',
                          role: 'child',
                        ),
                    ],
                    focusMemberId: focus,
                    entryAnimation: const AlwaysStoppedAnimation<double>(1),
                    canAddMembers: true,
                    onAddMemberTap: null,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 480));
      }

      List<int> visible() => tester
          .widgetList<FamilyMemberCard>(find.byType(FamilyMemberCard))
          .map((card) => card.member.id)
          .toList();
      await render([40, 31, 22, 14], null);
      await render([40, 31, 22, 14], 9);
      expect(visible(), [40, 31, 22, 14]);
      await render([40, 31, 22, 14, 9], 9);
      expect(visible(), [9]);
      await render([40, 31, 22, 14, 9, 4], 9);
      expect(visible(), [9, 4]);
      await render([40, 31, 96, 22, 14, 9, 4], 96);
      expect(visible(), [40, 31, 96, 22]);
      await tester.tap(find.byKey(const Key('family_member_grid_next')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await render([40, 31, 96, 22, 14, 9, 4], 96);
      expect(visible(), [14, 9, 4]);
    });

    testWidgets('shows four members and switches pages on swipe', (
      tester,
    ) async {
      final members = List<FamilyMemberViewData>.generate(
        5,
        (index) => FamilyMemberViewData(
          id: index + 1,
          nickname: 'member-${index + 1}',
          role: 'member',
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: SizedBox(
                width: 390,
                child: FamilyMemberGrid(
                  members: members,
                  entryAnimation: const AlwaysStoppedAnimation<double>(1),
                  canAddMembers: true,
                  onAddMemberTap: () {},
                ),
              ),
            ),
          ),
        ),
      );

      expect(find.byType(FamilyMemberCard), findsNWidgets(4));
      expect(find.text('member-1'), findsOneWidget);
      expect(find.text('member-4'), findsOneWidget);
      expect(find.text('member-5'), findsNothing);
      expect(find.byKey(const Key('family_member_grid_prev')), findsOneWidget);
      expect(find.byKey(const Key('family_member_grid_next')), findsOneWidget);
      expect(
        find.byKey(const Key('family_member_grid_page_dots')),
        findsOneWidget,
      );
      expect(find.text('1 / 2 页'), findsOneWidget);

      await tester.drag(
        find.byKey(const Key('family_member_grid_swipe_area')),
        const Offset(-200, 0),
      );
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump();

      expect(find.text('member-5'), findsOneWidget);
      expect(find.text('邀请成员'), findsNothing);
      expect(find.text('2 / 2 页'), findsOneWidget);
    });

    testWidgets('does not show invite page when there are four members', (
      tester,
    ) async {
      final members = List<FamilyMemberViewData>.generate(
        4,
        (index) => FamilyMemberViewData(
          id: index + 1,
          nickname: 'member-${index + 1}',
          role: 'member',
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: SizedBox(
                width: 390,
                child: FamilyMemberGrid(
                  members: members,
                  entryAnimation: const AlwaysStoppedAnimation<double>(1),
                  canAddMembers: true,
                  onAddMemberTap: () {},
                ),
              ),
            ),
          ),
        ),
      );

      expect(find.byType(FamilyMemberCard), findsNWidgets(4));
      expect(
        find.byKey(const Key('family_member_grid_page_dots')),
        findsNothing,
      );
      expect(find.text('1 / 1 页'), findsNothing);
      expect(find.byKey(const Key('family_member_grid_prev')), findsNothing);
      expect(find.byKey(const Key('family_member_grid_next')), findsNothing);

      await tester.drag(
        find.byKey(const Key('family_member_grid_swipe_area')),
        const Offset(-200, 0),
      );
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump();

      expect(find.text('邀请成员'), findsNothing);
      expect(find.text('1 / 1 页'), findsNothing);
    });

    testWidgets('shows ascii member nicknames without replacing them', (
      tester,
    ) async {
      const members = <FamilyMemberViewData>[
        FamilyMemberViewData(id: 1, nickname: 'Alice', role: 'member'),
        FamilyMemberViewData(id: 2, nickname: 'Bob', role: 'member'),
        FamilyMemberViewData(id: 3, nickname: 'Cici', role: 'member'),
        FamilyMemberViewData(id: 4, nickname: 'Dada', role: 'member'),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 390,
              child: FamilyMemberGrid(
                members: members,
                entryAnimation: const AlwaysStoppedAnimation<double>(1),
                canAddMembers: true,
                onAddMemberTap: () {},
              ),
            ),
          ),
        ),
      );

      expect(find.text('Alice'), findsOneWidget);
      expect(find.text('Bob'), findsOneWidget);
      expect(find.text('Cici'), findsOneWidget);
      expect(find.text('Dada'), findsOneWidget);
      expect(find.text('妈妈'), findsNothing);
      expect(find.text('小宝'), findsNothing);
      expect(find.text('爸爸'), findsNothing);
      expect(find.text('奶奶'), findsNothing);
    });

    testWidgets('taps pet avatar to trigger pet detail callback', (
      tester,
    ) async {
      var tapped = false;
      final pet = Pet(
        id: 10,
        name: 'buddy',
        petType: 'cat',
        petForm: 'pet',
        level: 2,
        experience: 30,
        ownerId: 1,
        familyId: 99,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 220,
              height: 220,
              child: FamilyMemberCard(
                member: FamilyMemberViewData(
                  id: 1,
                  nickname: 'member-1',
                  role: 'member',
                  petId: pet.id,
                  petType: pet.petType,
                  petForm: pet.petForm,
                  pet: pet,
                ),
                onPetTap: () => tapped = true,
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('family_member_pet_button_1')));
      await tester.pump();

      expect(tapped, isTrue);
    });

    testWidgets('taps missing pet footer to trigger select pet callback', (
      tester,
    ) async {
      var tapped = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 220,
              height: 220,
              child: FamilyMemberGrid(
                members: const <FamilyMemberViewData>[
                  FamilyMemberViewData(
                    id: 11,
                    nickname: 'owner',
                    role: 'admin',
                    needsPetSelection: true,
                  ),
                ],
                entryAnimation: const AlwaysStoppedAnimation<double>(1),
                canAddMembers: true,
                onAddMemberTap: () {},
                onMissingPetTap: (_) => tapped = true,
              ),
            ),
          ),
        ),
      );

      await tester.tap(
        find.byKey(const Key('family_member_missing_pet_button_11')),
      );
      await tester.pump();

      expect(tapped, isTrue);
    });

    testWidgets('uses attached pet data for pet preview image', (tester) async {
      final pet = Pet(
        id: 42,
        name: 'buddy',
        petType: 'rabbit',
        petForm: 'pet',
        level: 2,
        experience: 30,
        ownerId: 1,
        familyId: 99,
      );
      final expectedAssetPath = defaultGrowthPetDetailAvatarAssetPath(
        pet.petType,
        pet.level,
        pet.id,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 220,
              height: 220,
              child: FamilyMemberCard(
                member: FamilyMemberViewData(
                  id: 1,
                  nickname: 'member-1',
                  role: 'member',
                  petId: 7,
                  petType: 'dog',
                  petForm: pet.petForm,
                  pet: pet,
                ),
                onPetTap: () {},
              ),
            ),
          ),
        ),
      );

      final previewImage = tester.widget<Image>(
        find.descendant(
          of: find.byKey(const Key('family_member_pet_button_1')),
          matching: find.byType(Image),
        ),
      );
      final imageProvider = previewImage.image as AssetImage;

      expect(imageProvider.assetName, expectedAssetPath);
      expect(find.text('buddy'), findsOneWidget);
      expect(find.text('糯米'), findsNothing);
    });

    testWidgets('uses provided homepage pet avatar path when available', (
      tester,
    ) async {
      final pet = Pet(
        id: 42,
        name: 'buddy',
        petType: 'rabbit',
        petForm: 'pet',
        level: 2,
        experience: 30,
        ownerId: 1,
        familyId: 99,
      );
      const homeAssetPath =
          'assets/images/pets/grow/rabbit/growing/sleeping.webp';
      Pet? tappedPet;
      String? tappedAvatarAssetPath;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 220,
              height: 220,
              child: FamilyMemberGrid(
                members: <FamilyMemberViewData>[
                  FamilyMemberViewData(
                    id: 1,
                    nickname: 'member-1',
                    role: 'member',
                    petId: 7,
                    petType: pet.petType,
                    petForm: pet.petForm,
                    pet: pet,
                  ),
                ],
                petAvatarAssetPathsById: const <int, String>{42: homeAssetPath},
                entryAnimation: const AlwaysStoppedAnimation<double>(1),
                canAddMembers: true,
                onAddMemberTap: () {},
                onPetTap: (selectedPet, avatarAssetPath) {
                  tappedPet = selectedPet;
                  tappedAvatarAssetPath = avatarAssetPath;
                },
              ),
            ),
          ),
        ),
      );

      final previewImage = tester.widget<Image>(
        find.descendant(
          of: find.byKey(const Key('family_member_pet_button_1')),
          matching: find.byType(Image),
        ),
      );
      final imageProvider = previewImage.image as AssetImage;

      expect(imageProvider.assetName, homeAssetPath);

      await tester.tap(find.byKey(const Key('family_member_pet_button_1')));
      await tester.pump();

      expect(tappedPet, same(pet));
      expect(tappedAvatarAssetPath, homeAssetPath);
    });

    testWidgets(
      'passes fallback pet avatar path to detail callback without homepage map',
      (tester) async {
        final pet = Pet(
          id: 42,
          name: 'buddy',
          petType: 'rabbit',
          petForm: 'pet',
          level: 2,
          experience: 30,
          ownerId: 1,
          familyId: 99,
        );
        final expectedAssetPath = defaultGrowthPetDetailAvatarAssetPath(
          pet.petType,
          pet.level,
          pet.id,
        );
        Pet? tappedPet;
        String? tappedAvatarAssetPath;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 220,
                height: 220,
                child: FamilyMemberGrid(
                  members: <FamilyMemberViewData>[
                    FamilyMemberViewData(
                      id: 1,
                      nickname: 'member-1',
                      role: 'member',
                      petId: pet.id,
                      petType: pet.petType,
                      petForm: pet.petForm,
                      pet: pet,
                    ),
                  ],
                  entryAnimation: const AlwaysStoppedAnimation<double>(1),
                  canAddMembers: true,
                  onAddMemberTap: () {},
                  onPetTap: (selectedPet, avatarAssetPath) {
                    tappedPet = selectedPet;
                    tappedAvatarAssetPath = avatarAssetPath;
                  },
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.byKey(const Key('family_member_pet_button_1')));
        await tester.pump();

        expect(tappedPet, same(pet));
        expect(tappedAvatarAssetPath, expectedAssetPath);
      },
    );

    testWidgets('taps avatar edit badge to trigger avatar edit callback', (
      tester,
    ) async {
      var tapped = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 220,
              height: 220,
              child: FamilyMemberCard(
                member: const FamilyMemberViewData(
                  id: 7,
                  nickname: 'member-7',
                  role: 'member',
                ),
                onAvatarEditTap: () => tapped = true,
              ),
            ),
          ),
        ),
      );

      await tester.tap(
        find.byKey(const Key('family_member_avatar_edit_button_7')),
      );
      await tester.pump();

      expect(tapped, isTrue);
    });

    testWidgets('long presses member card to trigger delete callback', (
      tester,
    ) async {
      var triggered = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 220,
              height: 220,
              child: FamilyMemberCard(
                member: const FamilyMemberViewData(
                  id: 8,
                  nickname: 'member-8',
                  role: 'member',
                ),
                onLongPress: () => triggered = true,
              ),
            ),
          ),
        ),
      );

      await tester.longPress(find.byType(FamilyMemberCard));
      await tester.pump();

      expect(triggered, isTrue);
    });
  });
}
