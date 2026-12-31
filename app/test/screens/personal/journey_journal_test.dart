import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/screens/personal/companion_backdrop.dart';
import 'package:pickstarpet/screens/personal/companion_day.dart';
import 'package:pickstarpet/screens/personal/journey_archive.dart';
import 'package:pickstarpet/screens/personal/journey_story.dart';
import 'package:pickstarpet/screens/personal/journey_tile.dart';
import 'package:pickstarpet/screens/personal/personal_dialogs.dart';
import 'package:pickstarpet/screens/personal/piglet.dart';
import 'package:pickstarpet/screens/personal/room_object_art.dart';
import 'package:pickstarpet/screens/personal/travel_journal.dart';
import 'package:pickstarpet/services/personal_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _trip = <String, dynamic>{
  'day': '2026-11-24',
  'place': '潮汐书屋',
  'title': '漂到书页间的一枚小小海螺',
  'keepsake': 'find_15',
  'text': '潮水把一枚海螺留在书页里。伙伴把它贴到耳边，原来海浪还在里面唱歌。',
  'answers': ['听听它记住了什么', '把海螺轻轻放回岸边'],
  'answer': null,
};

const _journal = PrivateJournal(proof: 'owner-proof', companionId: 'companion');

class _ArchiveApi extends Fake implements PersonalService {
  final pages = <int>[];

  @override
  Future<Json> archive(int before) async {
    pages.add(before);
    return {
      'journeys': [
        {..._trip, 'id': before - 1, 'title': '故事$before', 'read': true},
      ],
      'next_before': before - 1,
    };
  }
}

class _JournalApi extends Fake implements PersonalService {
  final saved = <Json>[];
  final attempts = <Json>[];
  String? currentKey = 'space-key';
  bool loseReply = false;
  bool rejectSave = false;
  bool expired = false;
  int reads = 0;
  Future<List<Json>>? pendingRead;

  DioException get expiredProof {
    final request = RequestOptions(path: '/moods');
    return DioException(
      requestOptions: request,
      response: Response(
        requestOptions: request,
        statusCode: 403,
        data: {'detail': '请重新验证身份'},
      ),
    );
  }

  @override
  Future<JournalSnapshot> moods(
    String proof, {
    String? journalKey,
    String? companionId,
  }) async {
    expect(companionId, 'companion');
    expect(journalKey, reads == 0 ? null : currentKey);
    reads++;
    if (expired) throw expiredProof;
    final entries = pendingRead == null
        ? [
            for (final (index, entry) in saved.indexed)
              {'id': index + 1, 'day': '2026-11-24', ...entry},
          ]
        : await pendingRead!;
    return (entries: entries, key: currentKey);
  }

  @override
  Future<void> erase(
    String path,
    String proof, {
    String? journalKey,
    String? companionId,
  }) async {
    expect(companionId, 'companion');
    expect(journalKey, currentKey);
    if (expired) throw expiredProof;
    if (path == '/moods') {
      saved.clear();
    } else {
      saved.removeAt(int.parse(path.split('/').last) - 1);
    }
  }

  @override
  Future<void> saveMood(String proof, String companionId, Json data) async {
    const path = '/moods';
    expect(companionId, 'companion');
    expect(data['journal_key'], currentKey);
    expect(proof, 'owner-proof');
    attempts.add(data);
    if (rejectSave) {
      final request = RequestOptions(path: path);
      throw DioException(
        requestOptions: request,
        response: Response(
          requestOptions: request,
          statusCode: 422,
          data: {'detail': '请检查填写内容'},
        ),
      );
    }
    if (!saved.any((s) => s['submission_id'] == data['submission_id'])) {
      saved.add(data);
    }
    if (loseReply) {
      loseReply = false;
      throw DioException(
        requestOptions: RequestOptions(path: path),
        type: DioExceptionType.receiveTimeout,
      );
    }
  }
}

Widget _shell(Widget child, {double scale = 1}) => MaterialApp(
  builder: (context, navigator) => MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
    child: navigator!,
  ),
  home: Scaffold(body: child),
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('更早的旅行只读后不重载，等待故事时可翻页且忽略迟到的故事', (tester) async {
    final api = _ArchiveApi();
    final pending = Completer<void>();
    final shown = <String>[];
    var opened = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: MaterialApp(
          home: JourneyArchive(
            account: null,
            before: 10,
            onRead: (trip, changed, stillHere) async {
              opened++;
              if (opened == 1) await pending.future;
              if (stillHere()) shown.add(trip['title']);
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> press(String label) async {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await press('故事10');
    await press('故事10');
    expect(opened, 1);
    await press('下一页');
    await press('故事9');
    expect(shown, ['故事9']);
    await press('上一页');
    pending.complete();
    await tester.pumpAndSettle();
    expect(shown, ['故事9']);
    expect(api.pages, [10, 9, 10]);
  });

  for (final mode in ['已回应', '回执丢失', '冲突']) {
    testWidgets('更早的旅行$mode时只重载当前页一次', (tester) async {
      final api = _ArchiveApi();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [personalServiceProvider.overrideWithValue(api)],
          child: MaterialApp(
            home: JourneyArchive(
              account: null,
              before: 10,
              onRead: (trip, changed, stillHere) async {
                if (mode == '冲突') {
                  final options = RequestOptions(path: '/read');
                  throw DioException(
                    requestOptions: options,
                    response: Response(
                      requestOptions: options,
                      statusCode: 409,
                    ),
                  );
                }
                changed();
                changed();
                if (mode == '回执丢失') throw TimeoutException('回应超时');
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('故事10'));
      await tester.pumpAndSettle();
      expect(api.pages, [10, 10]);
    });
  }

  testWidgets('保存回执丢失时保留草稿，手动重试确认同一条心情', (tester) async {
    final api = _JournalApi()..loseReply = true;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: _shell(_journal),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('记心情'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('期待'));
    await tester.enterText(find.byType(TextField), '今晚的心情');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(api.attempts, hasLength(1));
    expect(find.text('重试保存心情'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重试保存心情'));
    await tester.pumpAndSettle();
    expect(api.attempts[0]['submission_id'], isNotNull);
    expect(api.attempts[1], api.attempts[0]);
    expect(api.saved, hasLength(1));
    expect(find.text('今晚的心情'), findsOneWidget);
  });

  testWidgets('旧服务没有返回手记标识时，不展示正文，也不能保存或清空', (tester) async {
    final api = _JournalApi()
      ..currentKey = null
      ..saved.add({'mood': '期待', 'note': '没有归属的文字'});
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: _shell(_journal),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('伙伴已更新，请重新打开手记'), findsOneWidget);
    expect(find.text('没有归属的文字'), findsNothing);
    expect(find.byTooltip('删除这条心情'), findsNothing);
    expect(find.byTooltip('清空心情'), findsNothing);
    expect(find.text('记心情'), findsNothing);
    expect(api.attempts, isEmpty);
  });

  testWidgets('取消编辑或清空确认时保留已加载的心情', (tester) async {
    final api = _JournalApi()..saved.add({'mood': '期待', 'note': '保留这条'});
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: _shell(_journal),
      ),
    );
    await tester.pumpAndSettle();
    for (final button in [find.text('记心情'), find.byTooltip('清空心情')]) {
      await tester.tap(button);
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(find.text('保留这条'), findsOneWidget);
      expect(api.reads, 1);
    }
  });

  for (final background in [true, false]) {
    testWidgets('${background ? '后台' : '验证过期'}进入手记时不读取私密内容', (tester) async {
      final api = _JournalApi();
      if (background) {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
      }
      try {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [personalServiceProvider.overrideWithValue(api)],
            child: _shell(
              PrivateJournal(
                proof: background ? 'owner-proof' : 'a.eyJleHAiOjF9.c',
                companionId: 'companion',
              ),
            ),
          ),
        );
        await tester.pump();
        expect(api.reads, 0);
        expect(find.byIcon(Icons.lock_outline), findsOneWidget);
      } finally {
        if (background) {
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
        }
      }
    });
  }

  for (final single in [true, false]) {
    testWidgets('删除${single ? '单条' : '全部'}后即使重新加载缓慢也不再显示旧心情', (tester) async {
      final api = _JournalApi()..saved.add({'mood': '开心', 'note': '想要删除的文字'});
      await tester.pumpWidget(
        ProviderScope(
          overrides: [personalServiceProvider.overrideWithValue(api)],
          child: _shell(_journal),
        ),
      );
      await tester.pumpAndSettle();
      final pending = Completer<List<Json>>();
      api.pendingRead = pending.future;
      await tester.tap(find.byTooltip(single ? '删除这条心情' : '清空心情'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确定'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(api.saved, isEmpty);
      expect(find.text('想要删除的文字'), findsNothing);
      pending.complete([]);
      await tester.pumpAndSettle();
    });
  }

  for (final onOpen in [true, false]) {
    testWidgets('${onOpen ? '读取' : '清空'}发现验证已失效后立即锁定手记', (tester) async {
      final api = _JournalApi()
        ..saved.add({'mood': '期待', 'note': '不应展示的文字'})
        ..expired = onOpen;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [personalServiceProvider.overrideWithValue(api)],
          child: _shell(_journal),
        ),
      );
      await tester.pumpAndSettle();
      if (!onOpen) {
        api.expired = true;
        await tester.tap(find.byTooltip('清空心情'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('确定'));
        await tester.pumpAndSettle();
      }
      expect(find.text('不应展示的文字'), findsNothing);
      expect(find.text('记心情'), findsNothing);
      expect(find.byIcon(Icons.lock_outline), findsOneWidget);
    });
  }

  testWidgets('心情保存被拒时只在当前解锁的手记保留草稿', (tester) async {
    final api = _JournalApi()..rejectSave = true;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: _shell(_journal),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('记心情'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('疲惫'));
    await tester.enterText(find.byType(TextField), '没有提交成功的文字');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(api.saved, isEmpty);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tester.tap(find.text('继续写心情'));
    await tester.pumpAndSettle();
    expect(find.text('没有提交成功的文字'), findsOneWidget);
    expect(
      tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '疲惫')).selected,
      isTrue,
    );
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('继续写心情'));
    await tester.pumpAndSettle();
    expect(find.text('没有提交成功的文字'), findsOneWidget);
    api.rejectSave = false;
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(api.saved.single['note'], '没有提交成功的文字');
    expect(find.text('继续写心情'), findsNothing);
  });

  testWidgets('故事直接显示未读、待回应和已回应状态', (tester) async {
    await tester.pumpWidget(
      _shell(
        ListView(
          children: [
            for (final state in [
              <String, dynamic>{},
              {'read': true},
              {'answer': 1},
            ])
              JourneyTile(trip: {..._trip, ...state}, onTap: () {}),
          ],
        ),
      ),
    );
    expect(find.text('未读'), findsOneWidget);
    expect(find.text('待回应'), findsOneWidget);
    expect(find.text('已回应'), findsOneWidget);
  });

  testWidgets('故事沿用伙伴装扮，另一台设备先回应时只显示实际对话', (tester) async {
    const day = CompanionDay({
      'name': '圆圆',
      'coat': 'peach',
      'experience': 24,
      'shop': [
        {'slot': 'head', 'id': 'cap'},
      ],
      'equipped': ['cap'],
    });
    await tester.pumpWidget(
      _shell(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showJourneyStory(
              context,
              _trip,
              day: day,
              onRespond: (choice) async => {
                'answer': 1,
                'stars': 3,
                'companion_reply': '我把它放回海里啦。',
              },
            ),
            child: const Text('故事'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('故事'));
    await tester.pumpAndSettle();
    final pig = tester.widget<Piglet>(find.byType(Piglet));
    expect(
      (pig.coat, pig.head, pig.experience, pig.animate),
      ('peach', 'cap', 24, false),
    );
    expect(
      tester.widget<CompanionBackdrop>(find.byType(CompanionBackdrop)).place,
      'bookshop',
    );
    await tester.tap(find.text('听听它记住了什么'));
    await tester.pumpAndSettle();
    expect(find.text('你说：把海螺轻轻放回岸边'), findsOneWidget);
    expect(find.text('圆圆说'), findsOneWidget);
    expect(find.textContaining('3 颗星星'), findsNothing);
    expect(find.text('合上手记'), findsOneWidget);
  });

  testWidgets('手记窄屏大字时能打开已归来的故事，旅途中不泄露标题', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final returned = {..._trip, 'ready': true};
    Json? selected;
    await tester.pumpWidget(
      _shell(
        SingleChildScrollView(
          child: TravelJournal(
            journeys: [
              returned,
              {..._trip, 'title': '还没回来', 'ready': false},
            ],
            onMood: () {},
            onStory: (trip) => selected = trip,
          ),
        ),
        scale: 2,
      ),
    );
    expect(find.text('还没回来'), findsNothing);
    final tile = find.text(returned['title']);
    await tester.ensureVisible(tile);
    await tester.tap(tile);
    expect(selected, same(returned));
    expect(tester.takeException(), isNull);
  });

  testWidgets('小屏大字体可滚动阅读并选择稍后回应或完整回复', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 480);
    addTearDown(tester.view.reset);
    final answers = <int>[];
    final receipt = Completer<Json>();
    await tester.pumpWidget(
      _shell(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showJourneyStory(
              context,
              _trip,
              onRespond: (choice) {
                answers.add(choice);
                return receipt.future;
              },
            ),
            child: const Text('读故事'),
          ),
        ),
        scale: 2,
      ),
    );
    for (final label in ['稍后回应', '把海螺轻轻放回岸边']) {
      await tester.tap(find.text('读故事'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<RoomObjectArt>(find.byType(RoomObjectArt)).id,
        'find_15',
      );
      await tester.ensureVisible(find.text(label));
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      if (label == '稍后回应') {
        expect(answers, isEmpty);
      } else {
        expect(answers, [1]);
        expect(find.textContaining('海浪来接它了'), findsNothing);
        expect(
          tester
              .widget<OutlinedButton>(
                find.widgetWithText(OutlinedButton, label),
              )
              .onPressed,
          isNull,
        );
        receipt.complete({
          'answer': 1,
          'companion_reply': '海浪来接它了。',
          'stars': 3,
        });
        await tester.pumpAndSettle();
        final reply = find.textContaining('海浪来接它了');
        expect(reply, findsOneWidget);
        await tester.ensureVisible(reply);
        expect(find.textContaining('3 颗星星'), findsOneWidget);
        expect(find.text('选一句回应'), findsNothing);
        await tester.ensureVisible(find.text('合上手记'));
        await tester.tap(find.text('合上手记'));
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('回应超时停留在故事里，只重试原句；重访只显示实际奖励', (tester) async {
    final submitted = <int>[];
    await tester.pumpWidget(
      _shell(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showJourneyStory(
              context,
              _trip,
              onRespond: (choice) async {
                submitted.add(choice);
                if (submitted.length == 1) {
                  throw DioException(
                    requestOptions: RequestOptions(path: '/respond'),
                    type: DioExceptionType.receiveTimeout,
                  );
                }
                return {
                  'answer': choice,
                  'companion_reply': '我记得这片海。',
                  'stars': 6,
                  'new_keepsake': false,
                };
              },
            ),
            child: const Text('读故事'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('读故事'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('听听它记住了什么'));
    await tester.pumpAndSettle();
    expect(find.text('我记得这片海。'), findsNothing);
    expect(find.textContaining('6 颗星星'), findsNothing);
    expect(find.text('稍后回应'), findsOneWidget);
    expect(
      tester
          .widget<OutlinedButton>(
            find.widgetWithText(OutlinedButton, '把海螺轻轻放回岸边'),
          )
          .onPressed,
      isNull,
    );
    await tester.tap(find.text('重试这句回应'));
    await tester.pumpAndSettle();
    expect(submitted, [0, 0]);
    expect(find.text('我记得这片海。'), findsOneWidget);
    expect(find.text('纪念品已在收藏中，这趟旅行获得 6 颗星星'), findsOneWidget);
  });

  testWidgets('服务端没有确认时不展示接话或奖励，故事可以重新打开', (tester) async {
    final failure = StateError('连接中断');
    Object? received;
    await tester.pumpWidget(
      _shell(
        Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              try {
                await showJourneyStory(
                  context,
                  _trip,
                  onRespond: (_) async => throw failure,
                );
              } catch (error) {
                received = error;
              }
            },
            child: const Text('读故事'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('读故事'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('听听它记住了什么'));
    await tester.pumpAndSettle();
    expect(received, same(failure));
    expect(find.text('伙伴说'), findsNothing);
    expect(find.textContaining('收下了'), findsNothing);
    await tester.tap(find.text('读故事'));
    await tester.pumpAndSettle();
    expect(find.text('选一句回应'), findsOneWidget);
  });

  testWidgets('选心情和留一句话在同一处完成，保存需主动选择心情', (tester) async {
    final api = _JournalApi();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: _shell(_journal),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('记心情'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '保存'))
          .onPressed,
      isNull,
    );
    await tester.tap(find.text('疲惫'));
    await tester.enterText(find.byType(TextField), '今晚想早点休息');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(api.saved.single['mood'], '疲惫');
    expect(api.saved.single['note'], '今晚想早点休息');
    expect(find.text('今晚想早点休息'), findsOneWidget);
  });
}
