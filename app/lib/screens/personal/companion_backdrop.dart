import 'package:flutter/material.dart';

import 'room_backdrop.dart';
import 'room_layout.dart';
import 'travel_backdrop.dart';

export 'room_layout.dart' show companionArtboard;

/// The scene, the journey bar and the area behind the list share one ground.
Color groundColor(String place, bool night) => switch (place) {
  'room' ||
  'bookshop' => night ? const Color(0xff786579) : const Color(0xffffd89f),
  _ => night ? const Color(0xff396865) : const Color(0xffa4df90),
};

class CompanionBackdrop extends StatelessWidget {
  const CompanionBackdrop({
    super.key,
    required this.away,
    this.place = '',
    this.night = false,
    this.toolbarBottom = 0,
  });
  final bool away;
  final String place;
  final bool night;
  final double toolbarBottom;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      size: companionArtboard,
      painter: _BackdropPainter(away, place, night, toolbarBottom),
    ),
  );
}

class _BackdropPainter extends CustomPainter {
  const _BackdropPainter(this.away, this.place, this.night, this.toolbarBottom);

  final bool away;
  final String place;
  final bool night;
  final double toolbarBottom;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    final ground = groundColor(place, night);
    if (place == 'room' || place == 'bookshop') {
      final room = RoomLayout(size);
      canvas.scale(room.scale);
      paintRoom(
        canvas,
        room: room,
        night: night,
        seaside: place == 'bookshop',
        floor: ground,
      );
    } else {
      paintTravelBackdrop(
        canvas,
        size,
        night: night,
        away: away,
        ground: ground,
        toolbarBottom: toolbarBottom,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_BackdropPainter old) =>
      away != old.away ||
      night != old.night ||
      place != old.place ||
      toolbarBottom != old.toolbarBottom;
}
