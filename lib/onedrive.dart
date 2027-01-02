import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'backup.dart';
import 'db.dart';
import 'files.dart';
import 'video.dart';

/// نسخ احتياطي إلى OneDrive (أندرويد وويندوز).
/// الملفات تُحفظ في: OneDrive / Apps / اسم التطبيق المسجل.
/// تسجيل الدخول برمز الجهاز، فلا يحتاج التطبيق كلمة سرك ولا مفتاحاً سرياً.
class OneDrive {
  static const _auth = 'https://login.microsoftonline.com/common/oauth2/v2.0';
  static const _graph = 'https://graph.microsoft.com/v1.0/me/drive/special/approot';
  static const _scope = 'Files.ReadWrite.AppFolder offline_access';
  static bool _busy = false;

  static String get clientId => (DB.meta.get('odClient') as String?) ?? '';
  static bool get connected => DB.meta.get('odRefresh') != null;
  static int get lastBackup => (DB.meta.get('odLast') as int?) ?? 0;

  static Future<void> disconnect() async {
    await DB.meta.delete('odRefresh');
    await DB.meta.delete('odLast');
  }

  /// الخطوة 1: طلب رمز يكتبه المستخدم في صفحة مايكروسوفت
  static Future<Map<String, dynamic>> startLogin(String id) async {
    await DB.meta.put('odClient', id);
    final r = await http.post(Uri.parse('$_auth/devicecode'),
        body: {'client_id': id, 'scope': _scope});
    final j = asMap(jsonDecode(r.body));
    if (r.statusCode != 200) throw '${j['error_description'] ?? r.body}';
    return j;
  }

  /// الخطوة 2: انتظار موافقة المستخدم
  static Future<void> finishLogin(
      Map<String, dynamic> code, bool Function() cancelled) async {
    var wait = (code['interval'] as num?)?.toInt() ?? 5;
    final end = DateTime.now()
        .add(Duration(seconds: (code['expires_in'] as num).toInt()));
    while (DateTime.now().isBefore(end)) {
      await Future.delayed(Duration(seconds: wait));
      if (cancelled()) return;
      final http.Response r;
      try {
        r = await http.post(Uri.parse('$_auth/token'), body: {
          'grant_type': 'urn:ietf:params:oauth:grant-type:device_code',
          'client_id': clientId,
          'device_code': code['device_code'] as String,
        });
      } catch (_) {
        continue; // انقطاع مؤقت (مثلاً أثناء الانتقال للمتصفح)
      }
      final j = asMap(jsonDecode(r.body));
      if (r.statusCode == 200) {
        await DB.meta.put('odRefresh', j['refresh_token']);
        return;
      }
      if (j['error'] == 'slow_down') {
        wait += 5;
      } else if (j['error'] != 'authorization_pending') {
        throw '${j['error_description'] ?? j['error']}';
      }
    }
    throw 'انتهت صلاحية الرمز';
  }

  static Future<String> _token() async {
    final r = await http.post(Uri.parse('$_auth/token'), body: {
      'grant_type': 'refresh_token',
      'client_id': clientId,
      'refresh_token': DB.meta.get('odRefresh') as String,
      'scope': _scope,
    });
    final j = asMap(jsonDecode(r.body));
    if (r.statusCode != 200) throw '${j['error_description'] ?? j['error']}';
    if (j['refresh_token'] != null) {
      await DB.meta.put('odRefresh', j['refresh_token']);
    }
    return j['access_token'] as String;
  }

  static Future<void> _upload(String token, String path, int length,
      Future<Uint8List> Function(int, int) read) async {
    final s = await http.post(Uri.parse('$_graph:/$path:/createUploadSession'),
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json'
        },
        body: jsonEncode({
          'item': {'@microsoft.graph.conflictBehavior': 'replace'}
        }));
    if (s.statusCode != 200) throw 'OneDrive ${s.statusCode}: ${s.body}';
    final url = Uri.parse(asMap(jsonDecode(s.body))['uploadUrl'] as String);
    const chunk = 320 * 1024 * 10; // يجب أن يكون من مضاعفات 320 كيلوبايت
    for (var i = 0; i < length; i += chunk) {
      final end = math.min(i + chunk, length);
      final r = await http.put(url,
          headers: {'Content-Range': 'bytes $i-${end - 1}/$length'},
          body: await read(i, end));
      if (r.statusCode >= 300) throw 'OneDrive ${r.statusCode}: ${r.body}';
    }
  }

  /// يرفع بيانات التطبيق، ثم الفيديوهات التي لم تُرفع من قبل.
  static Future<void> backup() async {
    if (_busy) throw 'النسخ قيد التنفيذ';
    _busy = true;
    try {
      final token = await _token();
      final data = buildBackup();
      await _upload(token, backupName(), data.length,
          (a, b) async => Uint8List.sublistView(data, a, b));
      for (final p in DB.allProps) {
        for (final v in videosOf(p)) {
          final h = v['h'] as String;
          if (DB.meta.get('od:$h') == true) continue;
          final ext = v['ext'] as String;
          var length = await videoLength(h, ext);
          Future<Uint8List> Function(int, int) read =
              (a, b) => readVideo(h, ext, a, b);
          if (length == null) {
            if (!Sync.signedIn) continue;
            try {
              final old =
                  await Sync.sb.storage.from('files').download('videos/$h');
              length = old.length;
              read = (a, b) async => Uint8List.sublistView(old, a, b);
            } catch (_) {
              continue; // الفيديو في جهاز آخر
            }
          }
          await _upload(token, 'videos/$h.$ext', length, read);
          await DB.meta.put('od:$h', true);
        }
      }
      await DB.meta.put('odLast', nowMs());
    } finally {
      _busy = false;
    }
  }

  /// نسخة تلقائية مرة كل يوم عند فتح التطبيق
  static Future<void> auto() async {
    if (kIsWeb || !connected || nowMs() - lastBackup < 86400000) return;
    try {
      await backup();
    } catch (e) {
      debugPrint('onedrive: $e');
    }
  }
}
