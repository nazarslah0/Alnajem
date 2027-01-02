import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

class _Job {
  final Uint8List bytes;
  final int maxSide, quality;
  const _Job(this.bytes, this.maxSide, this.quality);
}

Uint8List _compress(_Job j) {
  try {
    final src = img.decodeImage(j.bytes);
    if (src == null) return j.bytes;
    var im = img.bakeOrientation(src);
    if (math.max(im.width, im.height) > j.maxSide) {
      im = im.width >= im.height
          ? img.copyResize(im, width: j.maxSide)
          : img.copyResize(im, height: j.maxSide);
    }
    final out = Uint8List.fromList(
        im.hasAlpha ? img.encodePng(im) : img.encodeJpg(im, quality: j.quality));
    return out.length < j.bytes.length ? out : j.bytes;
  } catch (_) {
    return j.bytes;
  }
}

/// يصغّر الصورة (الضلع الأطول maxSide) ويضغطها. إن لم تصغر يعيد الأصل كما هو.
Future<Uint8List> compressImage(Uint8List bytes,
        {int maxSide = 1600, int quality = 80}) =>
    compute(_compress, _Job(bytes, maxSide, quality));

/// صور الخرائط تحتاج دقة أعلى من صور الدور.
Future<Uint8List> compressMapImage(Uint8List bytes) =>
    compressImage(bytes, maxSide: 3500, quality: 85);
