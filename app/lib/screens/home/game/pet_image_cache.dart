import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';

/// A scene owns the decoded frames, including smaller copies still referenced
/// by the outgoing components during a window resize.
class PetImageCache {
  PetImageCache({AssetBundle? bundle}) : _bundle = bundle ?? rootBundle;

  final AssetBundle _bundle;
  final _entries = <String, _PetImageEntry>{};
  final _decoded = <ui.Image>[];
  bool _disposed = false;

  Future<ui.Image?> loadPetImage(String path, ui.Size displayPixels) {
    if (_disposed) return Future.value();
    final current = _entries[path];
    if (current != null &&
        current.pixels.width >= displayPixels.width &&
        current.pixels.height >= displayPixels.height) {
      return current.result;
    }

    // Allow small changes in placement without decoding on every resize.
    final requested = displayPixels * 1.25;
    final entry = _PetImageEntry(
      ui.Size(
        math.max(requested.width, current?.pixels.width ?? 0),
        math.max(requested.height, current?.pixels.height ?? 0),
      ),
    );
    _entries[path] = entry;
    return entry.result = _decode(path, entry);
  }

  Future<ui.Image?> _decode(String path, _PetImageEntry entry) async {
    try {
      final bytes = await _bundle.load('assets/$path');
      if (_disposed) return null;
      final buffer = await ui.ImmutableBuffer.fromUint8List(
        bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
      );
      final codec = await ui.instantiateImageCodecWithSize(
        buffer,
        getTargetSize: (width, height) {
          final scale = math.max(
            entry.pixels.width / width,
            entry.pixels.height / height,
          );
          if (scale >= 1 || scale <= 0) {
            entry.pixels = ui.Size.infinite;
            return const ui.TargetImageSize();
          }
          return ui.TargetImageSize(width: (width * scale).ceil());
        },
      );
      try {
        final image = (await codec.getNextFrame()).image;
        if (_disposed) {
          image.dispose();
          return null;
        }
        _decoded.add(image);
        return image;
      } finally {
        codec.dispose();
      }
    } catch (_) {
      if (identical(_entries[path], entry)) _entries.remove(path);
      rethrow;
    }
  }

  void dispose() {
    _disposed = true;
    _entries.clear();
    for (final image in _decoded) {
      image.dispose();
    }
    _decoded.clear();
  }
}

class _PetImageEntry {
  _PetImageEntry(this.pixels);

  ui.Size pixels;
  late final Future<ui.Image?> result;
}
