import 'package:flutter/material.dart';

import '../../widgets/app_modal_shell.dart';
import '../../widgets/source_scaled_rrect_border.dart';

const _textColor = Color(0xFF30251D);
const _width = 441.0;

/// Rows use the same coordinates as the original 441-wide artwork.
Future<T?> showHomeActionMenu<T extends Enum>(
  BuildContext context, {
  required bool useRootNavigator,
  required String barrierLabel,
  required String title,
  required List<(double, String, String, T)> rows,
  bool showBackButton = false,
}) {
  final tall = rows.length > 3;
  final height = tall ? 620.0 : 512.0;
  return showAppModalDialog<T>(
    context: context,
    useRootNavigator: useRootNavigator,
    barrierLabel: barrierLabel,
    blurSigma: 6,
    barrierTint: PickStarPetDialogTheme.barrierTint,
    beginScale: 0.96,
    beginYOffset: 16,
    pageBuilder: (dialogContext) => AppModalShell(
      layout: AppModalLayout(
        mobileWidthFactor: 1,
        mobileMaxWidth: 430,
        mobileHeightFactor: tall ? 0.90 : 0.86,
        mobileMaxHeight: tall ? 680 : 560,
        tabletWidthFactor: 0.44,
        tabletMaxWidth: 540,
        tabletHeightFactor: tall ? 0.84 : 0.80,
        tabletMaxHeight: tall ? 760 : 660,
        contentAspectRatio: _width / height,
      ),
      clipChild: false,
      child: FittedBox(
        child: SizedBox(
          width: _width,
          height: height,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              // Stretch only the visible crop of the 1024 × 1536 frame.
              Positioned.fill(
                child: ClipRect(
                  child: Stack(
                    children: [
                      Positioned(
                        left: -53 * _width / 946,
                        top: -118 * height / 1159,
                        width: _width * 1024 / 946,
                        height: height * 1536 / 1159,
                        child: Image.asset(
                          'assets/images/ui/setup/frame.webp',
                          fit: BoxFit.fill,
                          filterQuality: FilterQuality.high,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                top: showBackButton ? 44 : 36,
                height: showBackButton ? 36 : 48,
                child: Center(
                  child: Text(
                    title,
                    style: TextStyle(
                      color: _textColor,
                      fontFamily: 'PickStarPetFont',
                      fontSize: showBackButton ? 20 : 34,
                      fontWeight: showBackButton
                          ? FontWeight.w800
                          : FontWeight.w900,
                      height: 1,
                    ),
                  ),
                ),
              ),
              Positioned(
                top: showBackButton ? 28 : 0,
                left: showBackButton ? 28 : null,
                right: showBackButton ? null : 2,
                width: showBackButton ? 42 : 48,
                height: showBackButton ? 42 : 48,
                child: Semantics(
                  button: true,
                  label: showBackButton ? '返回' : '关闭设置',
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => Navigator.of(dialogContext).pop(),
                    child: Image.asset(
                      showBackButton
                          ? 'assets/images/ui/setup/about/icon_back.webp'
                          : 'assets/images/ui/family/12 (2).webp',
                      fit: BoxFit.contain,
                      filterQuality: FilterQuality.high,
                    ),
                  ),
                ),
              ),
              for (final (top, label, icon, action) in rows)
                _SettingsActionTile(
                  top: top,
                  title: label,
                  iconAsset: icon.startsWith('assets/')
                      ? icon
                      : 'assets/images/ui/setup/$icon.webp',
                  onTap: () => Navigator.of(dialogContext).pop(action),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _SettingsActionTile extends StatelessWidget {
  const _SettingsActionTile({
    required this.top,
    required this.title,
    required this.iconAsset,
    required this.onTap,
  });

  final double top;
  final String title;
  final String iconAsset;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: 34,
      top: top,
      width: 373,
      height: 100,
      child: Semantics(
        button: true,
        label: title,
        excludeSemantics: true,
        onTap: onTap,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: Stack(
              fit: StackFit.expand,
              clipBehavior: Clip.none,
              children: [
                Image.asset(
                  'assets/images/ui/setup/7 (1).webp',
                  fit: BoxFit.fill,
                  filterQuality: FilterQuality.high,
                ),
                const Positioned.fill(
                  child: IgnorePointer(
                    child: SourceScaledRRectBorder(
                      sourceSize: Size(409, 97),
                      sourceRect: Rect.fromLTRB(6, 4, 403, 91),
                      sourceRadius: Radius.elliptical(16, 18),
                      strokeWidth: 2.1,
                    ),
                  ),
                ),
                Positioned(
                  left: 0,
                  top: -1,
                  width: 102,
                  height: 102,
                  child: Image.asset(
                    iconAsset,
                    fit: BoxFit.contain,
                    filterQuality: FilterQuality.high,
                  ),
                ),
                Positioned(
                  left: 96,
                  top: 0,
                  bottom: 0,
                  right: 68,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: _textColor,
                        fontFamily: 'PickStarPetFont',
                        fontSize: 26,
                        fontWeight: FontWeight.w900,
                        height: 1.05,
                      ),
                    ),
                  ),
                ),
                Positioned(
                  right: 23,
                  top: 24,
                  width: 24,
                  height: 52,
                  child: Image.asset(
                    'assets/images/ui/setup/5 (2)_transparent.webp',
                    fit: BoxFit.contain,
                    filterQuality: FilterQuality.high,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
