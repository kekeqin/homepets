import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/screens/family/dialogs/delete_member_dialog.dart';
import 'package:pickstarpet/screens/family/models/family_member_view_data.dart';

void main() {
  for (final familyProfile in [true, false, null]) {
    testWidgets('移除前说明影响范围，取消不删除 ($familyProfile)', (tester) async {
      final member = FamilyMemberViewData.fromJson({
        'id': 3,
        'nickname': '小雨',
        'role': 'child',
        'family_profile': ?familyProfile,
      });
      expect(member.familyProfile, familyProfile);
      final members = [
        const FamilyMemberViewData(id: 2, nickname: '小雨', role: 'child'),
        member,
      ];
      final name = member.displayName(showId: member.needsIdIn(members));
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      bool? answer;
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(1.6)),
            child: child!,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  answer = await showDeleteMemberDialog(
                    context,
                    memberName: '$name · 团团',
                    familyProfile: member.familyProfile,
                  );
                },
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      expect(find.textContaining('小雨 #3 · 团团'), findsOneWidget);
      if (familyProfile != false) {
        expect(find.textContaining('任务记录'), findsOneWidget);
      }
      if (familyProfile != true) {
        expect(find.textContaining('个人空间'), findsOneWidget);
      }
      expect(find.text('取消').hitTestable(), findsOneWidget);
      expect(
        find.text(familyProfile == true ? '删除' : '移除').hitTestable(),
        findsOneWidget,
      );
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(answer, isFalse);
      expect(tester.takeException(), isNull);
    });
  }
}
