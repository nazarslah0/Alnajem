import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'backup.dart';
import 'onedrive.dart';

/// قسم OneDrive في الإعدادات
class OneDriveSection extends StatefulWidget {
  const OneDriveSection({super.key});
  @override
  State<OneDriveSection> createState() => _OneDriveSectionState();
}

class _OneDriveSectionState extends State<OneDriveSection> {
  bool busy = false;

  void _snack(String t) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));
    }
  }

  Future<void> _backup() async {
    setState(() => busy = true);
    try {
      await OneDrive.backup();
      _snack('تم حفظ النسخة في OneDrive');
    } catch (e) {
      _snack('فشل النسخ: $e');
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> _connect() async {
    final t = TextEditingController(text: OneDrive.clientId);
    final id = await showDialog<String>(
        context: context,
        builder: (c) => AlertDialog(
              title: const Text('معرّف التطبيق (Client ID)'),
              content: TextField(controller: t, textDirection: TextDirection.ltr),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(c), child: const Text('إلغاء')),
                FilledButton(
                    onPressed: () => Navigator.pop(c, t.text.trim()),
                    child: const Text('متابعة')),
              ],
            ));
    if (id == null || id.isEmpty || !mounted) return;
    try {
      final code = await OneDrive.startLogin(id);
      if (!mounted) return;
      var cancelled = false, open = true;
      final nav = Navigator.of(context, rootNavigator: true);
      showDialog(
          context: context,
          barrierDismissible: false,
          builder: (c) => AlertDialog(
                title: const Text('سجّل الدخول إلى مايكروسوفت'),
                content: SelectableText(
                    'افتح الصفحة واكتب هذا الرمز:\n\n${code['user_code']}\n\n${code['verification_uri']}'),
                actions: [
                  TextButton(
                      onPressed: () {
                        cancelled = true;
                        Navigator.pop(c);
                      },
                      child: const Text('إلغاء')),
                  FilledButton(
                      onPressed: () {
                        Clipboard.setData(
                            ClipboardData(text: code['user_code'] as String));
                        launchUrl(Uri.parse(code['verification_uri'] as String),
                            mode: LaunchMode.externalApplication);
                      },
                      child: const Text('نسخ الرمز وفتح الصفحة')),
                ],
              )).then((_) => open = false);
      try {
        await OneDrive.finishLogin(code, () => cancelled);
      } finally {
        if (open) nav.pop();
      }
      if (cancelled) return;
      if (mounted) await _backup();
    } catch (e) {
      _snack('تعذر الربط: $e');
    }
  }

  Future<void> _share() async {
    final name = backupName();
    await Share.shareXFiles(
        [XFile.fromData(buildBackup(), mimeType: 'application/json', name: name)],
        fileNameOverrides: [name]);
  }

  @override
  Widget build(BuildContext context) {
    final last = OneDrive.lastBackup;
    return Column(children: [
      ListTile(
          leading: const Icon(Icons.ios_share),
          title: const Text('إرسال نسخة إلى OneDrive يدوياً'),
          subtitle: const Text('اختر OneDrive من قائمة المشاركة (بدون الفيديو)'),
          onTap: _share),
      if (!kIsWeb && !OneDrive.connected)
        ListTile(
            leading: const Icon(Icons.cloud_upload),
            title: const Text('ربط OneDrive للنسخ التلقائي'),
            subtitle: const Text('نسخة يومياً عند فتح التطبيق'),
            onTap: _connect),
      if (!kIsWeb && OneDrive.connected) ...[
        ListTile(
            leading: busy
                ? const SizedBox(
                    width: 24, height: 24, child: CircularProgressIndicator())
                : const Icon(Icons.cloud_done),
            title: const Text('انسخ إلى OneDrive الآن'),
            subtitle: Text(last == 0
                ? 'لم تُحفظ نسخة بعد'
                : 'آخر نسخة: ${DateTime.fromMillisecondsSinceEpoch(last).toString().substring(0, 16)}'),
            onTap: busy ? null : _backup),
        ListTile(
            leading: const Icon(Icons.link_off),
            title: const Text('فصل OneDrive'),
            onTap: () async {
              await OneDrive.disconnect();
              if (mounted) setState(() {});
            }),
      ],
    ]);
  }
}
