import 'dart:async';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'config.dart';

Map<String, dynamic> asMap(dynamic v) => Map<String, dynamic>.from(v as Map);
String newId() => DateTime.now().microsecondsSinceEpoch.toString();
int nowMs() => DateTime.now().millisecondsSinceEpoch;

/// التخزين المحلي (Hive). كل تعديل يُحفظ محلياً أولاً ثم يُرسل للسحابة.
/// الحذف يتم بعلامة (del) حتى ينتقل الحذف للأجهزة الأخرى.
class DB {
  static late Box maps, props, pois, settings, dirty, meta, conflicts;

  /// بيانات الفيديو التي لم تُرفع بعد (لا تُحمّل في الذاكرة إلا عند الحاجة)
  static late LazyBox videos;

  static Future<void> init() async {
    await Hive.initFlutter();
    videos = await Hive.openLazyBox('videos');
    maps = await Hive.openBox('maps');
    props = await Hive.openBox('props');
    pois = await Hive.openBox('pois');
    settings = await Hive.openBox('settings');
    dirty = await Hive.openBox('dirty');
    meta = await Hive.openBox('meta');
    conflicts = await Hive.openBox('conflicts');
    // ترحيل بيانات النسخ القديمة (بدون وقت تعديل) لترفع للسحابة مرة واحدة
    for (final kind in ['map', 'prop']) {
      final b = box(kind);
      for (final k in b.keys.toList()) {
        final r = asMap(b.get(k));
        if (r['u'] == null) {
          r['u'] = nowMs();
          await b.put(k, r);
          await dirty.put('$kind:$k', true);
        }
      }
    }
    for (final k in settings.keys.toList()) {
      final v = settings.get(k);
      if (v is int) {
        await settings.put(k, {'v': v, 'u': nowMs()});
        await dirty.put('set:$k', true);
      }
    }
  }

  static Box box(String kind) => kind == 'map'
      ? maps
      : (kind == 'prop' ? props : (kind == 'poi' ? pois : settings));

  static List<Map<String, dynamic>> get allMaps =>
      maps.values.map(asMap).where((m) => m['del'] != true).toList();
  static List<Map<String, dynamic>> get allProps =>
      props.values.map(asMap).where((m) => m['del'] != true).toList();

  /// المحذوفات القابلة للاسترجاع (غير المحذوفة نهائياً)
  static List<Map<String, dynamic>> get deletedMaps => maps.values
      .map(asMap)
      .where((m) => m['del'] == true && m['purged'] != true)
      .toList();
  static List<Map<String, dynamic>> get deletedProps => props.values
      .map(asMap)
      .where((m) => m['del'] == true && m['purged'] != true)
      .toList();

  /// المعالم (جامع، ملعب، مستشفى...)
  static List<Map<String, dynamic>> get allPois =>
      pois.values.map(asMap).where((m) => m['del'] != true).toList();
  static Future<void> putPoi(Map<String, dynamic> p) => _put('poi', p['id'], p);
  static Future<void> delPoi(String id) => _tomb('poi', id);

  static Future<void> putMap(Map<String, dynamic> m) => _put('map', m['id'], m);
  static Future<void> putProp(Map<String, dynamic> p) => _put('prop', p['id'], p);
  static Future<void> delMap(String id) => _tomb('map', id);

  /// [by] = رقم المنطقة إذا حُذفت الدار ضمن حذف منطقتها (لاسترجاعها معها)
  static Future<void> delProp(String id, {String? by}) =>
      _tomb('prop', id, by: by);

  /// استرجاع سجل محذوف. يعيد نص الخطأ أو null عند النجاح.
  static Future<String?> restore(String kind, String id) async {
    final raw = box(kind).get(id);
    if (raw == null) return 'السجل غير موجود';
    final r = asMap(raw);
    try {
      if (kind == 'prop' &&
          (r['photos'] as List? ?? []).isEmpty &&
          (r['photoPaths'] as List? ?? []).isNotEmpty) {
        r['photos'] = await Sync.download((r['photoPaths'] as List).cast<String>());
      }
      if (kind == 'map' && r['kind'] != 'live' && r['img'] == null) {
        if (r['imgPath'] == null) return 'صورة هذه الخريطة غير متوفرة، لا يمكن استرجاعها';
        r['img'] = (await Sync.download([r['imgPath'] as String])).first;
      }
    } catch (_) {
      return 'تعذر تنزيل الصور، تحقق من الاتصال بالإنترنت';
    }
    r.remove('purged');
    await _put(kind, id, r);
    return null;
  }

  /// حذف نهائي: تُمسح الصور من الأجهزة ولا يمكن استرجاعه.
  static Future<void> purge(String kind, String id) async {
    final raw = box(kind).get(id);
    if (raw == null) return;
    final r = asMap(raw);
    r['del'] = true;
    r['purged'] = true;
    r['u'] = nowMs();
    r.remove('img');
    r.remove('imgPath');
    r.remove('photoPaths');
    r.remove('videos');
    r['photos'] = <Uint8List>[];
    await box(kind).put(id, r);
    await dirty.put('$kind:$id', true);
    Sync.kick();
  }

  static int? colorOf(String t) {
    final v = settings.get('c_$t');
    if (v is Map) return v['v'] as int;
    if (v is int) return v;
    return null;
  }

  static Future<void> setColor(String t, int v) async {
    await settings.put('c_$t', {'v': v, 'u': nowMs()});
    await dirty.put('set:c_$t', true);
    Sync.kick();
  }

  static Future<void> _put(String kind, String id, Map<String, dynamic> r) async {
    r['u'] = nowMs();
    r.remove('del');
    r.remove('delAt');
    r.remove('delBy');
    await box(kind).put(id, r);
    await dirty.put('$kind:$id', true);
    Sync.kick();
  }

  static Future<void> _tomb(String kind, String id, {String? by}) async {
    final b = box(kind);
    final raw = b.get(id);
    if (raw == null) return;
    final r = asMap(raw);
    // نُبقي الصور مع المحذوف حتى يمكن استرجاعه (تُمسح عند الحذف النهائي)
    r['del'] = true;
    r['u'] = nowMs();
    r['delAt'] = nowMs();
    if (by != null) r['delBy'] = by;
    await b.put(id, r);
    await dirty.put('$kind:$id', true);
    Sync.kick();
  }
}

/// المزامنة مع Supabase: آخر تعديل يفوز، تعمل بدون إنترنت وتزامن لاحقاً.
class Sync {
  static bool enabled = false;
  static final status = ValueNotifier<String>('offline'); // ok | syncing | offline
  static final changes = ValueNotifier<int>(0);
  static final error = ValueNotifier<String>('');
  static bool _busy = false, _again = false, _started = false;
  static RealtimeChannel? _ch;

  static SupabaseClient get sb => Supabase.instance.client;
  static bool get signedIn => enabled && sb.auth.currentSession != null;

  static Future<void> init() async {
    if (supabaseUrl.isEmpty || supabaseAnonKey.isEmpty) return;
    try {
      await Supabase.initialize(url: supabaseUrl, anonKey: supabaseAnonKey);
      enabled = true;
    } catch (_) {
      enabled = false;
    }
  }

  static Future<void> signIn(String email, String pass) async {
    await sb.auth.signInWithPassword(email: email, password: pass);
  }

  static Future<void> signOut() async {
    await _ch?.unsubscribe();
    _ch = null;
    await sb.auth.signOut();
  }

  static void start() {
    if (!enabled || _started) return;
    _started = true;
    Timer.periodic(const Duration(seconds: 20), (_) => kick());
    sb.auth.onAuthStateChange.listen((s) {
      if (s.session != null) {
        _subscribe();
        kick();
      }
    });
    if (signedIn) _subscribe();
    kick();
  }

  static void _subscribe() {
    _ch?.unsubscribe();
    _ch = sb
        .channel('records-changes')
        .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'records',
            callback: (_) => kick())
        .subscribe();
  }

  static Future<void> kick() async {
    if (!signedIn) return;
    if (_busy) {
      _again = true;
      return;
    }
    _busy = true;
    do {
      _again = false;
      try {
        status.value = 'syncing';
        error.value = '';
        await _push();
        await _pull();
        status.value = 'ok';
      } catch (e) {
        debugPrint('sync error: $e');
        error.value = '$e';
        status.value = 'offline';
      }
    } while (_again);
    _busy = false;
  }

  static Future<String> _upload(Uint8List bytes, String folder) async {
    final path = '$folder/${sha1.convert(bytes)}';
    if (DB.meta.get('up:$path') != true) {
      await sb.storage.from('files').uploadBinary(path, bytes,
          fileOptions: const FileOptions(
              upsert: true, contentType: 'application/octet-stream'));
      await DB.meta.put('up:$path', true);
    }
    return path;
  }

  static Future<void> _uploadVideo(Map<String, dynamic> v) async {
    final h = v['h'] as String;
    final bytes = await DB.videos.get(h) as Uint8List?;
    if (bytes == null) return; // رُفع سابقاً أو أضيف من جهاز آخر
    final ext = v['ext'];
    await sb.storage.from('files').uploadBinary('videos/$h', bytes,
        fileOptions: FileOptions(
            upsert: true,
            contentType: ext == 'mov'
                ? 'video/quicktime'
                : (ext == 'webm' ? 'video/webm' : 'video/mp4')));
    await DB.videos.delete(h);
  }

  static Future<List<Uint8List>> download(List<String> paths) async => [
        for (final p in paths) await sb.storage.from('files').download(p)
      ];

  static Future<void> _push() async {
    for (final key in DB.dirty.keys.toList()) {
      final k = key as String;
      final i = k.indexOf(':');
      final kind = k.substring(0, i), id = k.substring(i + 1);
      final raw = DB.box(kind).get(id);
      if (raw == null) {
        await DB.dirty.delete(k);
        continue;
      }
      final r = asMap(raw);

      // لا نكتب فوق نسخة أحدث في السحابة (جهاز آخر عدّل نفس السجل):
      // نحتفظ بتعديلنا في «تعارضات المزامنة» ونأخذ النسخة الأحدث.
      final rem = await sb
          .from('records')
          .select()
          .eq('kind', kind)
          .eq('id', id)
          .maybeSingle();
      if (rem != null && (rem['updated_at'] as num) > (r['u'] as num)) {
        if (r['del'] != true) {
          await DB.conflicts.put('$kind:$id:${nowMs()}',
              {'kind': kind, 'id': id, 'rec': r, 'at': nowMs()});
        }
        await _apply(Map<String, dynamic>.from(rem));
        await DB.dirty.delete(k);
        changes.value++;
        continue;
      }

      final data = Map<String, dynamic>.from(r);
      var videoFailed = false;
      if (r['purged'] == true) {
        data.remove('imgPath');
        data.remove('photoPaths');
      } else {
        if (kind == 'map' && r['img'] != null) {
          data['imgPath'] = await _upload(r['img'] as Uint8List, 'maps');
        }
        if (kind == 'prop') {
          final ph = (r['photos'] as List? ?? []).cast<Uint8List>();
          data['photoPaths'] = [for (final b in ph) await _upload(b, 'photos')];
          for (final v in (r['videos'] as List? ?? [])) {
            try {
              await _uploadVideo(asMap(v));
            } catch (e) {
              // لا نوقف مزامنة باقي البيانات بسبب فيديو؛ نعيد المحاولة لاحقاً
              videoFailed = true;
              error.value = 'تعذر رفع فيديو: $e';
            }
          }
        }
      }
      data.remove('img');
      data.remove('photos');
      await sb.from('records').upsert({
        'kind': kind,
        'id': id,
        'data': data,
        'updated_at': r['u'],
        'deleted': r['del'] == true,
      });
      // لا نمسح العلامة إذا تغير السجل أثناء الإرسال
      final now = DB.box(kind).get(id);
      if (!videoFailed && now != null && (asMap(now)['u'] == r['u'])) {
        await DB.dirty.delete(k);
      }
    }
  }

  static Future<void> _pull() async {
    var last = (DB.meta.get('last') as String?) ?? '1970-01-01T00:00:00Z';
    var changed = false;
    while (true) {
      final rows = await sb
          .from('records')
          .select()
          .gte('server_ts', last)
          .order('server_ts')
          .limit(500);
      final prev = last;
      for (final row in rows) {
        if (await _apply(row)) changed = true;
        last = row['server_ts'] as String;
      }
      await DB.meta.put('last', last);
      if (rows.length < 500 || last == prev) break;
    }
    if (changed) changes.value++;
  }

  static Future<bool> _apply(Map<String, dynamic> row) async {
    final kind = row['kind'] as String, id = row['id'] as String;
    final u = (row['updated_at'] as num).toInt();
    final localRaw = DB.box(kind).get(id);
    final local = (localRaw is Map) ? asMap(localRaw) : null;
    if (local != null && (local['u'] as num) >= u) return false;

    final rec = asMap(row['data']);
    rec['u'] = u;
    if (row['deleted'] == true) {
      rec['del'] = true;
      rec['photos'] = <Uint8List>[];
    } else if (kind == 'map') {
      final path = rec['imgPath'] as String?;
      if (path != null) {
        Uint8List? have;
        if (local != null && local['img'] != null) {
          final b = local['img'] as Uint8List;
          if ('maps/${sha1.convert(b)}' == path) have = b;
        }
        rec['img'] = have ?? await sb.storage.from('files').download(path);
      }
    } else if (kind == 'prop') {
      final cache = <String, Uint8List>{};
      if (local != null) {
        for (final b in (local['photos'] as List? ?? []).cast<Uint8List>()) {
          cache['photos/${sha1.convert(b)}'] = b;
        }
      }
      final paths = (rec['photoPaths'] as List? ?? []).cast<String>();
      rec['photos'] = <Uint8List>[
        for (final p in paths)
          cache[p] ?? await sb.storage.from('files').download(p)
      ];
    }
    await DB.box(kind).put(id, rec);
    await DB.dirty.delete('$kind:$id');
    return true;
  }
}
