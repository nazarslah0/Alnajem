import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'db.dart';

Future<File> _file(String h, String ext) async {
  final dir = Directory('${(await getApplicationDocumentsDirectory()).path}/alnajem_videos');
  await dir.create(recursive: true);
  final f = File('${dir.path}/$h.$ext');
  // ترحيل فيديو قديم كان ينتظر الرفع داخل Hive
  if (!await f.exists() && DB.videos.containsKey(h)) {
    await f.writeAsBytes(await DB.videos.get(h) as Uint8List, flush: true);
    await DB.videos.delete(h);
  }
  return f;
}

/// ينسخ الفيديو على دفعات دون تحميله في الذاكرة.
Future<Map<String, dynamic>?> storeVideo(PlatformFile p) async {
  if (p.path == null) return null;
  final src = File(p.path!);
  final h = (await sha1.bind(src.openRead()).first).toString();
  final ext = (p.extension ?? 'mp4').toLowerCase();
  final dst = await _file(h, ext);
  if (!await dst.exists()) {
    final tmp = await src.copy('${dst.path}.tmp');
    await tmp.rename(dst.path);
  }
  return {'h': h, 'ext': ext, 'size': await dst.length()};
}

Future<int?> videoLength(String h, String ext) async {
  final f = await _file(h, ext);
  return await f.exists() ? f.length() : null;
}

Future<Uint8List> readVideo(String h, String ext, int start, int end) async {
  final r = await (await _file(h, ext)).open();
  try {
    await r.setPosition(start);
    return await r.read(math.max(0, end - start));
  } finally {
    await r.close();
  }
}

/// يعيد دالة التشغيل، أو null إن لم يكن الفيديو في هذا الجهاز.
Future<void Function()?> localPlayer(String h, String ext) async {
  final f = await _file(h, ext);
  if (!await f.exists()) return null;
  return () {
    if (Platform.isWindows) {
      launchUrl(Uri.file(f.path));
    } else {
      OpenFilex.open(f.path);
    }
  };
}

/// يفتح نافذة «حفظ باسم». يعيد false إذا ألغى المستخدم.
Future<bool> saveBackup(String name, Uint8List bytes) async {
  final path = await FilePicker.platform
      .saveFile(dialogTitle: 'حفظ النسخة', fileName: name, bytes: bytes);
  if (path == null) return false;
  // على الكمبيوتر تعيد النافذة المسار فقط، فنكتب الملف بأنفسنا
  if (!Platform.isAndroid && !Platform.isIOS) {
    await File(path).writeAsBytes(bytes, flush: true);
  }
  return true;
}
