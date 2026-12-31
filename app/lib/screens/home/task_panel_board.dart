import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../family/widgets/family_sprite_slice.dart';
import 'task_panel_row.dart';
import 'task_panel_sprite_catalog.dart';

/// Fit the board around the type, not the other way round. Its title and
/// footer have independent heights, leaving the paper between them to stretch.
class TaskBoardLayout {
  TaskBoardLayout({
    required Size viewport,
    required double safeTop,
    required TextScaler scaler,
    required int firstTask,
    required int count,
    required bool controls,
    required bool showStatus,
  }) {
    final space = math.max(1.0, viewport.height - safeTop - 16);
    final width = math.max(1.0, math.min(452.0, viewport.width - 16));
    final rowTarget = TaskPanelRow.minimumHeight(scaler);
    final desired =
        width * .37 +
        rowTarget * 4 +
        32 +
        48 +
        (controls ? 56 : 0) +
        (showStatus ? 48 : 0);
    final height = math.min(
      space,
      math.max(width * TaskBoardReferenceAsset.panelHeightRatio, desired),
    );
    bounds = Rect.fromCenter(
      center: Offset(
        viewport.width * .5,
        safeTop + (viewport.height - safeTop) * .5,
      ),
      width: width,
      height: height,
    );
    artScale = math.min(
      width / TaskBoardReferenceAsset.panelWidth,
      height / 580,
    );
    final rowsSpace =
        height - header - bottom - (controls ? 52 : 0) - (showStatus ? 48 : 0);
    final paging = count > 4 || count * (rowTarget + gap) - gap > rowsSpace;
    final onPage = ((rowsSpace - (paging ? 48 : 0) + gap) / (rowTarget + gap))
        .floor()
        .clamp(1, 4);
    pageCount = math.max(1, (count + onPage - 1) ~/ onPage);
    capacity = onPage;
    page = (firstTask ~/ capacity).clamp(0, pageCount - 1);
    rowHeight = math.max(
      rowTarget,
      math.min(
        rowTarget + 9,
        (rowsSpace - (pageCount > 1 ? 48 : 0) + gap) / capacity - gap,
      ),
    );
  }

  late final Rect bounds;
  late final double artScale;
  late final int capacity, page, pageCount;
  late final double rowHeight;

  double get header => 169 * artScale;
  double get bottom => 47 * artScale;
  double get inset => math.max(12, 41 * artScale);
  double get gap => 4;
  int get start => page * capacity;
  bool get hasPrevious => page > 0;
  bool get hasNext => page + 1 < pageCount;
}

class TaskBoardBackdrop extends StatelessWidget {
  const TaskBoardBackdrop({super.key, required this.layout});

  final TaskBoardLayout layout;

  @override
  Widget build(BuildContext context) {
    // Nine-slice in the original pixel grid. Keep the wooden corners, metal
    // clip and dotted header at a common scale even on landscape displays.
    const assetWidth = TaskBoardReferenceAsset.panelWidth;
    const clipWidth = TaskBoardReferenceAsset.clipWidth * .76;
    return FittedBox(
      fit: BoxFit.fill,
      child: SizedBox(
        width: layout.bounds.width / layout.artScale,
        height: layout.bounds.height / layout.artScale,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(
              top: TaskBoardReferenceAsset.boardTopOffset,
              child: Image.asset(
                TaskBoardReferenceAsset.board,
                centerSlice: const Rect.fromLTRB(60, 142, assetWidth - 60, 620),
                fit: BoxFit.fill,
                excludeFromSemantics: true,
                filterQuality: FilterQuality.high,
              ),
            ),
            Align(
              alignment: Alignment.topCenter,
              child: Image.asset(
                TaskBoardReferenceAsset.clip,
                width: clipWidth,
                excludeFromSemantics: true,
                filterQuality: FilterQuality.high,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class TaskPanelBoard extends StatelessWidget {
  const TaskPanelBoard({
    super.key,
    required this.layout,
    required this.onClose,
    required this.onPage,
    required this.rows,
    this.add,
    this.onPending,
    this.status,
  });

  final TaskBoardLayout layout;
  final VoidCallback onClose;
  final ValueChanged<int> onPage;
  final List<Widget> rows;
  final Widget? add, status;
  final VoidCallback? onPending;

  @override
  Widget build(BuildContext context) {
    final titleSize = (layout.artScale * 40).clamp(18.0, 30.0);
    final paw = Image.asset(
      TaskBoardReferenceAsset.pawLeft,
      excludeFromSemantics: true,
      height: titleSize * .8,
      filterQuality: FilterQuality.high,
    );
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          top: 83 * layout.artScale,
          height: 69 * layout.artScale,
          left: 42,
          right: 42,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                paw,
                const SizedBox(width: 4),
                Text(
                  '任务清单',
                  maxLines: 1,
                  style: TextStyle(
                    color: const Color(0xFF4A2014),
                    fontSize: titleSize,
                    fontWeight: FontWeight.w900,
                    height: 1.15,
                  ),
                ),
                const SizedBox(width: 4),
                Transform.flip(flipX: true, child: paw),
              ],
            ),
          ),
        ),
        Positioned(
          top: math.max(0, 42 * layout.artScale - 7),
          right: 0,
          child: Tooltip(
            message: '关闭',
            child: Semantics(
              button: true,
              label: '关闭',
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onClose,
                child: SizedBox.square(
                  dimension: 48,
                  child: Center(
                    child: Image.asset(
                      FamilyPopupAssets.closeButton,
                      width: math.min(46, layout.bounds.width * .116),
                      filterQuality: FilterQuality.high,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        Positioned.fill(
          left: layout.inset,
          right: layout.inset,
          top: layout.header,
          bottom: layout.bottom,
          child: LayoutBuilder(
            builder: (context, box) {
              final required =
                  (rows.isEmpty
                      ? 0
                      : rows.length * (layout.rowHeight + layout.gap) -
                            layout.gap) +
                  (layout.pageCount > 1 ? 48 : 0) +
                  (status != null ? 48 : 0) +
                  (add != null || onPending != null ? 52 : 0);
              final entries = [
                ?status,
                for (int i = 0; i < rows.length; i++) ...[
                  if (i > 0) SizedBox(height: layout.gap),
                  SizedBox(height: layout.rowHeight, child: rows[i]),
                ],
              ];
              final controls = [
                if (layout.pageCount > 1) _pager(),
                if (add != null || onPending != null) _footer(),
              ];
              // A floating keyboard or split view can leave less space than
              // one row. Allow vertical scrolling while keeping horizontal paging.
              if (required > box.maxHeight + .1) {
                return SingleChildScrollView(
                  key: ValueKey(layout.page),
                  child: Column(children: [...entries, ...controls]),
                );
              }
              return Column(
                children: [...entries, const Spacer(), ...controls],
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _pager() => Row(
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      _arrow(
        '上一页',
        Icons.chevron_left_rounded,
        layout.hasPrevious
            ? () => onPage(layout.start - layout.capacity)
            : null,
      ),
      Flexible(
        child: Semantics(
          liveRegion: true,
          label: '第 ${layout.page + 1} 页，共 ${layout.pageCount} 页',
          excludeSemantics: true,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                '${layout.page + 1} / ${layout.pageCount}',
                style: const TextStyle(
                  inherit: false,
                  fontFamily: 'sans-serif',
                  color: Color(0xff53341F),
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ),
      ),
      _arrow(
        '下一页',
        Icons.chevron_right_rounded,
        layout.hasNext ? () => onPage(layout.start + layout.capacity) : null,
      ),
    ],
  );

  Widget _arrow(String label, IconData icon, VoidCallback? onTap) {
    final active = onTap != null;
    return Semantics(
      label: label,
      button: true,
      container: true,
      enabled: active,
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: SizedBox.square(
          dimension: 48,
          child: Center(
            child: Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: active
                    ? const Color(0xff754827)
                    : const Color(0xffEBD8C2),
                borderRadius: BorderRadius.circular(13),
              ),
              child: Icon(
                icon,
                size: 28,
                color: active
                    ? const Color(0xffFFF6E2)
                    : const Color(0xff837669),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _footer() => SizedBox(
    height: 52,
    child: Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (onPending != null)
          Flexible(
            child: TextButton(
              onPressed: onPending,
              style: TextButton.styleFrom(
                minimumSize: const Size(48, 48),
                foregroundColor: const Color(0xFF4A2014),
                backgroundColor: const Color(0xFFFFF3D8),
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              child: const FittedBox(
                fit: BoxFit.scaleDown,
                child: Text('核对旧记录'),
              ),
            ),
          ),
        if (onPending != null && add != null) const SizedBox(width: 8),
        if (add != null)
          Flexible(child: SizedBox(width: 168, height: 51, child: add)),
      ],
    ),
  );
}
