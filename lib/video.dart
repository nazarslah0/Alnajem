import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart' show XFile;
import 'package:url_launcher/url_launcher.dart';
import 'db.dart';

/// الحد الأقصى لملف واحد في خطة Supabase المجانية
const maxVideoBytes = 50 * 1024 * 1024;

List<Map<String, dynamic>> videosOf(Map<String, dynamic> p) =>
    [for (final v in (p['videos'] as List? ?? [])) asMap(v)];

/// يختار فيديوهات ويحفظ بياناتها محلياً حتى تُرفع مع المزامنة.
Future<List<Map<String, dynamic>>> pickVideos(BuildContext context) async {
  final out = <Map<String, dynamic>>[];
  var tooBig = 0, failed = 0;
  try {
    // على الهاتف لا نطلب بيانات الملف من المنتقي (withData) لأن الفيديو الكبير
    // يملأ ذاكرة أندرويد ويغلق التطبيق؛ نفحص الحجم أولاً ثم نقرأه من مساره
    final r = await FilePicker.platform.pickFiles(
        type: FileType.video, allowMultiple: true, withData: kIsWeb);
    if (r == null) return out;
    for (final f in r.files) {
      if (f.size > maxVideoBytes) {
        tooBig++;
        continue;
      }
      try {
        final b = kIsWeb ? f.bytes! : await XFile(f.path!).readAsBytes();
        final h = sha1.convert(b).toString();
        await DB.videos.put(h, b);
        out.add(
            {'h': h, 'ext': (f.extension ?? 'mp4').toLowerCase(), 'size': b.length});
      } catch (_) {
        failed++;
      }
    }
  } catch (_) {
    failed++;
  }
  final notes = [
    if (tooBig > 0) 'لم يُضف $tooBig فيديو لأن حجمه أكبر من 50 ميغابايت',
    if (failed > 0) 'تعذرت إضافة الفيديو',
  ];
  if (notes.isNotEmpty && context.mounted) {
    // نافذة وليس شريطاً سفلياً، لأن شاشة التعديل تغطي الشريط
    showDialog(
        context: context,
        builder: (c) => AlertDialog(content: Text(notes.join('\n')), actions: [
              TextButton(
                  onPressed: () => Navigator.pop(c), child: const Text('حسناً'))
            ]));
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
