import 'dart:js_interop';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:file_saver/file_saver.dart';
import 'package:web/web.dart' as web;
import 'db.dart';

// المتصفح لا يملك ملفات، فيبقى الفيديو في تخزينه المحلي (IndexedDB).
const _max = 50 * 1024 * 1024;

Future<Map<String, dynamic>?> storeVideo(PlatformFile p) async {
  final b = p.bytes;
  if (b == null || b.length > _max) return null;
  final h = sha1.convert(b).toString();
  await DB.videos.put(h, b);
  return {'h': h, 'ext': (p.extension ?? 'mp4').toLowerCase(), 'size': b.length};
}

Future<int?> videoLength(String h, String ext) async =>
    (await DB.videos.get(h) as Uint8List?)?.length;

Future<Uint8List> readVideo(String h, String ext, int start, int end) async =>
    Uint8List.sublistView(await DB.videos.get(h) as Uint8List, start, end);

Future<void Function()?> localPlayer(String h, String ext) async {
  final b = await DB.videos.get(h) as Uint8List?;
  if (b == null) return null;
  final type = ext == 'webm' ? 'video/webm' : (ext == 'mov' ? 'video/quicktime' : 'video/mp4');
  final url = web.URL.createObjectURL(
      web.Blob([b.toJS].toJS, web.BlobPropertyBag(type: type)));
  return () => web.window.open(url, '_blank');
}

Future<bool> saveBackup(String name, Uint8List bytes) async {
  await FileSaver.instance.saveFile(
      name: name.replaceAll('.json', ''),
      bytes: bytes,
      ext: 'json',
      mimeType: MimeType.json);
  return true;
}
