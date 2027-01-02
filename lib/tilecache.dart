import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:http/http.dart' as http;
import 'db.dart';

/// يخزّن بلاطات الخريطة التي تُعرض أثناء الاتصال على الجهاز، فتظهر لاحقاً بلا إنترنت.
/// (أندرويد وويندوز. على الويب يتولى المتصفح التخزين المؤقت بنفسه.)
class CachedTileProvider extends TileProvider {
  CachedTileProvider();

  static LazyBox? box;
  static Box? times; // وقت تنزيل كل بلاطة
  /// بعد هذه المدة تُنزَّل البلاطة من جديد عند توفر الإنترنت
  static const maxAge = Duration(days: 30);
  static const maxBytes = 1500 * 1024 * 1024; // سقف التخزين ~1.5 غيغابايت

  static Future<void> init() async {
    if (kIsWeb) return;
    box = await Hive.openLazyBox('tiles');
    times = await Hive.openBox('tileTimes');
  }

  static int get totalBytes => (DB.meta.get('tileBytes') as int?) ?? 0;
  static int get count => box?.length ?? 0;

  static Future<void> put(String key, Uint8List bytes) async {
    final b = box;
    if (b == null) return;
    try {
      // عند تحديث بلاطة محفوظة نحسب فرق الحجم فقط
      final old = await b.get(key);
      final diff = bytes.length - (old is Uint8List ? old.length : 0);
      if (old == null && totalBytes + diff > maxBytes) return;
      await b.put(key, bytes);
      await times?.put(key, DateTime.now().millisecondsSinceEpoch);
      await DB.meta.put('tileBytes', totalBytes + diff);
    } catch (_) {}
  }

  static Future<void> clear() async {
    await box?.clear();
    await times?.clear();
    await DB.meta.put('tileBytes', 0);
  }

  /// البلاطات القديمة التي بلا تاريخ تُعتبر منتهية
  static bool isStale(String key) {
    final t = times?.get(key);
    return t is! int ||
        DateTime.now().millisecondsSinceEpoch - t > maxAge.inMilliseconds;
  }

  @override
  ImageProvider getImage(TileCoordinates c, TileLayer options) => _TileImage(
      getTileUrl(c, options),
      '${options.urlTemplate}#${c.z}/${c.x}/${c.y}',
      Map<String, String>.from(headers));
}

class _TileImage extends ImageProvider<_TileImage> {
  final String url, key;
  final Map<String, String> headers;
  const _TileImage(this.url, this.key, this.headers);

  @override
  Future<_TileImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(_TileImage k, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(codec: _load(decode), scale: 1);

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    Uint8List? bytes;
    try {
      final v = await CachedTileProvider.box?.get(key);
      if (v is Uint8List) bytes = v;
    } catch (_) {}
    if (bytes == null || CachedTileProvider.isStale(key)) {
      try {
        var req = http.get(Uri.parse(url), headers: headers);
        // لا ننتظر طويلاً إذا كانت لدينا نسخة محفوظة
        if (bytes != null) req = req.timeout(const Duration(seconds: 6));
        final r = await req;
        if (r.statusCode != 200) {
          throw NetworkImageLoadException(
              statusCode: r.statusCode, uri: Uri.parse(url));
        }
        bytes = r.bodyBytes;
        CachedTileProvider.put(key, bytes);
      } catch (_) {
        if (bytes == null) rethrow; // بلا إنترنت: نعرض النسخة المحفوظة
      }
    }
    return decode(await ui.ImmutableBuffer.fromUint8List(bytes));
  }

  @override
  bool operator ==(Object other) => other is _TileImage && other.key == key;

  @override
  int get hashCode => key.hashCode;
}
