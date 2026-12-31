import 'dart:async';
import 'package:dio/dio.dart';
import '../../core/jwt_payload.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../providers/auth_provider.dart';
import '../../services/personal_service.dart';
import 'personal_paper_dialog.dart';
import 'personal_theme.dart';

Widget _prompt({
  required bool personal,
  required String title,
  required Widget content,
  required List<Widget> actions,
}) {
  if (personal) {
    return PersonalPaperDialog(
      title: title,
      actions: actions,
      children: [content],
    );
  }
  return AlertDialog(
    scrollable: true,
    title: Text(title),
    content: content,
    actions: actions,
  );
}

Future<String?> askText(
  BuildContext context,
  String title, {
  String initial = '',
  int max = 100,
  PersonalInput? field,
  String? hint,
  bool oneTimeCode = false,
  bool personal = true,
}) async {
  var value = initial;
  return showDialog<String>(
    useRootNavigator: false,
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (context, update) {
        final issue = field?.error(value);
        final decoration = personal
            ? personalFieldDecoration(ctx, hintText: hint)
            : InputDecoration(hintText: hint);
        void submit(String raw) {
          if (field?.error(raw) != null) return;
          final text = field?.normalize(raw) ?? raw.trim();
          if (text.isNotEmpty) Navigator.pop(ctx, text);
        }

        return _prompt(
          personal: personal,
          title: title,
          content: TextFormField(
            initialValue: initial,
            autofocus: true,
            maxLength: field == null ? max : null,
            keyboardType: oneTimeCode
                ? TextInputType.number
                : TextInputType.text,
            autofillHints: oneTimeCode
                ? const [AutofillHints.oneTimeCode]
                : null,
            textInputAction: TextInputAction.done,
            onFieldSubmitted: submit,
            decoration: decoration.copyWith(
              counterText: field?.counter(value),
              errorText: value.isEmpty ? null : issue,
              errorMaxLines: 8,
            ),
            onChanged: (s) => update(() => value = s),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: issue == null ? () => submit(value) : null,
              child: const Text('确定'),
            ),
          ],
        );
      },
    ),
  );
}

Future<bool> confirm(
  BuildContext context,
  String title,
  String body, {
  bool personal = true,
}) async =>
    await showDialog<bool>(
      useRootNavigator: false,
      context: context,
      builder: (ctx) => _prompt(
        personal: personal,
        title: title,
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('确定'),
          ),
        ],
      ),
    ) ??
    false;

Future<(String, Json)?> ownerCredentials(
  BuildContext context,
  WidgetRef ref, {
  bool personal = false,
  int? Function()? activePage,
}) async {
  final user = ref.read(authProvider).user;
  if (user == null) return null;
  final phone = user.phone;
  if (phone != null) {
    if (!await confirm(
      context,
      '验证个人身份',
      '将验证码发送至尾号 ${phone.substring(phone.length - 4)} 的手机。',
      personal: personal,
    )) {
      return null;
    }
    if (!context.mounted || ref.read(authProvider).user?.id != user.id) {
      return null;
    }
    // Snapshot after our own prompt closes. Navigation during the request
    // must not bring the code entry dialog to a different screen.
    final page = activePage?.call();
    if (activePage != null && page == null) return null;
    await ref.read(authServiceProvider).sendSmsCode(phone: phone);
    if (!context.mounted ||
        ref.read(authProvider).user?.id != user.id ||
        activePage?.call() != page) {
      return null;
    }
    final code = await askText(
      context,
      '输入短信验证码',
      max: 8,
      oneTimeCode: true,
      personal: personal,
    );
    if (code == null ||
        !context.mounted ||
        ref.read(authProvider).user?.id != user.id) {
      return null;
    }
    return ('login', {'phone': phone, 'code': code});
  }
  final page = activePage?.call();
  if (activePage != null && page == null) return null;
  final apple = await ref.read(appleSignInServiceProvider).signIn();
  if (!context.mounted ||
      ref.read(authProvider).user?.id != user.id ||
      activePage?.call() != page) {
    return null;
  }
  return (
    'apple',
    {
      'identity_token': apple.identityToken,
      'nonce': apple.nonce,
      'authorization_code': apple.authorizationCode,
    },
  );
}

bool get _inForeground {
  final state = WidgetsBinding.instance.lifecycleState;
  return state == null || state == AppLifecycleState.resumed;
}

Future<String?> verifyOwner(
  BuildContext context,
  WidgetRef ref, {
  required int? Function() activePage,
}) async {
  final service = ref.read(personalServiceProvider);
  final credentials = await ownerCredentials(
    context,
    ref,
    personal: true,
    activePage: activePage,
  );
  if (credentials == null || !context.mounted) return null;
  final page = activePage();
  if (page == null) return null;
  final lifecycle = WidgetsBinding.instance.lifecycleState;
  if (lifecycle == AppLifecycleState.hidden ||
      lifecycle == AppLifecycleState.paused ||
      lifecycle == AppLifecycleState.detached) {
    return null;
  }
  // Start watching after the system Apple sign-in sheet or SMS input is done.
  var interrupted = false;
  final listener = AppLifecycleListener(
    onStateChange: (state) {
      if (state != AppLifecycleState.resumed) interrupted = true;
    },
  );
  try {
    final proof = await service.verify(credentials.$1, credentials.$2);
    if (interrupted ||
        !_inForeground ||
        !context.mounted ||
        activePage() != page) {
      return null;
    }
    return proof;
  } finally {
    listener.dispose();
  }
}

class PrivateJournal extends ConsumerStatefulWidget {
  const PrivateJournal({
    super.key,
    required this.proof,
    required this.companionId,
  });
  final String proof;
  final String? companionId;
  @override
  ConsumerState<PrivateJournal> createState() => _JournalState();
}

class _JournalState extends ConsumerState<PrivateJournal>
    with WidgetsBindingObserver {
  late final String companionId;
  late Future<List<Json>> entries;
  bool busy = false;
  Timer? expiry;
  int? owner;
  bool locked = false;
  Json? draft;
  String? draftNoteError;
  bool waitingForReceipt = false;
  bool journalReady = false;
  bool spaceChanged = false;
  String? journalKey;
  bool get unlocked =>
      mounted &&
      !locked &&
      !spaceChanged &&
      ref.read(authProvider).user?.id == owner;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    owner = ref.read(authProvider).user?.id;
    companionId = widget.companionId ?? '';
    final expiresAt = readJwtExpiry(widget.proof);
    final now = DateTime.now();
    if (!_inForeground || (expiresAt != null && !expiresAt.isAfter(now))) {
      locked = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => closeLockedRoute());
      return;
    }
    if (expiresAt != null) {
      expiry = Timer(expiresAt.difference(now), lock);
    }
    if (companionId.trim().isEmpty || companionId == 'unadopted') {
      spaceChanged = true;
      return;
    }
    entries = readEntries();
  }

  @override
  void dispose() {
    expiry?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) lock();
  }

  void lock() {
    if (!mounted || locked) return;
    setState(() {
      locked = true;
      draft = null;
    });
    closeLockedRoute();
  }

  void closeLockedRoute() {
    if (!mounted) return;
    final route = ModalRoute.of(context);
    if (route == null || !route.isActive) return;
    final navigator = Navigator.of(context);
    navigator.popUntil((r) => r == route || r.isFirst);
    if (route.isCurrent && navigator.canPop()) navigator.pop();
  }

  bool proofRejected(Object error) =>
      error is DioException &&
      (error.response?.statusCode == 401 || error.response?.statusCode == 403);

  void invalidateSpace() {
    if (!unlocked) return;
    setState(() {
      spaceChanged = true;
      journalReady = false;
      journalKey = null;
      draft = null;
      waitingForReceipt = false;
    });
  }

  void handleRejection(Object error) {
    if (!unlocked) return;
    if (error is DioException &&
        error.response?.headers.value('X-Journal-Conflict') == 'companion') {
      invalidateSpace();
      return;
    }
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('请重新验证身份后打开心情手记')));
    lock();
  }

  Future<List<Json>> readEntries() async {
    journalReady = false;
    try {
      final snapshot = await ref
          .read(personalServiceProvider)
          .moods(
            widget.proof,
            journalKey: journalKey,
            companionId: companionId,
          );
      if (!unlocked) return [];
      final key = snapshot.key;
      if (key == null ||
          key.trim().isEmpty ||
          (journalKey != null && journalKey != key)) {
        invalidateSpace();
        return [];
      }
      setState(() {
        journalKey = key;
        journalReady = true;
      });
      return snapshot.entries;
    } catch (error) {
      if (!proofRejected(error)) rethrow;
      handleRejection(error);
      return [];
    }
  }

  Future<void> change(Future<bool> Function() fn) async {
    if (busy || !unlocked || !journalReady) return;
    setState(() => busy = true);
    try {
      if (await fn() && unlocked) {
        setState(() => entries = readEntries());
      }
    } catch (e) {
      if (proofRejected(e)) {
        handleRejection(e);
      } else if (mounted && unlocked) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(personalError(e))));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<bool> add() async {
    String? mood = draft?['mood'];
    String note = draft?['note'] ?? '';
    String? noteError = draft == null ? null : draftNoteError;
    const field = PersonalInput.note;
    final entry = await showDialog<Json>(
      useRootNavigator: false,
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, update) => Dialog(
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 12,
          ),
          backgroundColor: PersonalSurfaces.of(context).surface,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Semantics(
                    header: true,
                    namesRoute: true,
                    child: Text(
                      '此刻感觉如何？',
                      style: Theme.of(context).textTheme.headlineSmall
                          ?.copyWith(
                            fontWeight: FontWeight.bold,
                            color: PersonalPalette.ink,
                          ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (final feeling in ['平静', '开心', '疲惫', '烦闷', '期待'])
                        ChoiceChip(
                          selected: mood == feeling,
                          selectedColor: PersonalSurfaces.of(context).sage,
                          label: Text(feeling),
                          onSelected: (_) => update(() => mood = feeling),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    initialValue: note,
                    minLines: 2,
                    maxLines: 4,
                    decoration: InputDecoration(
                      labelText: '留一句话（可选）',
                      border: const OutlineInputBorder(),
                      counterText: field.counter(note),
                      errorText: field.error(note) ?? noteError,
                      errorMaxLines: 8,
                    ),
                    onChanged: (value) => update(() {
                      note = value;
                      noteError = null;
                    }),
                  ),
                  Wrap(
                    spacing: 8,
                    alignment: WrapAlignment.end,
                    children: [
                      TextButton(
                        onPressed: () => Navigator.pop(dialog),
                        child: const Text('取消'),
                      ),
                      FilledButton(
                        onPressed: mood == null || field.error(note) != null
                            ? null
                            : () {
                                if (field.error(note) != null) return;
                                Navigator.pop(dialog, {
                                  'mood': mood,
                                  'note': note,
                                });
                              },
                        child: const Text('保存'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (!unlocked || !journalReady || entry == null) return false;
    entry['journal_key'] = journalKey;
    entry['submission_id'] = newPersonalSubmissionId();
    return save(entry);
  }

  Future<bool> save(Json entry) async {
    try {
      await ref
          .read(personalServiceProvider)
          .saveMood(widget.proof, companionId, entry);
      if (unlocked) {
        setState(() {
          draft = null;
          waitingForReceipt = false;
        });
      }
      return true;
    } catch (error) {
      final status = error is DioException ? error.response?.statusCode : null;
      if (unlocked && !proofRejected(error)) {
        final rejected =
            status != null && status >= 400 && status < 500 && status != 408;
        setState(() {
          if (status == 410 || status == 409) {
            draft = null;
            waitingForReceipt = false;
            entries = readEntries();
          } else {
            waitingForReceipt = waitingForReceipt || !rejected;
            draft = entry;
            draftNoteError = personalFieldError(error, PersonalInput.note);
          }
        });
      }
      rethrow;
    }
  }

  @override
  Widget build(BuildContext context) {
    final tones = PersonalSurfaces.of(context);
    final currentOwner = ref.watch(authProvider.select((s) => s.user?.id));
    if (owner != currentOwner || locked) {
      if (!locked) WidgetsBinding.instance.addPostFrameCallback((_) => lock());
      return const Scaffold(body: Center(child: Icon(Icons.lock_outline)));
    }
    if (spaceChanged) {
      return Scaffold(
        backgroundColor: tones.paper,
        appBar: AppBar(title: const Text('我的心情')),
        body: const Center(child: Text('伙伴已更新，请重新打开手记')),
      );
    }
    return Scaffold(
      backgroundColor: tones.paper,
      appBar: AppBar(
        backgroundColor: tones.paper,
        foregroundColor: PersonalPalette.ink,
        title: const Text('我的心情'),
        actions: [
          if (waitingForReceipt)
            TextButton(
              onPressed: busy
                  ? null
                  : () => change(() async {
                      if (!await confirm(
                            context,
                            '放弃这次重试？',
                            '本机待确认的草稿会清除。如果这条心情已经同步，仍可在手记中查看。',
                          ) ||
                          !unlocked) {
                        return false;
                      }
                      setState(() {
                        draft = null;
                        waitingForReceipt = false;
                      });
                      return true;
                    }),
              child: const Text('放弃重试'),
            ),
          IconButton(
            tooltip: '清空心情',
            icon: const Icon(Icons.delete_sweep_outlined),
            onPressed: busy || !journalReady
                ? null
                : () => change(() async {
                    if (await confirm(
                          context,
                          '清空心情记录？',
                          '此操作会同步到其他设备。宠物和旅行手记将保留。',
                        ) &&
                        unlocked) {
                      await ref
                          .read(personalServiceProvider)
                          .erase(
                            '/moods',
                            widget.proof,
                            journalKey: journalKey,
                            companionId: companionId,
                          );
                      draft = null;
                      waitingForReceipt = false;
                      return true;
                    }
                    return false;
                  }),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: tones.pine,
        foregroundColor: Colors.white,
        onPressed: busy || !journalReady
            ? null
            : () => change(waitingForReceipt ? () => save(draft!) : add),
        icon: const Icon(Icons.edit_outlined),
        label: Text(
          waitingForReceipt
              ? '重试保存心情'
              : draft == null
              ? '记心情'
              : '继续写心情',
        ),
      ),
      body: SafeArea(
        top: false,
        child: FutureBuilder<List<Json>>(
          key: ObjectKey(entries),
          future: entries,
          builder: (context, s) {
            if (s.hasError) {
              return Center(
                child: TextButton(
                  onPressed: () => setState(() => entries = readEntries()),
                  child: Text(
                    '${personalError(s.error!)} 点此重试',
                    textAlign: TextAlign.center,
                  ),
                ),
              );
            }
            if (!s.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            if (s.data!.isEmpty) {
              return Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.edit_note_rounded,
                        size: 40,
                        color: tones.pine,
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        '从今天的一次心情开始',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          color: PersonalPalette.ink,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '选一个心情，也可以给自己留一句话。',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: tones.muted),
                      ),
                    ],
                  ),
                ),
              );
            }
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 96),
              children: [
                for (final e in s.data!)
                  Card(
                    color: tones.surface,
                    elevation: 0,
                    clipBehavior: Clip.antiAlias,
                    margin: const EdgeInsets.only(bottom: 10),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(18),
                      side: BorderSide(color: tones.line),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 8, 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      e['day'],
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall
                                          ?.copyWith(color: tones.muted),
                                    ),
                                    Text(
                                      e['mood'],
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleMedium
                                          ?.copyWith(
                                            color: PersonalPalette.ink,
                                            fontWeight: FontWeight.bold,
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                tooltip: '删除这条心情',
                                icon: const Icon(Icons.delete_outline),
                                onPressed: busy || !journalReady
                                    ? null
                                    : () => change(() async {
                                        if (await confirm(
                                              context,
                                              '删除这条心情？',
                                              '删除后无法恢复。',
                                            ) &&
                                            unlocked) {
                                          await ref
                                              .read(personalServiceProvider)
                                              .erase(
                                                '/moods/${e["id"]}',
                                                widget.proof,
                                                journalKey: journalKey,
                                                companionId: companionId,
                                              );
                                          return true;
                                        }
                                        return false;
                                      }),
                              ),
                            ],
                          ),
                          if ((e['note'] as String).isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 6, right: 8),
                              child: Text(
                                e['note'],
                                style: Theme.of(context).textTheme.bodyLarge
                                    ?.copyWith(
                                      height: 1.5,
                                      color: PersonalPalette.ink,
                                    ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}
