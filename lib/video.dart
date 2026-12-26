import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'db.dart';

/// الحد الأقصى لملف واحد في خطة Supabase المجانية
const maxVideoBytes = 50 * 1024 * 1024;

List<Map<String, dynamic>> videosOf(Map<String, dynamic> p) =>
    [for (final v in (p['videos'] as List? ?? [])) asMap(v)];

/// يختار فيديوهات ويحفظ بياناتها محلياً حتى تُرفع مع المزامنة.
Future<List<Map<String, dynamic>>> pickVideos(BuildContext context) async {
  final r = await FilePicker.platform
      .pickFiles(type: FileType.video, allowMultiple: true, withData: true);
  if (r == null) return [];
  final out = <Map<String, dynamic>>[];
  var tooBig = 0;
  for (final f in r.files) {
    final b = f.bytes;
    if (b == null) continue;
    if (b.length > maxVideoBytes) {
      tooBig++;
      continue;
    }
    final h = sha1.convert(b).toString();
    await DB.videos.put(h, b);
    out.add({'h': h, 'ext': (f.extension ?? 'mp4').toLowerCase(), 'size': b.length});
  }
  if (tooBig > 0 && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('لم يُضف $tooBig فيديو لأن حجمه أكبر من 50 ميغابايت')));
  }
  return out;
}

/// يفتح الفيديو برابط مؤقت من السحابة في مشغّل الجهاز أو المتصفح.
Future<void> playVideo(BuildContext context, Map<String, dynamic> v) async {
  void msg(String t) => showDialog(
      context: context,
      builder: (c) => AlertDialog(content: Text(t), actions: [
            TextButton(
                onPressed: () => Navigator.pop(c), child: const Text('حسناً'))
          ]));
  if (!Sync.signedIn) {
    msg('تشغيل الفيديو يحتاج تسجيل الدخول والاتصال بالإنترنت');
    return;
  }
  final String url;
  try {
    url = await Sync.sb.storage.from('files').createSignedUrl('videos/${v['h']}', 3600);
  } catch (_) {
    if (context.mounted) {
      msg('الفيديو لم يُرفع بعد أو لا يوجد اتصال. انتظر اكتمال المزامنة ثم حاول.');
    }
    return;
  }
  if (!context.mounted) return;
  // الفتح من ضغطة زر مباشرة حتى لا يحجبه متصفح الويب
  showDialog(
      context: context,
      builder: (c) => AlertDialog(content: const Text('الفيديو جاهز'), actions: [
            FilledButton.icon(
                onPressed: () {
                  launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
                  Navigator.pop(c);
                },
                icon: const Icon(Icons.play_arrow),
                label: const Text('تشغيل')),
          ]));
}
