import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/personal_service.dart';
import 'outfit_art.dart';
import 'personal_theme.dart';
import 'room_object_art.dart';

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
  });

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
        (home['journeys'] as List)
            .cast<Json>()
            .reversed
            .where((j) => j['keepsake'] == item['id'] && j['answer'] != null)
            .firstOrNull;
  }

  Future<void> preview(
    BuildContext context,
    String itemId,
    String? companionId,
  ) async {
    final result = await showModalBottomSheet<_ApplyPreview>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      constraints: const BoxConstraints(maxWidth: 560),
      backgroundColor: PersonalPalette.paper,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => Consumer(
        builder: (_, ref, _) {
          final state = ref.watch(homeProvider);
          // A failed refresh may carry a previous balance and membership.
          final home = state.hasError ? null : state.valueOrNull;
          final item = (home?['shop'] as List?)
              ?.cast<Json>()
              .where((item) => item['id'] == itemId)
              .firstOrNull;
          final changed =
              companionId != null &&
              home != null &&
              home['companion_id'] != companionId;
          if (home == null || item == null || changed) {
            return SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (state.hasError) const Text('未能同步衣橱，请重新加载后再试。'),
                  if (changed) const Text('伙伴已更换，请重新选择物品。'),
                  TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('返回衣橱'),
                  ),
                ],
              ),
            );
          }
          return _previewContents(ctx, home, item, companionId);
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
  ) {
    final price = item['price'] as int;
    final stars = home['stars'] as int;
    final owned = (home['owned'] as List).contains(item['id']);
    final equipped = (home['equipped'] as List).contains(item['id']);
    final discovery = owned && price == 0 ? discoverStory(home, item) : null;
    final locked = !owned && item['premium'] == true && home['premium'] != true;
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
    final (String label, _ApplyPreview? action) = switch ((owned, locked)) {
      (true, _) => (
        equipped ? '收起' : apply,
        () => onEquip(item, !equipped, companionId),
      ),
      (_, true) => ('查看会员', onPay),
      _ when canBuyAndApply => (
        '用 $price 颗星星兑换并$apply',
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
                  onPressed: () => Navigator.pop(ctx),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            Text(
              discovery == null
                  ? item.location
                  : '${item.location} · ${discovery['day']} · ${discovery['place']}',
              style: Theme.of(
                ctx,
              ).textTheme.bodyMedium?.copyWith(color: PersonalPalette.muted),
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
                '兑换需要 $price 颗星星，现有 $stars 颗。',
                style: Theme.of(ctx).textTheme.bodyMedium,
              ),
              if (locked) const Text('开通会员后可用星星兑换这件物品。'),
              const SizedBox(height: 10),
            ],
            FilledButton(
              onPressed: action == null
                  ? null
                  : () => Navigator.pop(ctx, action),
              child: Text(label, textAlign: TextAlign.center),
            ),
            if (canBuyAndApply)
              TextButton(
                onPressed: () => Navigator.pop<_ApplyPreview>(
                  ctx,
                  () => onRedeem(item, false, companionId),
                ),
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
    final state = ref.watch(homeProvider);
    final home = state.hasError ? null : state.valueOrNull;
    if (home?['shop'] == null) return const SizedBox.shrink();
    final owned = (home!['owned'] as List).cast<String>().toSet();
    final equipped = (home['equipped'] as List).cast<String>().toSet();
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
                selectedColor: PersonalPalette.pine,
                backgroundColor: PersonalPalette.surface,
                labelStyle: TextStyle(
                  color: shelf == page ? Colors.white : PersonalPalette.ink,
                  fontWeight: shelf == page ? FontWeight.w700 : FontWeight.w500,
                ),
                shape: const StadiumBorder(),
                side: BorderSide(
                  color: shelf == page
                      ? PersonalPalette.pine
                      : PersonalPalette.line,
                ),
                onSelected: (_) => onShelf(page),
              ),
          ],
        ),
        const SizedBox(height: 12),
        if (shelf == WardrobeShelf.themed && home['premium'] != true)
          const Padding(
            padding: EdgeInsets.only(bottom: 12),
            child: Text(
              '可以先预览主题款，开通会员后用星星兑换。',
              style: TextStyle(color: PersonalPalette.muted),
            ),
          ),
        if (items.isEmpty)
          DecoratedBox(
            decoration: BoxDecoration(
              color: PersonalPalette.surface,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: PersonalPalette.line),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
              child: Column(
                children: [
                  const Icon(
                    Icons.inventory_2_outlined,
                    color: PersonalPalette.pine,
                    size: 32,
                  ),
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
            items: items.toList(),
            equipped: equipped,
            owned: owned,
            onPreview: (id) =>
                preview(context, id, home['companion_id'] as String?),
          ),
      ],
    );
  }
}

class _WardrobeGrid extends StatefulWidget {
  const _WardrobeGrid({
    super.key,
    required this.items,
    required this.equipped,
    required this.owned,
    required this.onPreview,
  });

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
            final count =
                ((box.maxWidth + gap) / (142 * scale.clamp(1.0, 2.0) + gap))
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
                      item: item,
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
    required this.item,
    required this.owned,
    required this.equipped,
    required this.onTap,
  });
  final Json item;
  final bool owned, equipped;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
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
    return Semantics(
      button: true,
      label: '预览${item['title']}，${item.location}，$state',
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: PersonalPalette.surface,
        shape: RoundedRectangleBorder(
          side: BorderSide(
            color: equipped ? PersonalPalette.pine : PersonalPalette.line,
          ),
          borderRadius: BorderRadius.circular(16),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Ink(
                  height: 68,
                  decoration: BoxDecoration(
                    color: tint,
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
                      const Positioned(
                        right: 6,
                        top: 5,
                        child: Icon(
                          Icons.zoom_in,
                          size: 16,
                          color: PersonalPalette.muted,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  item['title'],
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    color: PersonalPalette.ink,
                    fontWeight: FontWeight.w700,
                  ),
                ),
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
                      color: owned
                          ? PersonalPalette.pine
                          : PersonalPalette.amber,
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        state,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: owned
                              ? PersonalPalette.pine
                              : PersonalPalette.amber,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
