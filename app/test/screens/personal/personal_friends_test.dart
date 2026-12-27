import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/screens/personal/companion_day.dart';
import 'package:pickstarpet/screens/personal/personal_friends.dart';
import 'package:pickstarpet/services/personal_service.dart';

const _friend = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const _share = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
const _today = '2026-12-28';
const _home = <String, dynamic>{
  'companion_id': 'first',
  'name': '不要展示这个名字',
  'day': _today,
  'stars': 8,
  'goals': [
    {'id': 1, 'weekdays': '1234567', 'title': '喝水'},
    {'id': 2, 'weekdays': '12', 'title': '每周目标'},
    {'id': 3, 'weekdays': '1234567', 'title': '暂停目标', 'paused': true},
  ],
  'shop': [
    {'id': 'cap', 'title': '旅行软帽', 'price': 8, 'premium': false},
    {'id': 'cup', 'title': '茶杯', 'price': 12, 'premium': false},
    {'id': 'sea_head', 'title': '水手帽', 'price': 12, 'premium': true},
  ],
};

Json _board({String state = 'accepted', List<Json> shares = const []}) => {
  'enabled': true,
  'nickname': '小圆',
  'coat': 'cream',
  'allow_visits': true,
  'friends': [
    {
      'nickname': '团团',
      'coat': 'peach',
      'state': state,
      'id': _friend,
      'can_visit': true,
      'muted': false,
    },
  ],
  'greetings': <Json>[],
  'shares': shares,
};

class _OfflineApi extends Fake implements PersonalService {
  Json response = {'enabled': false};
  Completer<Json>? waiting;
  Completer<Json>? writing;
  final calls = <(String, String?, String, Json?)>[];
  final checks = <String>[];
  bool fail = false;
  @override
  Future<Json> readInSpace(
    String companionId,
    String path, {
    required String day,
    Json? query,
  }) async {
    checks.add('$companionId:$day:$path');
    if (fail) throw StateError('offline');
    return waiting?.future ?? response;
  }

  @override
  Future<Json> postInSpace(
    String companionId,
    String path, {
    Json? data,
    String? day,
  }) async {
    calls.add((companionId, day, path, data));
    if (writing != null) return writing!.future;
    if (path == '/social/invite') return {'code': 'abc123def456'};
    if (path == '/social/preview') return {'nickname': '豆豆', 'coat': 'peach'};
    return {'ok': true};
  }

  @override
  Future<Json> putInSpace(
    String companionId,
    String path, {
    required String day,
    required Json data,
  }) => postInSpace(companionId, path, day: day, data: data);
}

void main() {
  late _OfflineApi api;
  late int refreshes;
  setUp(() {
    api = _OfflineApi();
    refreshes = 0;
  });
  Future<void> render(
    WidgetTester tester, {
    double scale = 1,
    Json home = _home,
    bool settle = true,
  }) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: PersonalFriends(
                  day: CompanionDay(home),
                  onRefresh: () async {
                    refreshes++;
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
    if (settle) await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String text) async {
    final target = find.text(text).first;
    await tester.ensureVisible(target);
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Future<void> chooseGift(WidgetTester tester) async {
    api.response = _board();
    await render(tester);
    await tap(tester, '团团');
    await tap(tester, '送礼物');
    await tap(tester, '旅行软帽 · 8 星');
    await tester.ensureVisible(find.text('确认赠送'));
  }

  testWidgets('赠送中离开好友页，响应丢失也要通知父页核对钱包', (tester) async {
    await chooseGift(tester);
    api.writing = Completer<Json>();
    await tester.tap(find.text('确认赠送'));
    await tester.pumpWidget(const SizedBox.shrink());
    expect(refreshes, 0);
    api.writing!.completeError(StateError('offline'));
    await tester.pumpAndSettle();
    expect(api.calls, hasLength(1));
    expect(refreshes, 1);
    expect(tester.takeException(), isNull);
  });

  for (final success in [true, false]) {
    testWidgets('赠礼${success ? '成功' : '失败'}后首页同步保留提示，不能重复提交', (tester) async {
      await chooseGift(tester);
      api.writing = Completer<Json>();
      await tester.tap(find.text('确认赠送'));
      await tester.tap(find.text('确认赠送'));
      if (success) {
        api.writing!.complete({'ok': true});
      } else {
        api.writing!.completeError(StateError('offline'));
      }
      await tester.pumpAndSettle();
      api.response = _board();
      await render(tester, home: {..._home, 'stars': success ? 0 : 8});
      expect(api.calls, hasLength(1));
      expect(refreshes, 1);
      expect(find.text(success ? '礼物已送出。' : '操作未完成，请再试一次。'), findsOneWidget);
      expect(find.text('确认赠送'), findsNothing);
    });
  }

  testWidgets('定时同步保留已生成和输入的邀请码，关系变化后清除', (tester) async {
    api.response = _board();
    await render(tester);
    await tap(tester, '邀请好友');
    await tap(tester, '生成邀请码');
    await tester.enterText(find.byType(TextField), '123456AB');
    api.response = _board();
    await render(tester, home: {..._home});
    expect(api.checks, hasLength(2));
    expect(find.text('abc123def456'), findsOneWidget);
    expect(find.text('123456AB'), findsOneWidget);
    api.response = _board(state: 'incoming');
    await render(tester, home: {..._home});
    expect(find.text('abc123def456'), findsNothing);
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('刷新后丢弃未建立关系的预览昵称，保留自己的输入', (tester) async {
    api.response = _board();
    await render(tester);
    await tap(tester, '邀请好友');
    await tester.enterText(find.byType(TextField), '123456ABCDEF');
    await tap(tester, '预览好友');
    expect(find.textContaining('豆豆'), findsOneWidget);
    api.response = _board();
    await render(tester, home: {..._home});
    expect(find.text('123456ABCDEF'), findsOneWidget);
    expect(find.textContaining('豆豆'), findsNothing);
    expect(find.text('确认申请'), findsNothing);
    expect(find.text('预览好友'), findsOneWidget);
  });

  testWidgets('更新余额时保留有效赠礼选择，价格变化后必须重新选择', (tester) async {
    await chooseGift(tester);
    Json snapshot(int price) => {
      ..._home,
      'stars': 9,
      'shop': [
        {'id': 'cap', 'title': '旅行软帽', 'price': price, 'premium': false},
      ],
    };
    api.response = _board();
    await render(tester, home: snapshot(8));
    expect(find.textContaining('余额 9 颗星星'), findsOneWidget);
    expect(find.text('确认赠送'), findsOneWidget);
    expect(
      tester
          .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '旅行软帽 · 8 星'))
          .selected,
      isTrue,
    );
    await render(tester, home: snapshot(9));
    expect(find.text('确认赠送'), findsNothing);
    expect(api.calls, isEmpty);
  });

  testWidgets('赠礼尚未返回时定时同步仍保持锁定，返回后只核对一次', (tester) async {
    await chooseGift(tester);
    api.writing = Completer<Json>();
    await tester.tap(find.text('确认赠送'));
    await render(tester, home: {..._home}, settle: false);
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.text('确认赠送').hitTestable(), findsNothing);
    api.writing!.complete({'ok': true});
    await tester.pumpAndSettle();
    expect(refreshes, 1);
    expect(api.calls, hasLength(1));
    expect(find.text('礼物已送出。'), findsOneWidget);
  });

  testWidgets('资格失效后旧读取和赠礼回执不能恢复好友资料，钱包仍要核对', (tester) async {
    await chooseGift(tester);
    api.writing = Completer<Json>();
    await tester.tap(find.text('确认赠送'));
    final stale = Completer<Json>();
    api.waiting = stale;
    await render(tester, home: {..._home}, settle: false);
    api.waiting = null;
    api.response = {'enabled': false};
    await render(tester, home: {..._home});
    expect(find.text('团团'), findsNothing);
    stale.complete(_board());
    api.writing!.complete({'ok': true});
    await tester.pumpAndSettle();
    expect(refreshes, 1);
    expect(find.text('团团'), findsNothing);
    expect(find.text('礼物已送出。'), findsNothing);
    expect(find.text('邀请好友'), findsNothing);
  });

  testWidgets('定时同步保留同做选择，撤回分享或收到 403 立即清空旧操作', (tester) async {
    const share = {
      'id': _share,
      'friend_id': _friend,
      'state': 'pending',
      'mode': 'together',
      'title': '散步',
      'outgoing': false,
    };
    api.response = _board(shares: [share]);
    await render(tester);
    await tap(tester, '团团');
    await tap(tester, '选一件一起做');
    await tap(tester, '喝水');
    api.response = _board(
      shares: [
        {...share},
      ],
    );
    await render(
      tester,
      home: {
        ..._home,
        'goals': [
          {'id': 1, 'weekdays': '1234567', 'title': '喝水'},
        ],
      },
    );
    expect(find.text('确认一起做'), findsOneWidget);
    api.response = _board();
    await render(tester, home: {..._home});
    expect(find.textContaining('散步'), findsNothing);
    expect(find.text('确认一起做'), findsNothing);
    await tap(tester, '邀请好友');
    await tap(tester, '生成邀请码');
    api.waiting = Completer<Json>();
    await render(tester, home: {..._home});
    final request = RequestOptions(path: '/social');
    api.waiting!.completeError(
      DioException.badResponse(
        statusCode: 403,
        requestOptions: request,
        response: Response(requestOptions: request, statusCode: 403),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('团团'), findsNothing);
    expect(find.text('abc123def456'), findsNothing);
    expect(find.text('同步未完成，重新加载'), findsNothing);
  });

  testWidgets('未核验时只有本机祝福卡，翻面复制预设文字，不发送个人信息', (tester) async {
    String? copied;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (method) async {
      if (method.method == 'Clipboard.setData') {
        copied = method.arguments['text'];
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await render(tester, scale: 2);
    expect(api.checks, ['first:$_today:/social']);
    expect(find.text('邀请好友'), findsNothing);
    expect(find.text('不要展示这个名字'), findsNothing);
    await tester.tap(find.widgetWithText(ChoiceChip, '晚安'));
    await tester.pumpAndSettle();
    await tap(tester, '轻点翻面');
    await tap(tester, '复制短句');
    expect(copied, '今天就到这里吧。盖好被子，做个软绵绵的好梦。');
    expect(api.calls, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('对方暂时不可见时也能确认撤回全部分享，取消不会写入', (tester) async {
    api.response = {..._board(), 'friends': <Json>[], 'can_stop_sharing': true};
    await render(tester, scale: 1.6);
    expect(find.text('团团'), findsNothing);
    await tap(tester, '停止全部目标分享');
    await tap(tester, '取消');
    expect(api.calls, isEmpty);
    await tap(tester, '停止全部目标分享');
    api.response = {..._board(), 'friends': <Json>[]};
    await tap(tester, '确定');
    expect(api.calls, [('first', _today, '/social/stop-sharing', null)]);
    expect(find.text('停止全部目标分享'), findsNothing);
    expect(find.text('已停止全部目标分享。'), findsOneWidget);
  });

  testWidgets('只预览有效邀请码，修改后失效，再次确认才申请', (tester) async {
    api.response = _board();
    await render(tester);
    await tap(tester, '邀请好友');
    await tap(tester, '生成邀请码');
    expect(find.text('abc123def456'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '无效');
    await tap(tester, '预览好友');
    expect(api.calls.length, 1);
    await tester.enterText(find.byType(TextField), '123456ABCDEF');
    await tap(tester, '预览好友');
    expect(api.calls.last.$3, '/social/preview');
    expect(find.textContaining('豆豆'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '223456ABCDEF');
    await tester.pump();
    expect(find.text('确认申请'), findsNothing);
    await tap(tester, '预览好友');
    await tap(tester, '确认申请');
    final call = api.calls.last;
    expect((call.$1, call.$2, call.$3), ('first', _today, '/social/request'));
    expect(call.$4, {'code': '223456abcdef'});
  });

  testWidgets('好友申请、静音、关闭来访与举报分别使用受保护接口', (tester) async {
    api.response = _board(state: 'incoming');
    await render(tester);
    await tap(tester, '团团');
    expect(find.text('送礼物'), findsNothing);
    api.response = _board();
    await tap(tester, '同意申请');
    expect(api.calls.last.$3, '/social/friends/$_friend/accept');
    await tap(tester, '允许好友来访');
    expect(api.calls.last.$4, {'allow_visits': false});
    await tap(tester, '团团');
    await tap(tester, '静音');
    expect(api.calls.last.$3, '/social/friends/$_friend/mute');
    await tap(tester, '团团');
    await tap(tester, '举报并拉黑');
    expect(api.calls.length, 3);
    await tap(tester, '确认举报并拉黑');
    expect(api.calls.last.$3, '/social/friends/$_friend/report');
  });

  testWidgets('礼物逐件确认收件人价格，保留个人藏品，星星不足不能送', (tester) async {
    api.response = _board();
    await render(tester, scale: 2);
    await tap(tester, '团团');
    await tap(tester, '送礼物');
    expect(find.textContaining('水手帽'), findsNothing);
    await tap(tester, '茶杯 · 12 星');
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '还差 4 颗星星'))
          .onPressed,
      isNull,
    );
    await tap(tester, '旅行软帽 · 8 星');
    expect(find.textContaining('给「团团」一件「旅行软帽」'), findsOneWidget);
    expect(api.calls, isEmpty);
    await tap(tester, '确认赠送');
    final call = api.calls.single;
    expect(call.$1, 'first');
    expect(call.$2, _today);
    expect(call.$3, '/social/friends/$_friend/gifts');
    expect(call.$4!['item'], 'cap');
    expect(call.$4!['price'], 8);
    expect(call.$4!['submission_id'], matches('^[a-f0-9]{32}\$'));
    expect(refreshes, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('预设问候和单向分享分开确认，不接受非每日或已暂停的目标', (tester) async {
    api.response = _board();
    await render(tester);
    await tap(tester, '团团');
    await tap(tester, '击掌');
    expect(api.calls, isEmpty);
    await tap(tester, '确认送出');
    expect(api.calls.single.$4!['kind'], 'highfive');
    await tap(tester, '团团');
    await tap(tester, '分享进度');
    expect(find.text('每周目标'), findsNothing);
    expect(find.text('暂停目标'), findsNothing);
    await tap(tester, '喝水');
    expect(api.calls.length, 1);
    await tap(tester, '确认分享');
    expect(api.calls.last.$4, {
      'mode': 'share',
      'title': '喝水',
      'goal_id': 1,
      'submission_id': matches('^[a-f0-9]{32}\$'),
    });
  });

  testWidgets('收到同做邀请要绑定自己的目标，撤回后清除分享', (tester) async {
    const share = {
      'friend_id': _friend,
      'id': _share,
      'mode': 'together',
      'state': 'pending',
      'title': '散步',
      'outgoing': false,
    };
    api.response = _board(shares: [share]);
    await render(tester);
    await tap(tester, '团团');
    await tap(tester, '选一件一起做');
    await tap(tester, '喝水');
    api.response = _board(
      shares: [
        {...share, 'state': 'active', 'owner_done': true, 'peer_done': false},
      ],
    );
    await tap(tester, '确认一起做');
    expect(api.calls.single.$4, {'goal_id': 1, 'title': '喝水'});
    await tap(tester, '团团');
    expect(find.text('团团今天已完成'), findsOneWidget);
    api.response = _board();
    await tap(tester, '停止分享');
    expect(api.calls.last.$3, '/social/shares/$_share/revoke');
    expect(find.textContaining('散步'), findsNothing);
  });

  testWidgets('故障可重试，切后台清除数据，换伙伴后丢弃迟到响应', (tester) async {
    api.fail = true;
    await render(tester);
    api.fail = false;
    api.response = _board();
    await tap(tester, '同步未完成，重新加载');
    expect(find.text('团团'), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(find.text('团团'), findsNothing);
    final pending = Completer<Json>();
    api.waiting = pending;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    api.waiting = null;
    api.response = {'enabled': false};
    await render(tester, home: {..._home, 'companion_id': 'second'});
    pending.complete(_board());
    await tester.pumpAndSettle();
    expect(find.text('团团'), findsNothing);
    expect(find.text('邀请好友'), findsNothing);
  });
}
