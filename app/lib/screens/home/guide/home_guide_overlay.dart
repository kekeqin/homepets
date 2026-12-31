import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'home_guide_controller.dart';

const String _guideFingerAsset = 'assets/images/ui/login/finger1.webp';
const String _guideBubbleAsset = 'assets/images/ui/login/bubble.webp';
const double _guideFingerSize = 76.0;
const double _guideBubbleMinWidth = 184.0;
const double _guideBubbleMaxWidth = 224.0;
const double _guideBubbleWidthFactor = 0.54;
const double _guideBubbleAspectRatio = 1024 / 1536;
const double _guideBubbleTailYFraction = 0.70;
const double _guideBubbleFingerGap = 12.0;
// finger1.webp is 176x169; the visible fingertip is near pixel (41, 33).
const Offset _guideFingerTipFraction = Offset(0.235, 0.207);

typedef _GuideFingerTargetResolver = Offset Function(Rect targetRect);

class _GuideTextSegment {
  const _GuideTextSegment(this.text, {this.highlight = false});

  final String text;
  final bool highlight;
}

class _GuideBubbleCopy {
  const _GuideBubbleCopy(this.segments);

  final List<_GuideTextSegment> segments;

  TextSpan toTextSpan(TextStyle baseStyle) {
    const highlightStyle = TextStyle(color: Color(0xFFA53C2F));
    return TextSpan(
      children: [
        for (final segment in segments)
          TextSpan(
            text: segment.text,
            style: segment.highlight
                ? baseStyle.merge(highlightStyle)
                : baseStyle,
          ),
      ],
    );
  }
}

class _HomeGuideSpec {
  const _HomeGuideSpec({
    required this.step,
    required this.fingerTargetResolver,
    required this.hotspotInflate,
    required this.bubbleCopy,
  });

  final HomeGuideStep step;
  final _GuideFingerTargetResolver fingerTargetResolver;
  final double hotspotInflate;
  final _GuideBubbleCopy bubbleCopy;

  static _HomeGuideSpec forStep(HomeGuideStep step) {
    return switch (step) {
      HomeGuideStep.taskSticker => _taskSticker,
      HomeGuideStep.familyFrame => _familyFrame,
      HomeGuideStep.petArea => _petArea,
      HomeGuideStep.done => _done,
    };
  }

  static final _taskSticker = _HomeGuideSpec(
    step: HomeGuideStep.taskSticker,
    fingerTargetResolver: (target) => target.bottomRight - const Offset(2, 2),
    hotspotInflate: 20,
    bubbleCopy: const _GuideBubbleCopy([
      _GuideTextSegment('点击这里打开\n'),
      _GuideTextSegment('任务', highlight: true),
      _GuideTextSegment('面板'),
    ]),
  );

  static final _familyFrame = _HomeGuideSpec(
    step: HomeGuideStep.familyFrame,
    fingerTargetResolver: (target) => target.bottomRight - const Offset(2, 2),
    hotspotInflate: 20,
    bubbleCopy: const _GuideBubbleCopy([
      _GuideTextSegment('点击这里管理\n'),
      _GuideTextSegment('家庭成员', highlight: true),
    ]),
  );

  static final _petArea = _HomeGuideSpec(
    step: HomeGuideStep.petArea,
    fingerTargetResolver: (target) =>
        target.center + Offset(target.width * 0.12, target.height * 0.16),
    hotspotInflate: 10,
    bubbleCopy: const _GuideBubbleCopy([
      _GuideTextSegment('点这里查看\n'),
      _GuideTextSegment('宠物详情', highlight: true),
    ]),
  );

  static final _done = _HomeGuideSpec(
    step: HomeGuideStep.done,
    fingerTargetResolver: (target) => target.center,
    hotspotInflate: 0,
    bubbleCopy: const _GuideBubbleCopy([]),
  );
}

class _HomeGuideLayout {
  _HomeGuideLayout({
    required BuildContext context,
    required HomeGuideStep step,
    required Rect anchorRect,
    required Size screenSize,
  }) {
    spec = _HomeGuideSpec.forStep(step);
    final media = MediaQuery.of(context);
    // Return and skip share the strip above the message.
    final frame = Rect.fromLTRB(
      0,
      media.padding.top,
      screenSize.width,
      math.max(media.padding.top + 1, screenSize.height - media.padding.bottom),
    );
    final anchor = anchorRect.intersect(frame);
    final target = anchor.isEmpty
        ? Rect.fromCenter(center: frame.center, width: 48, height: 48)
        : anchor;
    hotspotRect = target.inflate(spec.hotspotInflate).intersect(frame);
    final targetPoint = spec.fingerTargetResolver(target);
    // Mirror at the edges before compromising fingertip accuracy.
    const fraction = _guideFingerTipFraction;
    flipX = frame.right - targetPoint.dx < 48 * (1 - fraction.dx);
    flipY = frame.bottom - targetPoint.dy < 48 * (1 - fraction.dy);
    final tip = Offset(
      flipX ? 1 - fraction.dx : fraction.dx,
      flipY ? 1 - fraction.dy : fraction.dy,
    );
    final available = math.min(
      flipX
          ? (targetPoint.dx - frame.left) / tip.dx
          : (frame.right - targetPoint.dx) / (1 - tip.dx),
      flipY
          ? (targetPoint.dy - frame.top) / tip.dy
          : (frame.bottom - targetPoint.dy) / (1 - tip.dy),
    );
    final side = math.min(
      frame.shortestSide,
      available.clamp(48.0, _guideFingerSize),
    );
    final hand = Rect.fromLTWH(
      (targetPoint.dx - side * tip.dx).clamp(
        frame.left,
        math.max(frame.left, frame.right - side),
      ),
      (targetPoint.dy - side * tip.dy).clamp(
        frame.top,
        math.max(frame.top, frame.bottom - side),
      ),
      side,
      side,
    );
    fingerRect = hand;
    final width = math.min(
      math.max(1.0, frame.width - 24),
      (frame.width * _guideBubbleWidthFactor).clamp(
        _guideBubbleMinWidth,
        _guideBubbleMaxWidth,
      ),
    );
    // At large sizes switch to a note with fewer decorative insets.
    large = media.textScaler.scale(16) > 17 || width < 182;
    final fontSize = large ? 16.0 : (width < 200 ? 14.0 : 15.0);
    textStyle = TextStyle(
      height: 1.2,
      fontFamily: Theme.of(context).textTheme.bodyMedium?.fontFamily,
      color: const Color(0xff56361F),
      fontSize: fontSize,
      fontWeight: FontWeight.w800,
    );
    final measure = TextPainter(
      text: spec.bubbleCopy.toTextSpan(textStyle),
      textAlign: TextAlign.center,
      textScaler: media.textScaler,
      textDirection: Directionality.of(context),
    )..layout(maxWidth: math.max(frame.width - 56, 1));
    final bubbleSize = large
        ? Size(
            measure.width.ceilToDouble() + 32,
            measure.height.ceilToDouble() + 26,
          )
        : Size(width, width * _guideBubbleAspectRatio);
    measure.dispose();
    final margin = math.min(
      12.0,
      math.max(0.0, (frame.width - bubbleSize.width) / 2),
    );
    final maxLeft = math.max(margin, frame.right - bubbleSize.width - margin);
    final maxTop = math.max(frame.top, frame.bottom - bubbleSize.height - 8);
    final minTop = math.min(frame.top + 60, maxTop);
    var bestScore = double.infinity;
    for (final right in const [false, true]) {
      final left = right
          ? hand.left - bubbleSize.width - _guideBubbleFingerGap
          : hand.right + _guideBubbleFingerGap;
      final aimTop =
          targetPoint.dy -
          bubbleSize.height * (large ? .5 : _guideBubbleTailYFraction);
      for (final top in [
        aimTop,
        hand.bottom + 10,
        hand.top - bubbleSize.height - 10,
        hotspotRect.bottom + 6,
        hotspotRect.top - bubbleSize.height - 6,
        minTop,
        maxTop,
      ]) {
        final rect = Rect.fromLTWH(
          left.clamp(margin, maxLeft),
          top.clamp(minTop, maxTop),
          bubbleSize.width,
          bubbleSize.height,
        );
        final tail = Offset(
          right ? rect.right : rect.left,
          rect.top +
              bubbleSize.height * (large ? .5 : _guideBubbleTailYFraction),
        );
        final overlap = rect.intersect(hotspotRect);
        final score =
            (tail - targetPoint).distance * 6 +
            (rect.left - left).abs() +
            (right ? 8 : 0) +
            (rect.contains(target.center) ? 5000 : 0) +
            (rect.overlaps(hand) ? (large ? 6000 : 60) : 0) +
            (overlap.isEmpty ? 0 : overlap.width * overlap.height * .04);
        if (score < bestScore) {
          bestScore = score;
          bubbleRect = rect;
          bubbleTailOnRight = right;
        }
      }
    }
  }

  late final _HomeGuideSpec spec;
  late final Rect hotspotRect, fingerRect;
  late final bool flipX, flipY, large;
  late final TextStyle textStyle;
  late Rect bubbleRect;
  late bool bubbleTailOnRight;
}

class HomeGuideOverlay extends StatelessWidget {
  const HomeGuideOverlay({
    super.key,
    required this.step,
    required this.anchorRect,
    required this.screenSize,
    this.targetAssetPath,
    this.targetAssetCropRect,
    required this.onHotspotTap,
    required this.onSkip,
  });

  final HomeGuideStep step;
  final Rect? anchorRect;
  final Size screenSize;
  final String? targetAssetPath;
  final Rect? targetAssetCropRect;
  final VoidCallback onHotspotTap;
  final VoidCallback onSkip;

  @override
  Widget build(BuildContext context) {
    final anchor = anchorRect;
    final layout = anchor == null
        ? null
        : _HomeGuideLayout(
            context: context,
            step: step,
            anchorRect: anchor,
            screenSize: screenSize,
          );

    return SizedBox.expand(
      child: Material(
        color: Colors.transparent,
        child: Stack(
          children: [
            Positioned.fill(
              child: IgnorePointer(
                child: KeyedSubtree(
                  key: const ValueKey('home_guide_background_scrim'),
                  child: const _GuideObjectGlow(
                    key: ValueKey('home_guide_target_glow'),
                  ),
                ),
              ),
            ),
            if (layout != null) ...[
              Positioned.fromRect(
                rect: layout.hotspotRect,
                child: Semantics(
                  button: true,
                  label: switch (step) {
                    HomeGuideStep.taskSticker => '打开任务面板',
                    HomeGuideStep.familyFrame => '打开家庭相框',
                    HomeGuideStep.petArea => '查看宠物详情',
                    HomeGuideStep.done => '',
                  },
                  onTap: onHotspotTap,
                  child: GestureDetector(
                    key: const ValueKey('home_guide_hotspot'),
                    excludeFromSemantics: true,
                    behavior: HitTestBehavior.opaque,
                    onTap: onHotspotTap,
                    child: const SizedBox.expand(),
                  ),
                ),
              ),
              Positioned.fromRect(
                rect: layout.bubbleRect,
                child: IgnorePointer(
                  child: ExcludeSemantics(
                    child: SizedBox.expand(
                      key: const ValueKey('home_guide_bubble'),
                      child: _GuideBubble(layout: layout),
                    ),
                  ),
                ),
              ),
              Positioned.fromRect(
                rect: layout.fingerRect,
                child: IgnorePointer(
                  child: SizedBox.expand(
                    key: const ValueKey('home_guide_finger'),
                    child: Transform.flip(
                      flipX: layout.flipX,
                      flipY: layout.flipY,
                      child: const _GuideFinger(),
                    ),
                  ),
                ),
              ),
            ],
            Positioned(
              top: 4,
              right: 12,
              child: SafeArea(
                bottom: false,
                left: false,
                child: OutlinedButton(
                  onPressed: onSkip,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    backgroundColor: const Color(0xFFFFFAED),
                    foregroundColor: const Color(0xFF684328),
                    side: const BorderSide(color: Color(0xFFE1C7A7)),
                  ),
                  child: const Text('跳过引导'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GuideBubble extends StatelessWidget {
  const _GuideBubble({required this.layout});

  final _HomeGuideLayout layout;

  @override
  Widget build(BuildContext context) {
    final right = layout.bubbleTailOnRight;
    final label = RichText(
      key: const ValueKey('home_guide_bubble_message'),
      softWrap: layout.large,
      maxLines: layout.large ? null : 2,
      overflow: TextOverflow.visible,
      textAlign: TextAlign.center,
      textWidthBasis: TextWidthBasis.longestLine,
      textScaler: MediaQuery.textScalerOf(context),
      text: layout.spec.bubbleCopy.toTextSpan(layout.textStyle),
    );
    if (layout.large) {
      return DecoratedBox(
        decoration: BoxDecoration(
          color: const Color(0xfffff9e8),
          border: Border.all(width: 2, color: const Color(0xff694024)),
          borderRadius: BorderRadius.circular(20),
          boxShadow: const [
            BoxShadow(color: Color(0x44562c15), offset: Offset(0, 3)),
          ],
        ),
        child: Center(child: label),
      );
    }
    final size = layout.bubbleRect.size;
    return Stack(
      fit: StackFit.expand,
      children: [
        Transform.scale(
          scaleX: right ? -1 : 1,
          child: Image.asset(
            _guideBubbleAsset,
            key: const ValueKey('home_guide_bubble_image'),
            fit: BoxFit.fill,
            filterQuality: FilterQuality.medium,
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(
            size.width * (right ? .22 : .24),
            size.height * .22,
            size.width * (right ? .28 : .22),
            size.height * .26,
          ),
          child: Center(child: label),
        ),
      ],
    );
  }
}

class _GuideFinger extends StatefulWidget {
  const _GuideFinger();

  @override
  State<_GuideFinger> createState() => _GuideFingerState();
}

class _GuideFingerState extends State<_GuideFinger>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 920),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.reset();
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final finger = Image.asset(
      _guideFingerAsset,
      excludeFromSemantics: true,
      fit: BoxFit.contain,
      filterQuality: FilterQuality.medium,
    );
    if (MediaQuery.disableAnimationsOf(context)) return finger;
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        final cycle = _controller.value;
        final press = cycle < 0.46
            ? Curves.easeOutCubic.transform(cycle / 0.46)
            : Curves.easeInCubic.transform((1 - cycle) / 0.54);
        final scale = 1 - (press * 0.055);
        return Transform.rotate(
          angle: press * 0.018,
          alignment: FractionalOffset(
            _guideFingerTipFraction.dx,
            _guideFingerTipFraction.dy,
          ),
          child: Transform.scale(
            scale: scale,
            alignment: FractionalOffset(
              _guideFingerTipFraction.dx,
              _guideFingerTipFraction.dy,
            ),
            child: CustomPaint(
              foregroundPainter: _GuideFingerTapPainter(progress: cycle),
              child: Opacity(opacity: 0.94 + press * 0.06, child: child),
            ),
          ),
        );
      },
      child: finger,
    );
  }
}

class _GuideFingerTapPainter extends CustomPainter {
  const _GuideFingerTapPainter({required this.progress});

  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) {
      return;
    }

    final pulse = progress < 0.56 ? progress / 0.56 : 0.0;
    if (pulse <= 0 || pulse >= 1) {
      return;
    }

    final center = Offset(
      size.width * _guideFingerTipFraction.dx,
      size.height * _guideFingerTipFraction.dy,
    );
    final eased = Curves.easeOutCubic.transform(pulse);
    final radius =
        ui.lerpDouble(
          size.shortestSide * 0.05,
          size.shortestSide * 0.16,
          eased,
        ) ??
        size.shortestSide * 0.12;
    final alpha = (1 - eased) * 0.36;
    final paint = Paint()
      ..color = const Color(0xFFFFF3B0).withValues(alpha: alpha)
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.4, size.shortestSide * 0.028)
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(center, radius, paint);
  }

  @override
  bool shouldRepaint(covariant _GuideFingerTapPainter oldDelegate) {
    return oldDelegate.progress != progress;
  }
}

class _GuideObjectGlow extends StatelessWidget {
  const _GuideObjectGlow({super.key});

  @override
  Widget build(BuildContext context) {
    return const SizedBox.expand();
  }
}
