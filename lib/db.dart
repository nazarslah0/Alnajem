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
  static late Box maps, props, settings, dirty, meta;

  static Future<void> init() async {
    await Hive.initFlutter();
    maps = await Hive.openBox('maps');
    props = await Hive.openBox('props');
    settings = await Hive.openBox('settings');
    dirty = await Hive.openBox('dirty');
    meta = await Hive.openBox('meta');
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

  static Box box(String kind) =>
      kind == 'map' ? maps : (kind == 'prop' ? props : settings);

  static List<Map<String, dynamic>> get allMaps =>
      maps.values.map(asMap).where((m) => m['del'] != true).toList();
  static List<Map<String, dynamic>> get allProps =>
      props.values.map(asMap).where((m) => m['del'] != true).toList();

  static Future<void> putMap(Map<String, dynamic> m) => _put('map', m['id'], m);
  static Future<void> putProp(Map<String, dynamic> p) => _put('prop', p['id'], p);
  static Future<void> delMap(String id) => _tomb('map', id);
  static Future<void> delProp(String id) => _tomb('prop', id);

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
    await box(kind).put(id, r);
    await dirty.put('$kind:$id', true);
    Sync.kick();
  }

  static Future<void> _tomb(String kind, String id) async {
    final b = box(kind);
    final raw = b.get(id);
    if (raw == null) return;
    final r = asMap(raw);
    r['del'] = true;
    r['u'] = nowMs();
    r.remove('img');
    r['photos'] = <Uint8List>[];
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
      final data = Map<String, dynamic>.from(r);
      if (r['del'] != true) {
        if (kind == 'map' && r['img'] != null) {
          data['imgPath'] = await _upload(r['img'] as Uint8List, 'maps');
        }
        if (kind == 'prop') {
          final ph = (r['photos'] as List? ?? []).cast<Uint8List>();
          data['photoPaths'] = [for (final b in ph) await _upload(b, 'photos')];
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
      if (now != null && (asMap(now)['u'] == r['u'])) await DB.dirty.delete(k);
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
