import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/personal_service.dart';
import 'outfit_art.dart';
import 'personal_theme.dart';
import 'room_object_art.dart';
import 'wardrobe_choices.dart';
import 'wardrobe_egg.dart';

enum WardrobeShelf {
  owned('已拥有'),
  free('免费小铺'),
  themed('主题商店');

  const WardrobeShelf(this.label);
  final String label;
}

typedef _ApplyPreview = Future<void> Function();

enum _ItemKind {
  all('全部物品'),
  outfit('衣物'),
  furniture('家具'),
  keepsake('旅行纪念品');

  const _ItemKind(this.label);
  final String label;
}

extension on Json {
  bool get wearable => this['slot'] == 'head' || this['slot'] == 'neck';
  bool needsMembership(bool member) => this['premium'] == true && !member;
  _ItemKind get kind {
    if (wearable) return _ItemKind.outfit;
    return this['slot'] == 'keepsake'
        ? _ItemKind.keepsake
        : _ItemKind.furniture;
  }

  String get location => switch (this['slot']) {
    'head' => '头饰',
    'neck' => '颈饰',
    'desk' => '桌面',
    'window' => '窗边',
    'keepsake' => '旅行纪念品',
    _ => '房间装饰',
  };
}

/// Optional per-visit state kept by the page while a failed refresh hides the shelf.
class WardrobePreview {
  Key? _scope;
  WardrobeCategory? _category;
  String? _savedCoat, _coat;
  int? _preferred;
  int _destination = 0;

  void _sync(_Sections sections) {
    final changed = sections.key != _scope;
    if (changed) {
      _scope = sections.key;
      _category = null;
    }
    final saved = sections.home['coat'] as String?;
    if (changed || saved != _savedCoat) {
      _savedCoat = saved;
      _coat = null;
    }
    final preferred = sections.wardrobe.preferredDestination;
    if (changed || preferred != _preferred) {
      _preferred = preferred;
      _destination = preferred ?? 0;
    }
  }
}

class PersonalWardrobe extends ConsumerWidget {
  const PersonalWardrobe({
    super.key,
    required this.homeProvider,
    required this.shelf,
    required this.onShelf,
    required this.scene,
    required this.onEquip,
    required this.onRedeem,
    required this.onPay,
    required this.onStory,
    this.shop,
    this.startWithEgg = false,
    this.preview,
    this.initialCategory,
    this.onSwitchShelf,
    this.onCoat,
    this.onEgg,
    this.onTravel,
    this.preferredDestination,
    this.onPreviewDestination,
    this.onDestination,
    this.onShop,
    this.onRewards,
  });

  /// Null keeps the combined wardrobe for older entry points.
  final bool? shop;
  final bool startWithEgg;
  final WardrobePreview? preview;
  final WardrobeCategory? initialCategory;
  final ValueChanged<WardrobeCategory>? onSwitchShelf;
  final Future<void> Function(Json home, String coat)? onCoat;
  final Future<void> Function(Json home, Json selection)? onEgg;
  final VoidCallback? onTravel, onShop, onRewards;

  /// Previewing a place never confirms a trip or opens the paywall.
  final int? preferredDestination;
  final ValueChanged<int>? onPreviewDestination;
  final ValueChanged<int>? onDestination;
  final ProviderListenable<AsyncValue<Json>> homeProvider;
  final WardrobeShelf shelf;
  final ValueChanged<WardrobeShelf> onShelf;
  final Widget Function(Json home, Json? preview) scene;
  final Future<void> Function(
    Json item,
    bool wear,
    String? companionId,
  ) onEquip,
      onRedeem;
  final Future<void> Function(Json item) onStory;
  final Future<void> Function() onPay;

  Json? discoverStory(Json home, Json item) {
    final known = (home['discoveries'] as Json?)?[item['id']] as Json?;
    return known ??
        (home['journeys'] as List? ?? const [])
            .cast<Json>()
            .reversed
            .where((j) => j['keepsake'] == item['id'] && j['answer'] != null)
            .firstOrNull;
  }

  Future<void> _showPreview(
    BuildContext context,
    String itemId,
    String? companionId,
  ) async {
    final result = await showModalBottomSheet<_ApplyPreview>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      constraints: const BoxConstraints(maxWidth: 560),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (_) => Consumer(
        builder: (ctx, ref, _) {
          final state = ref.watch(homeProvider);
          // The previous snapshot may still be drawn, but never spent.
          final syncing = state.isLoading;
          if (syncing && !state.hasValue && !state.hasError) {
            return const LinearProgressIndicator(semanticsLabel: '正在核对星星和物品');
          }
          // A failed refresh may carry a previous balance and membership.
          final home = state.hasError ? null : state.valueOrNull;
          final item = (home?['shop'] as List?)
              ?.cast<Json>()
              .where((item) => item['id'] == itemId)
              .firstOrNull;
          final changed = home != null && home['companion_id'] != companionId;
          final missing =
              item == null ||
              (shop == false &&
                  !(home?['owned'] as List? ?? const []).contains(item['id']));
          if (home == null || missing || changed) {
            return SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (state.hasError) const Text('未能同步衣橱，请重新加载后再试。'),
                  if (changed) const Text('伙伴已更换，请重新选择物品。'),
                  if (missing && !changed && !state.hasError)
                    const Text('物品已变更，请重新选择。'),
                  TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('返回衣橱'),
                  ),
                ],
              ),
            );
          }

          void accept(_ApplyPreview action) {
            final latest = ref.read(homeProvider);
            if (latest.isLoading ||
                latest.hasError ||
                !identical(latest.valueOrNull, home)) {
              return;
            }
            Navigator.pop(ctx, action);
          }

          return Stack(
            children: [
              _previewContents(ctx, home, item, companionId, syncing, accept),
              if (syncing)
                const Positioned(
                  top: 0,
                  left: 24,
                  right: 24,
                  child: LinearProgressIndicator(semanticsLabel: '正在核对星星和物品'),
                ),
            ],
          );
        },
      ),
    );
    if (result != null && context.mounted) await result();
  }

  Widget _previewContents(
    BuildContext ctx,
    Json home,
    Json item,
    String? companionId,
    bool syncing,
    ValueChanged<_ApplyPreview> accept,
  ) {
    final price = item['price'] as int;
    final stars = home['stars'] as int;
    final owned = (home['owned'] as List).contains(item['id']);
    final equipped = (home['equipped'] as List).contains(item['id']);
    final discovery = owned && price == 0 ? discoverStory(home, item) : null;
    final locked = !owned && item.needsMembership(home['premium'] == true);
    final apply = item.wearable ? '穿戴' : '摆放';
    final canBuyAndApply =
        !owned && !locked && stars >= price && companionId != null;
    final replacement = (home['shop'] as List)
        .cast<Json>()
        .where(
          (other) =>
              other['id'] != item['id'] &&
              other['slot'] == item['slot'] &&
              (home['equipped'] as List).contains(other['id']),
        )
        .firstOrNull;
    final shortLabel =
        MediaQuery.textScalerOf(ctx).scale(15) * 12 >
        MediaQuery.sizeOf(ctx).width - 80;
    final (String label, _ApplyPreview? action) = switch ((owned, locked)) {
      (true, _) => (
        equipped ? '收起' : apply,
        () => onEquip(item, !equipped, companionId),
      ),
      (_, true) => ('查看会员', onPay),
      _ when canBuyAndApply => (
        shortLabel ? '兑换并$apply · $price 星' : '用 $price 颗星星兑换并$apply',
        () => onRedeem(item, true, companionId),
      ),
      _ when stars >= price => (
        '用 $price 颗星星兑换',
        () => onRedeem(item, false, companionId),
      ),
      _ => ('还差 ${price - stars} 颗星星', null),
    };
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    item['title'],
                    style: Theme.of(ctx).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: PersonalPalette.ink,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: '结束预览',
                  enableFeedback: false,
                  onPressed: () => Navigator.pop(ctx),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            Text(
              discovery == null
                  ? item.location
                  : '${item.location} · ${discovery['day']} · ${discovery['place']}',
              style: Theme.of(ctx).textTheme.bodyMedium?.copyWith(
                color: PersonalSurfaces.of(ctx).muted,
              ),
            ),
            const SizedBox(height: 12),
            scene(home, item),
            const SizedBox(height: 16),
            if (replacement != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  '$apply后将${item.wearable ? "换下" : "收起"}「${replacement["title"]}」，它会留在收藏中。',
                ),
              ),
            if (!owned) ...[
              Text(
                shortLabel
                    ? '需 $price 颗星，现有 $stars 颗'
                    : '兑换需要 $price 颗星星，现有 $stars 颗。',
                style: Theme.of(ctx).textTheme.bodyMedium,
              ),
              if (locked) const Text('开通会员后可用星星兑换这件物品。'),
              const SizedBox(height: 10),
            ],
            FilledButton(
              style: FilledButton.styleFrom(
                enableFeedback: false,
                padding: shortLabel
                    ? const EdgeInsets.symmetric(horizontal: 10, vertical: 10)
                    : null,
              ),
              onPressed: syncing || action == null
                  ? null
                  : () => accept(action),
              child: Text(label, textAlign: TextAlign.center),
            ),
            if (!owned && stars < price && onRewards != null)
              TextButton.icon(
                onPressed: () =>
                    Navigator.pop<_ApplyPreview>(ctx, () async => onRewards!()),
                icon: const Icon(Icons.stars_rounded),
                label: const Text('去看看能领的星星'),
              ),
            if (canBuyAndApply)
              TextButton(
                style: TextButton.styleFrom(enableFeedback: false),
                onPressed: syncing
                    ? null
                    : () => accept(() => onRedeem(item, false, companionId)),
                child: const Text('仅兑换到收藏'),
              ),
            if (discovery != null)
              TextButton.icon(
                onPressed: () =>
                    Navigator.pop<_ApplyPreview>(ctx, () => onStory(discovery)),
                icon: const Icon(Icons.auto_stories_outlined),
                label: const Text('重温发现它的故事'),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tones = PersonalSurfaces.of(context);
    final state = ref.watch(homeProvider);
    final home = state.hasError ? null : state.valueOrNull;
    if (home?['shop'] == null) return const SizedBox.shrink();
    final owned = (home!['owned'] as List).cast<String>().toSet();
    final equipped = (home['equipped'] as List).cast<String>().toSet();
    if (shop != null) {
      return AbsorbPointer(
        absorbing: state.isLoading,
        child: _Sections(
          key: ValueKey((
            homeProvider,
            shop,
            home['companion_id'],
            home['day'],
            startWithEgg,
            initialCategory,
          )),
          wardrobe: this,
          home: home,
          owned: owned,
          equipped: equipped,
        ),
      );
    }
    final items = (home['shop'] as List).cast<Json>().where(
      (item) => switch (shelf) {
        WardrobeShelf.owned => owned.contains(item['id']),
        WardrobeShelf.free => item['price'] > 0 && item['premium'] == false,
        WardrobeShelf.themed => item['price'] > 0 && item['premium'] == true,
      },
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        scene(home, null),
        const SizedBox(height: 14),
        Wrap(
          spacing: 6,
          runSpacing: 2,
          children: [
            for (final page in WardrobeShelf.values)
              ChoiceChip(
                label: Text(page.label),
                selected: shelf == page,
                materialTapTargetSize: MaterialTapTargetSize.padded,
                showCheckmark: false,
                selectedColor: tones.pine,
                backgroundColor: tones.surface,
                labelStyle: TextStyle(
                  color: shelf == page ? Colors.white : PersonalPalette.ink,
                  fontWeight: shelf == page ? FontWeight.w700 : FontWeight.w500,
                ),
                shape: const StadiumBorder(),
                side: BorderSide(
                  color: shelf == page ? tones.pine : tones.line,
                ),
                onSelected: (_) => onShelf(page),
              ),
          ],
        ),
        const SizedBox(height: 12),
        if (shelf == WardrobeShelf.themed && home['premium'] != true)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              '可以先预览主题款，开通会员后用星星兑换。',
              style: TextStyle(color: tones.muted),
            ),
          ),
        if (items.isEmpty)
          DecoratedBox(
            decoration: BoxDecoration(
              color: tones.surface,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: tones.line),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
              child: Column(
                children: [
                  Icon(Icons.inventory_2_outlined, color: tones.pine, size: 32),
                  const SizedBox(height: 8),
                  Text(
                    shelf == WardrobeShelf.owned
                        ? '旅行带回的纪念品和兑换的装扮会收在这里。'
                        : '这间小铺暂时没有物品。',
                    textAlign: TextAlign.center,
                  ),
                  if (shelf == WardrobeShelf.owned)
                    TextButton(
                      onPressed: () => onShelf(WardrobeShelf.free),
                      child: const Text('逛逛免费小铺'),
                    ),
                ],
              ),
            ),
          )
        else
          _WardrobeGrid(
            key: ValueKey(shelf),
            stars: home['stars'] as int,
            member: home['premium'] == true,
            shop: shelf != WardrobeShelf.owned,
            items: items.toList(),
            equipped: equipped,
            owned: owned,
            onPreview: (id) =>
                _showPreview(context, id, home['companion_id'] as String?),
          ),
      ],
    );
  }
}

enum WardrobeCategory {
  clothes('衣服', Icons.checkroom_rounded),
  furniture('家具', Icons.chair_rounded),
  keepsakes('纪念品', Icons.local_florist_rounded),
  egg('小伙伴', Icons.egg_alt_rounded),
  coat('配色', Icons.palette_rounded),
  travel('旅行', Icons.landscape_rounded);

  const WardrobeCategory(this.title, this.icon);
  final String title;
  final IconData icon;
}

class _Sections extends StatefulWidget {
  const _Sections({
    super.key,
    required this.wardrobe,
    required this.home,
    required this.owned,
    required this.equipped,
  });
  final PersonalWardrobe wardrobe;
  final Json home;
  final Set<String> owned, equipped;

  @override
  State<_Sections> createState() => _SectionsState();
}

class _SectionsState extends State<_Sections> {
  bool get shop => widget.wardrobe.shop!;
  late final _localPreview = WardrobePreview();
  WardrobePreview get _preview => widget.wardrobe.preview ?? _localPreview;
  WardrobeCategory get active => _preview._category ?? _initial;
  late final WardrobeCategory _initial = widget.wardrobe.startWithEgg && !shop
      ? WardrobeCategory.egg
      : categories.contains(widget.wardrobe.initialCategory)
      ? widget.wardrobe.initialCategory!
      : WardrobeCategory.clothes;
  bool saving = false;

  @override
  void initState() {
    super.initState();
    _preview._sync(widget);
  }

  @override
  void didUpdateWidget(_Sections oldWidget) {
    super.didUpdateWidget(oldWidget);
    _preview._sync(widget);
  }

  void _previewDestination(int place) {
    if (place == _preview._destination) return;
    setState(() => _preview._destination = place);
    widget.wardrobe.onPreviewDestination?.call(place);
  }

  Future<void> write(Future<void> Function() action) async {
    if (saving) return;
    setState(() => saving = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  List<WardrobeCategory> get categories => shop
      ? const [
          WardrobeCategory.clothes,
          WardrobeCategory.furniture,
          WardrobeCategory.coat,
          WardrobeCategory.travel,
        ]
      : const [
          WardrobeCategory.clothes,
          WardrobeCategory.furniture,
          WardrobeCategory.keepsakes,
          WardrobeCategory.egg,
          WardrobeCategory.coat,
        ];

  final _selectedChip = GlobalKey();
  (double, double, WardrobeCategory)? _lastLayout;

  void _revealSelected() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final chip = _selectedChip.currentContext;
      if (!mounted || chip == null) return;
      final object = chip.findRenderObject();
      final strip = Scrollable.maybeOf(chip, axis: Axis.horizontal);
      if (object != null && strip != null) {
        strip.position.ensureVisible(object, alignment: .5);
      }
    });
  }

  Widget categoryBar(bool compact, {bool rail = false}) {
    final tabs = categories;
    return LayoutBuilder(
      builder: (context, box) {
        final tones = PersonalSurfaces.of(context);
        final gap = compact ? 2.0 : 5.0;
        final unit = MediaQuery.textScalerOf(context).scale(13);
        final available = box.maxWidth - gap * (tabs.length - 1);
        double minimum(WardrobeCategory tab) =>
            (unit * tab.title.length + 4).clamp(48.0, double.infinity);
        final requiredWidth = tabs.fold(0.0, (sum, tab) => sum + minimum(tab));
        final fits = rail || requiredWidth <= available;
        final layout = (box.maxWidth, unit, active);
        if (layout != _lastLayout) {
          _lastLayout = layout;
          if (!fits) _revealSelected();
        }
        final equal = tabs.every(
          (tab) => minimum(tab) <= available / tabs.length,
        );
        Widget chip(WardrobeCategory category) {
          final selected = active == category;
          final color = selected ? Colors.white : tones.pine;
          return Semantics(
            key: selected ? _selectedChip : null,
            selected: selected,
            button: true,
            child: Material(
              color: selected ? tones.pine : tones.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(15),
                side: BorderSide(color: selected ? tones.pine : tones.line),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                enableFeedback: false,
                onTap: () => setState(() => _preview._category = category),
                child: Container(
                  alignment: Alignment.center,
                  constraints: const BoxConstraints(minHeight: 48),
                  padding: EdgeInsets.symmetric(
                    horizontal: fits ? 2 : 14,
                    vertical: compact ? 6 : 10,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (!compact) ...[
                        Icon(category.icon, size: 23, color: color),
                        const SizedBox(height: 3),
                      ],
                      Text(
                        category.title,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: selected ? color : PersonalPalette.ink,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        }

        if (rail) {
          const spacing = 6.0;
          return Wrap(
            spacing: spacing,
            runSpacing: spacing,
            children: [
              for (final tab in tabs)
                SizedBox(width: (box.maxWidth - spacing) / 2, child: chip(tab)),
            ],
          );
        }
        final row = Row(
          mainAxisSize: MainAxisSize.min,
          spacing: gap,
          children: [
            for (final tab in tabs)
              if (fits)
                Expanded(
                  flex: equal ? 1 : (minimum(tab) * 10).round(),
                  child: chip(tab),
                )
              else
                chip(tab),
          ],
        );
        return fits
            ? row
            : SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: row,
              );
      },
    );
  }

  bool expanded = false;

  Widget links({required bool compact, required bool rail}) {
    final link = widget.wardrobe.onSwitchShelf;
    final connect = link != null && active != WardrobeCategory.keepsakes;
    if (!compact && !connect) return const SizedBox(height: 14);
    return Wrap(
      alignment: rail ? WrapAlignment.center : WrapAlignment.spaceBetween,
      children: [
        if (compact)
          TextButton.icon(
            onPressed: () => setState(() => expanded = !expanded),
            icon: Icon(expanded ? Icons.expand_less : Icons.expand_more),
            label: Text(expanded ? '收起预览' : '看装扮'),
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 4),
            ),
          ),
        if (connect)
          TextButton.icon(
            onPressed: () => link(active),
            icon: const Icon(Icons.arrow_forward_rounded, size: 18),
            iconAlignment: IconAlignment.end,
            label: Text(shop ? '去背包' : '去商店'),
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 4),
            ),
          ),
      ],
    );
  }

  Widget items(BuildContext context) {
    final home = widget.home;
    final wardrobe = widget.wardrobe;
    final kind = switch (active) {
      WardrobeCategory.clothes => _ItemKind.outfit,
      WardrobeCategory.keepsakes => _ItemKind.keepsake,
      _ => _ItemKind.furniture,
    };
    final list = (home['shop'] as List)
        .cast<Json>()
        .where(
          (item) =>
              item.kind == kind &&
              (shop ? item['price'] > 0 : widget.owned.contains(item['id'])),
        )
        .toList();
    if (list.isEmpty) {
      final keepsakes = kind == _ItemKind.keepsake;
      return Column(
        children: [
          const SizedBox(height: 18),
          Icon(active.icon, size: 42, color: PersonalSurfaces.of(context).pine),
          const SizedBox(height: 10),
          Text(
            keepsakes
                ? '旅行中发现的小物件会留在这里。'
                : shop
                ? '暂未上架'
                : '还没有收藏，去商店挑一件吧。',
            textAlign: TextAlign.center,
          ),
          if (!shop && (keepsakes || wardrobe.onSwitchShelf == null))
            TextButton(
              onPressed: keepsakes ? wardrobe.onTravel : wardrobe.onShop,
              child: Text(keepsakes ? '去今天' : '逛逛商店'),
            ),
        ],
      );
    }

    // Rotate only the recommendation. The entire permanent catalog remains
    // available, with prices, ownership and entitlement from the server.
    String? featured;
    if (shop) {
      final date = DateTime.tryParse(home['day'] as String? ?? '');
      final index = date == null
          ? 0
          : DateTime.utc(
              date.year,
              date.month,
              date.day,
            ).difference(DateTime.utc(2025)).inDays;
      final pool = list
          .where(
            (item) =>
                !widget.owned.contains(item['id']) &&
                !item.needsMembership(home['premium'] == true),
          )
          .toList();
      if (pool.isNotEmpty) {
        final item = pool[index % pool.length];
        featured = item['id'] as String;
        list.remove(item);
        list.insert(0, item);
      }
    } else if (kind == _ItemKind.keepsake) {
      String date(Json item) =>
          wardrobe.discoverStory(home, item)?['day'] as String? ?? '';
      list.sort((a, b) => date(b).compareTo(date(a)));
    }
    return _WardrobeGrid(
      key: ValueKey(active),
      stars: home['stars'] as int,
      member: home['premium'] == true,
      items: list,
      owned: widget.owned,
      equipped: widget.equipped,
      featured: featured,
      shop: shop,
      discovery: kind == _ItemKind.keepsake
          ? (item) => wardrobe.discoverStory(home, item)
          : null,
      onPreview: (id) =>
          wardrobe._showPreview(context, id, home['companion_id'] as String?),
    );
  }

  @override
  Widget build(BuildContext context) {
    final wardrobe = widget.wardrobe;
    final home = widget.home;
    final coat = wardrobe.onCoat;
    final egg = wardrobe.onEgg;
    final screen = MediaQuery.sizeOf(context);
    final compact =
        screen.height < 700 || MediaQuery.textScalerOf(context).scale(14) >= 20;
    final rail = screen.height <= 480 && screen.width >= 540;
    final collection = switch (active) {
      WardrobeCategory.clothes ||
      WardrobeCategory.furniture ||
      WardrobeCategory.keepsakes => true,
      _ => false,
    };
    final body = switch (active) {
      WardrobeCategory.coat => WardrobeCoats(
        home: home,
        scene: wardrobe.scene,
        choice: _preview._coat,
        onPreview: (choice) => setState(() => _preview._coat = choice),
        onSave: coat == null || saving
            ? null
            : (choice) => write(() => coat(home, choice)),
      ),
      WardrobeCategory.egg => WardrobeEgg(
        home: home,
        onSave: egg == null || saving
            ? null
            : (choice) => write(() => egg(home, choice)),
      ),
      WardrobeCategory.travel => WardrobeTravel(
        home: home,
        place: _preview._destination,
        onPreview: _previewDestination,
        onTravel:
            wardrobe.onDestination ??
            (wardrobe.onTravel == null ? null : (_) => wardrobe.onTravel!()),
        onPay: wardrobe.onPay,
      ),
      _ => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!compact || expanded) wardrobe.scene(home, null),
          if (!rail)
            links(compact: compact, rail: false)
          else if (expanded)
            const SizedBox(height: 10),
          items(context),
        ],
      ),
    };
    if (rail) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: MediaQuery.textScalerOf(context).scale(13) > 21 ? 180 : 148,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                categoryBar(true, rail: true),
                if (collection) links(compact: true, rail: true),
              ],
            ),
          ),
          const SizedBox(width: 14),
          Expanded(child: body),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        categoryBar(compact),
        SizedBox(height: compact ? 5 : 14),
        body,
      ],
    );
  }
}

class _WardrobeGrid extends StatefulWidget {
  const _WardrobeGrid({
    super.key,
    required this.stars,
    required this.member,
    required this.items,
    required this.equipped,
    required this.owned,
    required this.onPreview,
    this.featured,
    required this.shop,
    this.discovery,
  });
  final String? featured;
  final bool shop, member;
  final int stars;
  final Json? Function(Json)? discovery;

  final List<Json> items;
  final Set<String> equipped, owned;
  final ValueChanged<String> onPreview;

  @override
  State<_WardrobeGrid> createState() => _WardrobeGridState();
}

class _WardrobeGridState extends State<_WardrobeGrid> {
  _ItemKind filter = _ItemKind.all;

  @override
  Widget build(BuildContext context) {
    final kinds = widget.items.map((item) => item.kind).toSet();
    final selected = kinds.contains(filter) ? filter : _ItemKind.all;
    final visible = widget.items.where(
      (item) => selected == _ItemKind.all || item.kind == selected,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (kinds.length > 1)
          Align(
            alignment: Alignment.centerLeft,
            child: PopupMenuButton<_ItemKind>(
              tooltip: '筛选物品类别',
              initialValue: selected,
              onSelected: (value) => setState(() => filter = value),
              itemBuilder: (_) => [
                for (final kind in _ItemKind.values)
                  if (kind == _ItemKind.all || kinds.contains(kind))
                    PopupMenuItem(value: kind, child: Text(kind.label)),
              ],
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: 12,
                  horizontal: 4,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.filter_list_rounded),
                    const SizedBox(width: 8),
                    Flexible(child: Text(selected.label)),
                    const Icon(Icons.arrow_drop_down),
                  ],
                ),
              ),
            ),
          ),
        LayoutBuilder(
          builder: (context, box) {
            const gap = 10.0;
            final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
            final minimum = MediaQuery.sizeOf(context).height < 480
                ? 252.0
                : 142.0;
            final count =
                ((box.maxWidth + gap) / (minimum * scale.clamp(1.0, 2.0) + gap))
                    .floor()
                    .clamp(1, 3);
            final width = (box.maxWidth - (count - 1) * gap) / count;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (final item in visible)
                  SizedBox(
                    width: width,
                    child: _WardrobeCard(
                      horizontal: width >= 245,
                      item: item,
                      stars: widget.stars,
                      member: widget.member,
                      featured: widget.featured == item['id'],
                      shop: widget.shop,
                      discovery: widget.discovery?.call(item),
                      equipped: widget.equipped.contains(item['id']),
                      owned: widget.owned.contains(item['id']),
                      onTap: () => widget.onPreview(item['id'] as String),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _WardrobeCard extends StatelessWidget {
  const _WardrobeCard({
    required this.horizontal,
    required this.item,
    required this.stars,
    required this.member,
    required this.owned,
    required this.equipped,
    required this.onTap,
    required this.featured,
    required this.shop,
    required this.discovery,
  });
  final bool featured, shop, member, horizontal;
  final int stars;
  final Json? discovery;
  final Json item;
  final bool owned, equipped;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tones = PersonalSurfaces.of(context);
    final id = item['id'] as String;
    final state = equipped
        ? (item.wearable ? '已穿戴' : '已摆放')
        : owned
        ? '已收藏'
        : '${item['price']} 颗星星';
    final tint = switch (id.split('_').first) {
      'rain' => const Color(0xffe2ecda),
      'sea' => const Color(0xffdceced),
      'night' => const Color(0xffe9e3f0),
      _ => const Color(0xfff1e7d5),
    };
    final missing = (item['price'] as int) - stars;
    final availability = switch ((shop, owned)) {
      (false, _) || (_, true) => '',
      _ when item.needsMembership(member) => '会员专享',
      _ when missing > 0 => '还差 $missing 颗',
      _ => '可兑换',
    };
    final badge = featured ? '今日推荐' : '';
    final memory = discovery == null
        ? null
        : '${discovery!['place']} · ${discovery!['day']}';
    final thumbnail = Ink(
      height: 68,
      decoration: BoxDecoration(
        color: tones.softNight ? Color.lerp(tint, tones.paper, .52) : tint,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (item.wearable)
            CustomPaint(
              size: const Size(82, 52),
              painter: OutfitSwatch(id, item['slot']),
            )
          else
            RoomObjectArt(id: id, size: 54),
          Positioned(
            right: 6,
            top: 5,
            child: Icon(Icons.zoom_in, size: 16, color: tones.muted),
          ),
        ],
      ),
    );
    final caption = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          item['title'],
          style: Theme.of(context).textTheme.titleSmall?.copyWith(
            color: PersonalPalette.ink,
            fontWeight: FontWeight.w700,
          ),
        ),
        if (memory != null)
          Text(memory, style: TextStyle(fontSize: 12, color: tones.muted)),
        const SizedBox(height: 3),
        Row(
          children: [
            Icon(
              equipped
                  ? Icons.check_circle_outline
                  : owned
                  ? Icons.inventory_2_outlined
                  : Icons.star_rounded,
              size: 16,
              color: owned ? tones.pine : tones.amber,
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                state,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: owned ? tones.pine : tones.amber,
                ),
              ),
            ),
          ],
        ),
        if (shop && (badge.isNotEmpty || availability.isNotEmpty))
          Wrap(
            spacing: 8,
            children: [
              if (badge.isNotEmpty)
                Text(
                  badge,
                  style: TextStyle(
                    fontSize: 12,
                    color: tones.amber,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              if (availability.isNotEmpty)
                Text(
                  availability,
                  style: TextStyle(
                    fontSize: 12,
                    color: missing <= 0 && !item.needsMembership(member)
                        ? tones.pine
                        : tones.muted,
                    fontWeight: FontWeight.bold,
                  ),
                ),
            ],
          ),
      ],
    );
    return Semantics(
      button: true,
      label:
          '预览${item['title']}，${item.location}，$badge $state $availability ${memory ?? ''}',
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: tones.surface,
        shape: RoundedRectangleBorder(
          side: BorderSide(
            color: equipped
                ? tones.pine
                : featured
                ? (tones.softNight ? tones.amber : PersonalPalette.energy)
                : tones.line,
            width: equipped || featured ? 2 : 1,
          ),
          borderRadius: BorderRadius.circular(16),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          enableFeedback: false,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: horizontal
                ? Row(
                    children: [
                      SizedBox(width: 88, child: thumbnail),
                      const SizedBox(width: 12),
                      Expanded(child: caption),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [thumbnail, const SizedBox(height: 8), caption],
                  ),
          ),
        ),
      ),
    );
  }
}
