import 'package:flutter/material.dart';
import 'db.dart';

/// رمز حذف الخرائط. لا تُحذف خريطة (ولا تُحذف نهائياً) إلا بكتابته.
/// ملاحظة: هو حماية من الحذف بالخطأ، وليس أمناً مشفراً.
const deleteCode = 'nazar1997';

Future<bool> confirmCode(BuildContext c, String msg) async {
  final t = TextEditingController();
  final ok = await showDialog<bool>(
          context: c,
          builder: (d) => AlertDialog(
                content: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(msg),
                      const SizedBox(height: 12),
                      TextField(
                          controller: t,
                          autofocus: true,
                          obscureText: true,
                          onSubmitted: (_) => Navigator.pop(d, true),
                          decoration:
                              const InputDecoration(labelText: 'رمز الحذف')),
                    ]),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(d, false),
                      child: const Text('إلغاء')),
                  FilledButton(
                      onPressed: () => Navigator.pop(d, true),
                      child: const Text('حذف')),
                ],
              )) ??
      false;
  if (!ok) return false;
  if (t.text.trim() != deleteCode) {
    if (c.mounted) {
      ScaffoldMessenger.of(c)
          .showSnackBar(const SnackBar(content: Text('الرمز غير صحيح، لم يتم الحذف')));
    }
    return false;
  }
  return true;
}

String _fmtTime(dynamic ms) {
  if (ms is! num) return '';
  final d = DateTime.fromMillisecondsSinceEpoch(ms.toInt());
  String t(int n) => n.toString().padLeft(2, '0');
  return '${d.year}-${t(d.month)}-${t(d.day)} ${t(d.hour)}:${t(d.minute)}';
}

/// شاشة المحذوفات (استرجاع / حذف نهائي) وتعارضات المزامنة (استرجاع تعديلي).
class TrashPage extends StatefulWidget {
  const TrashPage({super.key});
  @override
  State<TrashPage> createState() => _TrashPageState();
}

class _TrashPageState extends State<TrashPage> {
  void _snack(String t) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));
    }
  }

  Future<bool> _ask(String msg) async =>
      await showDialog<bool>(
          context: context,
          builder: (d) => AlertDialog(
                content: Text(msg),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(d, false),
                      child: const Text('إلغاء')),
                  FilledButton(
                      onPressed: () => Navigator.pop(d, true),
                      child: const Text('نعم')),
                ],
              )) ??
      false;

  String _mapName(String id) {
    final r = DB.maps.get(id);
    return r == null ? '?' : '${asMap(r)['name']}';
  }

  bool _mapAlive(String id) {
    final r = DB.maps.get(id);
    return r != null && asMap(r)['del'] != true;
  }

  Future<void> _restoreMap(Map<String, dynamic> m) async {
    final err = await DB.restore('map', m['id']);
    if (err != null) return _snack(err);
    final kids =
        DB.deletedProps.where((p) => p['delBy'] == m['id']).toList();
    for (final p in kids) {
      await DB.restore('prop', p['id']);
    }
    Sync.changes.value++;
    _snack('تم استرجاع المنطقة${kids.isEmpty ? '' : ' مع ${kids.length} دار'}');
    setState(() {});
  }

  Future<void> _restoreProp(Map<String, dynamic> p) async {
    // دور الصورة الجوية لا تحتاج منطقتها (تُعرض بإحداثياتها)
    if (p['lat1'] == null && !_mapAlive(p['mapId'])) {
      return _snack('خريطة هذه الدار محذوفة، استرجع الخريطة أولاً');
    }
    final err = await DB.restore('prop', p['id']);
    if (err != null) return _snack(err);
    Sync.changes.value++;
    _snack('تم استرجاع الدار');
    setState(() {});
  }

  Future<void> _purgeMap(Map<String, dynamic> m) async {
    final kids = DB.deletedProps.where((p) => p['delBy'] == m['id']).toList();
    if (!await confirmCode(context,
        'حذف الخريطة «${m['name']}» نهائياً${kids.isEmpty ? '' : ' مع ${kids.length} دار محذوفة معها'}؟ لا يمكن التراجع.')) {
      return;
    }
    for (final p in kids) {
      await DB.purge('prop', p['id']);
    }
    await DB.purge('map', m['id']);
    setState(() {});
  }

  Future<void> _purgeProp(Map<String, dynamic> p) async {
    if (!await _ask('حذف القطعة رقم ${p['number']} نهائياً؟ لا يمكن التراجع.')) {
      return;
    }
    await DB.purge('prop', p['id']);
    setState(() {});
  }

  Widget _deleted() {
    final ms = DB.deletedMaps, ps = DB.deletedProps;
    if (ms.isEmpty && ps.isEmpty) {
      return const Center(child: Text('لا توجد عناصر محذوفة'));
    }
    return ListView(children: [
      for (final m in ms)
        ListTile(
          leading: Icon(m['kind'] == 'live' ? Icons.satellite_alt : Icons.map),
          title: Text('منطقة: ${m['name']}'),
          subtitle: Text(
              'حُذفت ${_fmtTime(m['delAt'] ?? m['u'])} • ${DB.deletedProps.where((p) => p['delBy'] == m['id']).length} دار محذوفة معها'),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            IconButton(
                tooltip: 'استرجاع',
                icon: const Icon(Icons.restore),
                onPressed: () => _restoreMap(m)),
            IconButton(
                tooltip: 'حذف نهائي',
                icon: const Icon(Icons.delete_forever),
                onPressed: () => _purgeMap(m)),
          ]),
        ),
      for (final p in ps)
        ListTile(
          leading: const Icon(Icons.home_work_outlined),
          title: Text('قطعة رقم ${p['number']} - ${p['type']}'),
          subtitle: Text(
              '${_mapName(p['mapId'])} • حُذفت ${_fmtTime(p['delAt'] ?? p['u'])}${p['delBy'] != null ? ' (مع منطقتها)' : ''}'),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            IconButton(
                tooltip: 'استرجاع',
                icon: const Icon(Icons.restore),
                onPressed: () => _restoreProp(p)),
            IconButton(
                tooltip: 'حذف نهائي',
                icon: const Icon(Icons.delete_forever),
                onPressed: () => _purgeProp(p)),
          ]),
        ),
    ]);
  }

  Future<void> _restoreConflict(dynamic key) async {
    final e = asMap(DB.conflicts.get(key));
    final rec = asMap(e['rec']);
    final kind = e['kind'] as String;
    if (kind == 'prop' && rec['lat1'] == null && !_mapAlive(rec['mapId'])) {
      return _snack('منطقة هذه الدار محذوفة، استرجع المنطقة أولاً');
    }
    if (kind == 'map') {
      await DB.putMap(rec);
    } else {
      await DB.putProp(rec);
    }
    await DB.conflicts.delete(key);
    Sync.changes.value++;
    _snack('تم استرجاع تعديلك');
    setState(() {});
  }

  Widget _conflicts() {
    final keys = DB.conflicts.keys.toList().reversed.toList();
    if (keys.isEmpty) return const Center(child: Text('لا توجد تعارضات'));
    return ListView(children: [
      const ListTile(
          subtitle: Text(
              'عندما يعدّل جهازان نفس الدار أو المنطقة، تُحفظ النسخة الأحدث ويبقى تعديل الجهاز الآخر هنا لتسترجعه إن أردت.')),
      for (final k in keys)
        Builder(builder: (_) {
          final e = asMap(DB.conflicts.get(k));
          final rec = asMap(e['rec']);
          final isMap = e['kind'] == 'map';
          return ListTile(
            leading: Icon(isMap ? Icons.map : Icons.home_work_outlined),
            title: Text(isMap
                ? 'منطقة: ${rec['name']}'
                : 'قطعة رقم ${rec['number']} - ${_mapName(rec['mapId'])}'),
            subtitle: Text('تعديلك بتاريخ ${_fmtTime(rec['u'])} استُبدل بنسخة أحدث'),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              TextButton(
                  onPressed: () => _restoreConflict(k),
                  child: const Text('استرجاع تعديلي')),
              IconButton(
                  tooltip: 'تجاهل',
                  icon: const Icon(Icons.close),
                  onPressed: () async {
                    await DB.conflicts.delete(k);
                    setState(() {});
                  }),
            ]),
          );
        }),
    ]);
  }

  @override
  Widget build(BuildContext context) => DefaultTabController(
        length: 2,
        child: Scaffold(
          appBar: AppBar(
            title: const Text('المحذوفات والتعارضات'),
            bottom: TabBar(tabs: [
              Tab(
                  text:
                      'المحذوفات (${DB.deletedMaps.length + DB.deletedProps.length})'),
              Tab(text: 'تعارضات (${DB.conflicts.length})'),
            ]),
          ),
          body: TabBarView(children: [_deleted(), _conflicts()]),
        ),
      );
}
