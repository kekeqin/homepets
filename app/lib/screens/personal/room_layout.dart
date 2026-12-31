import 'dart:math' as math;
import 'dart:ui';

const companionArtboard = Size(400, 225);

/// Room dimensions in drawing units. The wallpaper and floor grow to fit
/// while each prop and its matching furniture share a uniform scale.
class RoomLayout {
  RoomLayout(Size size)
    : scale = math.min(
        size.width / companionArtboard.width,
        size.height / companionArtboard.height,
      ),
      _size = size;

  final double scale;
  final Size _size;
  double get width => _size.width / scale;
  double get height => _size.height / scale;
  double get extraWidth => width - companionArtboard.width;
  double get extraHeight => height - companionArtboard.height;
  Offset get window => Offset(extraWidth * .22, extraHeight * .60);
  Offset get desk => Offset(extraWidth * .82, extraHeight * .62);
  Offset get carpet => Offset(extraWidth / 2, extraHeight * .82);
  double get floorY => 149 + extraHeight * .64;

  /// The visible base of a room object lies at 7/8 of its square canvas.
  Rect furniture(String slot) {
    final (position, extent) = switch (slot) {
      'desk' => (desk + const Offset(330.5, 117.4), 29.0),
      'window' => (window + const Offset(55, 135.4), 37.0),
      _ => (window + const Offset(92, 135), 24.0),
    };
    final size = extent * scale;
    return Rect.fromCenter(
      center: position * scale - Offset(0, size * .375),
      width: size,
      height: size,
    );
  }
}
