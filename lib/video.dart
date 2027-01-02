import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'db.dart';
import 'files.dart';

List<Map<String, dynamic>> videosOf(Map<String, dynamic> p) =>
    [for (final v in (p['videos'] as List? ?? [])) asMap(v)];

/// يختار فيديوهات ويحفظها في هذا الجهاز فقط (لا تُرفع للسيرفر).
Future<List<Map<String, dynamic>>> pickVideos(BuildContext context) async {
  final out = <Map<String, dynamic>>[];
  var failed = 0;
  try {
    final r = await FilePicker.platform.pickFiles(
        type: FileType.video, allowMultiple: true, withData: kIsWeb);
    if (r == null) return out;
    for (final f in r.files) {
      try {
        final v = await storeVideo(f);
        v == null ? failed++ : out.add(v);
      } catch (_) {
        failed++;
      }
    }
    if (!kIsWeb) await FilePicker.platform.clearTemporaryFiles();
  } catch (_) {
    failed++;
  }
  if (failed > 0 && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(kIsWeb
            ? 'تعذر حفظ الفيديو (الحد في المتصفح 50 ميغابايت)'
            : 'تعذر حفظ الفيديو، تأكد من وجود مساحة كافية')));
  }
  return out;
}

/// يشغّل الفيديو من الجهاز. الفيديوهات القديمة المرفوعة سابقاً تُفتح من السحابة.
Future<void> playVideo(BuildContext context, Map<String, dynamic> v) async {
  void msg(String t) => showDialog(
      context: context,
      builder: (c) => AlertDialog(content: Text(t), actions: [
            TextButton(
                onPressed: () => Navigator.pop(c), child: const Text('حسناً'))
          ]));
  var play = await localPlayer(v['h'] as String, v['ext'] as String);
  if (play == null && Sync.signedIn) {
    try {
      final url = await Sync.sb.storage
          .from('files')
          .createSignedUrl('videos/${v['h']}', 3600);
      play = () =>
          launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (_) {}
  }
  if (play == null) {
    if (context.mounted) {
      msg('الفيديو محفوظ فقط في الجهاز الذي أُضيف منه');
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
                  play!();
                  Navigator.pop(c);
                },
                icon: const Icon(Icons.play_arrow),
                label: const Text('تشغيل')),
          ]));
}
