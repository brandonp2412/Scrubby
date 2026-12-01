import 'dart:typed_data';
import 'dart:ui' as ui;

import 'home_assistant.dart';

const _palette = [
  ui.Color(0xffa5c5ec),
  ui.Color(0xffa9d3bc),
  ui.Color(0xffeacb8c),
  ui.Color(0xffc5b7e4),
  ui.Color(0xffe6b4ac),
  ui.Color(0xff88cfd0),
];

ui.Color mapLayerColor(int type) => switch (type) {
  255 || 251 => const ui.Color(0xff344557),
  252 => const ui.Color(0xff718294),
  >= 200 => const ui.Color(0xffc4d5df),
  _ => _palette[(type % 100) % _palette.length],
};

/// Decode the run-length floor grid into one texture (one texel per map cell).
/// This preserves the exact reported geometry without GPU path tessellation.
class MapFloorRaster {
  MapFloorRaster._(this.width, this.height, this.pixels);

  final int width;
  final int height;
  final Uint8List pixels;

  factory MapFloorRaster.fromMap(DreameMapData map) {
    final bounds = map.bounds;
    final width = bounds.width.toInt(), height = bounds.height.toInt();
    final left = bounds.left.toInt(), top = bounds.top.toInt();
    final rgba = Uint32List(width * height);
    for (final entry in map.layers.entries) {
      final argb = mapLayerColor(entry.key).toARGB32();
      final r = (argb >> 16) & 255, g = (argb >> 8) & 255;
      final b = argb & 255, a = (argb >> 24) & 255;
      final pixel = Endian.host == Endian.little
          ? r | (g << 8) | (b << 16) | (a << 24)
          : (r << 24) | (g << 16) | (b << 8) | a;
      final runs = entry.value;
      for (var i = 0; i < runs.length; i += 3) {
        final start = (runs[i + 1] - top) * width + runs[i] - left;
        rgba.fillRange(start, start + runs[i + 2], pixel);
      }
    }
    return MapFloorRaster._(width, height, rgba.buffer.asUint8List());
  }

  Future<ui.Image> decode() async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(pixels);
    try {
      final descriptor = ui.ImageDescriptor.raw(
        buffer,
        width: width,
        height: height,
        pixelFormat: ui.PixelFormat.rgba8888,
      );
      try {
        final codec = await descriptor.instantiateCodec();
        try {
          return (await codec.getNextFrame()).image;
        } finally {
          codec.dispose();
        }
      } finally {
        descriptor.dispose();
      }
    } finally {
      buffer.dispose();
    }
  }
}
