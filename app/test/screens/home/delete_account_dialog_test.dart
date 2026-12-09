import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:pickstarpet/models/user.dart';
import 'package:pickstarpet/providers/auth_provider.dart';
import 'package:pickstarpet/services/auth_service.dart';
import 'package:pickstarpet/screens/profile/legal_info_screen.dart';
import 'package:pickstarpet/screens/home/delete_account_dialog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final personal in [false, true]) {
    testWidgets('${personal ? "个人" : "家庭"}入口核对专属 ID 和短信后注销并退出当前账号', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final service = _AccountService();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [authServiceProvider.overrideWithValue(service)],
          child: Consumer(
            builder: (_, ref, _) {
              ref.watch(authProvider);
              return MaterialApp(
                home: LegalInfoScreen(
                  kind: LegalInfoKind.accountDelete,
                  personal: personal,
                ),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('注销整个账号'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField), 'WRONG1');
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      expect(find.text('专属 ID 不正确，请核对后再试'), findsOneWidget);
      expect(service.sentCodes, 0);
      expect(service.erased, isNull);
      await tester.enterText(find.byType(TextFormField), 'abc234');
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      expect(service.sentCodes, 0);
      expect(service.erased, isNull);
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      expect(service.sentCodes, 1);
      await tester.enterText(find.byType(TextFormField), '123456');
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      expect(service.erased, {'public_id': 'ABC234', 'sms_code': '123456'});
      expect(service.loggedOut, isTrue);
    });
  }

  testWidgets('delete account dialog shows risks, id field, and actions', (
    tester,
  ) async {
    var completed = false;
    var confirmed = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            return Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () async {
                    confirmed = await showDeleteAccountDialog(
                      context,
                      expectedPublicId: 'ABC234',
                    );
                    completed = true;
                  },
                  child: const Text('open_delete'),
                ),
              ),
            );
          },
        ),
      ),
    );

    await tester.tap(find.text('open_delete'));
    await tester.pumpAndSettle();

    expect(find.text('删除账号'), findsOneWidget);
    expect(find.textContaining('无法再登录'), findsOneWidget);
    expect(find.textContaining('无法恢复'), findsOneWidget);
    expect(find.text('请输入专属 ID'), findsOneWidget);
    expect(find.text('取消'), findsOneWidget);
    expect(find.text('确定'), findsOneWidget);

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    expect(completed, isTrue);
    expect(confirmed, isFalse);
  });

  testWidgets('delete account dialog rejects mismatched public id', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            return Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () {
                    showDeleteAccountDialog(
                      context,
                      expectedPublicId: 'ABC234',
                    );
                  },
                  child: const Text('open_delete'),
                ),
              ),
            );
          },
        ),
      ),
    );

    await tester.tap(find.text('open_delete'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextFormField), 'WRONG1');
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();

    expect(find.text('专属 ID 不正确，请核对后再试'), findsOneWidget);
    expect(find.text('删除账号'), findsOneWidget);
  });
}

class _AccountService extends Fake implements AuthService {
  Map<String, dynamic>? erased;
  bool loggedOut = false;
  int sentCodes = 0;
  @override
  Future<String?> getSavedToken() async => 'signed-in';
  @override
  Future<DateTime?> getTokenExpiresAt() async => null;
  @override
  Future<void> refreshAccessTokenIfNeeded({DateTime? now}) async {}
  @override
  Future<User> getMe() async => User(
    id: 8,
    publicId: 'ABC234',
    phone: '13800000001',
    nickname: '我',
    role: 'admin',
  );
  @override
  Future<SmsCodeSendResult> sendSmsCode({required String phone}) async {
    sentCodes++;
    return const SmsCodeSendResult(cooldownSeconds: 60);
  }

  @override
  Future<bool> deleteAccount(
    int accountId,
    Map<String, dynamic> confirmation,
  ) async {
    expect(accountId, 8);
    erased = confirmation;
    return false;
  }

  @override
  Future<void> logout() async {
    loggedOut = true;
  }
}
