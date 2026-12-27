import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/screens/personal/personal_screen.dart';
import 'package:pickstarpet/services/personal_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SettingsApi extends Fake implements PersonalService {
  @override
  Future<Json> home() async => {'adopted': false, 'enrollment_open': false};
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('小屏大字号下，家庭入口可见，删除操作收在数据管理中', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(_SettingsApi())],
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(1.7)),
            child: child!,
          ),
          home: const PersonalScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('我的').last);
    await tester.pumpAndSettle();
    expect(find.text('创建家庭，与家人一起养宠物'), findsOneWidget);
    expect(find.text('注销整个账号'), findsNothing);
    await tester.ensureVisible(find.text('数据管理'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('数据管理'));
    await tester.pumpAndSettle();
    expect(find.text('删除个人空间'), findsOneWidget);
    expect(find.text('注销整个账号'), findsOneWidget);
    await tester.ensureVisible(find.text('删除个人空间'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除个人空间'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('删除整个个人空间？'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
