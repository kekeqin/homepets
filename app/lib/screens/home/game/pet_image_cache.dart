import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';

/// A scene owns the decoded frames, including smaller copies still referenced
/// by the outgoing components during a window resize.
class PetImageCache {
  PetImageCache({AssetBundle? bundle}) : _bundle = bundle ?? rootBundle;

  final AssetBundle _bundle;
  final _ready = <String, _PetImageEntry>{};
  final _loading = <String, _PetImageEntry>{};
  final _pending = <_PetImageEntry, Completer<ui.Image?>>{};
  final _decoded = <ui.Image>[];
  bool _disposed = false;

  Future<ui.Image?> loadPetImage(String path, ui.Size displayPixels) {
    if (_disposed) return Future.value();
    // A window can shrink back while a larger decode is still pending.
    final ready = _ready[path];
    if (ready != null && ready.covers(displayPixels)) return ready.result;
    final current = _loading[path];
    if (current != null && current.covers(displayPixels)) return current.result;

    // Allow small changes in placement without decoding on every resize.
    final requested = displayPixels * 1.25;
    final minimum = current?.pixels ?? ready?.pixels ?? ui.Size.zero;
    final pixels = ui.Size(
      math.max(requested.width, minimum.width),
      math.max(requested.height, minimum.height),
    );
    // Several pets can request one pose at different sizes in a single frame.
    // Increase the target until the codec has committed to its output size.
    if (current != null && !current.targetFixed) {
      current.pixels = pixels;
      return current.result;
    }
    final entry = _PetImageEntry(pixels);
    _loading[path] = entry;
    return entry.result = _load(path, entry);
  }

  Future<ui.Image?> _load(String path, _PetImageEntry entry) async {
    // Bound both the asset read and native decode. Closing the room also
    // ends the wait for any in-flight frame, including background animations.
    final stop = Completer<ui.Image?>();
    _pending[entry] = stop;
    try {
      final image = await Future.any([
        _decode(path, entry),
        stop.future,
      ]).timeout(const Duration(seconds: 5));
      if (_disposed || image == null) return null;
      final ready = _ready[path];
      if (ready == null || entry.covers(ready.pixels)) _ready[path] = entry;
      return image;
    } finally {
      if (identical(_loading[path], entry)) _loading.remove(path);
      _pending.remove(entry);
    }
  }

  Future<ui.Image?> _decode(String path, _PetImageEntry entry) async {
    final bytes = await _bundle.load('assets/$path');
    if (!_pending.containsKey(entry)) return null;
    final buffer = await ui.ImmutableBuffer.fromUint8List(
      bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
    );
    final codec = await ui.instantiateImageCodecWithSize(
      buffer,
      getTargetSize: (width, height) {
        entry.targetFixed = true;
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
      if (!_pending.containsKey(entry)) {
        image.dispose();
        return null;
      }
      if (entry.pixels.isFinite) {
        entry.pixels = ui.Size(image.width.toDouble(), image.height.toDouble());
      }
      _decoded.add(image);
      return image;
    } finally {
      codec.dispose();
    }
  }

  void dispose() {
    _disposed = true;
    for (final stop in _pending.values) {
      stop.complete();
    }
    _pending.clear();
    _loading.clear();
    _ready.clear();
    for (final image in _decoded) {
      image.dispose();
    }
    _decoded.clear();
  }
}

class _PetImageEntry {
  _PetImageEntry(this.pixels);

  ui.Size pixels;
  bool targetFixed = false;
  late final Future<ui.Image?> result;

  bool covers(ui.Size size) =>
      pixels.width >= size.width && pixels.height >= size.height;
}
