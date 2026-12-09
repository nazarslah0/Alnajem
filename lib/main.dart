import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:file_saver/file_saver.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart' show LatLng;
import 'package:share_plus/share_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show AuthException;
import 'db.dart';
import 'imgutil.dart';
import 'shapes.dart';
import 'tilecache.dart';
import 'trash.dart';

const types = ['بيت', 'هيكل', 'أرض'];
const docs = ['سند زراعي', 'تجاوز', 'أخرى'];
const statuses = ['معروض', 'محجوز', 'مباع'];
const statusColors = {
  'معروض': Colors.green,
  'محجوز': Colors.orange,
  'مباع': Colors.red,
};
const typeColors = {
  'بيت': Colors.blue,
  'هيكل': Colors.purple,
  'أرض': Colors.brown,
};

/// أنواع المعالم: الأيقونة واللون
const poiIcons = <String, IconData>{
  'جامع': Icons.mosque,
  'ملعب': Icons.stadium,
  'مستشفى': Icons.local_hospital,
  'مدرسة': Icons.school,
  'سوق': Icons.storefront,
  'أخرى': Icons.place,
};
const poiColors = <String, Color>{
  'جامع': Colors.green,
  'ملعب': Colors.orange,
  'مستشفى': Colors.red,
  'مدرسة': Colors.indigo,
  'سوق': Colors.teal,
  'أخرى': Colors.blueGrey,
};

String fmtPrice(String s) {
  final d = s.replaceAll(RegExp(r'[^0-9]'), '');
  if (d.isEmpty) return s;
  return d.replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (m) => ',');
}

const palette = <Color>[
  Colors.red, Colors.pink, Colors.purple, Colors.deepPurple,
  Colors.indigo, Colors.blue, Colors.lightBlue, Colors.cyan,
  Colors.teal, Colors.green, Colors.lightGreen, Colors.lime,
  Colors.yellow, Colors.amber, Colors.orange, Colors.deepOrange,
  Colors.brown, Colors.grey, Colors.blueGrey, Colors.black,
];

Color typeColor(String t) {
  final v = DB.colorOf(t);
  return v == null ? (typeColors[t] ?? Colors.grey) : Color(v);
}

// ---------------------------------------------------------------- الصورة الجوية المباشرة
const layerNames = [
  'قمر صناعي (Esri)',
  'قمر صناعي + أسماء (Esri)',
  'خريطة شوارع (OSM)',
  'Google قمر صناعي',
  'Google هجين (قمر صناعي + أسماء)',
  'Google خرائط',
  'Google تضاريس',
];
const _esriImagery =
    'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}';
const _esriLabels =
    'https://server.arcgisonline.com/ArcGIS/rest/services/Reference/World_Boundaries_and_Places/MapServer/tile/{z}/{y}/{x}';
const _osm = 'https://tile.openstreetmap.org/{z}/{x}/{y}.png';
const _pkg = 'com.example.real_estate_map';
const _googleSubs = ['mt0', 'mt1', 'mt2', 'mt3'];

/// رمز طبقة جوجل: s قمر صناعي، y هجين، m خرائط، p تضاريس
TileLayer _google(String lyrs) => TileLayer(
      urlTemplate:
          'https://{s}.google.com/vt/lyrs=$lyrs&hl=ar&x={x}&y={y}&z={z}',
      subdomains: _googleSubs,
      userAgentPackageName: _pkg,
      tileProvider: kIsWeb ? null : CachedTileProvider(),
      maxNativeZoom: 20,
      maxZoom: 21,
    );

/// آخر طبقة اختارها المستخدم (محلياً على الجهاز)
int savedLayer(int def) {
  final v = DB.meta.get('layer');
  return (v is int && v >= 0 && v < layerNames.length) ? v : def;
}

void saveLayer(int v) => DB.meta.put('layer', v);

/// طبقات الخريطة الحية (انظر layerNames)
List<Widget> baseLayers(int layer) => [
      if (layer == 2)
        TileLayer(
            urlTemplate: _osm, userAgentPackageName: _pkg,
      tileProvider: kIsWeb ? null : CachedTileProvider(), maxNativeZoom: 19)
      else if (layer >= 3)
        _google(const {3: 's', 4: 'y', 5: 'm', 6: 'p'}[layer]!)
      else ...[
        TileLayer(
            urlTemplate: _esriImagery,
            userAgentPackageName: _pkg,
      tileProvider: kIsWeb ? null : CachedTileProvider(),
            maxNativeZoom: 19),
        if (layer == 1)
          TileLayer(
              urlTemplate: _esriLabels,
              userAgentPackageName: _pkg,
      tileProvider: kIsWeb ? null : CachedTileProvider(),
              maxNativeZoom: 18),
      ],
      SimpleAttributionWidget(
          source: Text(layer >= 3
              ? '© Google'
              : 'Esri, Maxar, Earthstar Geographics, OpenStreetMap')),
    ];

Widget layerMenu(int cur, ValueChanged<int> on) => PopupMenuButton<int>(
      tooltip: 'نوع العرض',
      icon: const Icon(Icons.layers),
      initialValue: cur,
      onSelected: (v) {
        saveLayer(v);
        on(v);
      },
      itemBuilder: (_) => [
        for (var i = 0; i < layerNames.length; i++)
          PopupMenuItem(value: i, child: Text(layerNames[i]))
      ],
    );

const _liveInteraction =
    InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.rotate);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await DB.init();
  await CachedTileProvider.init();
  await Sync.init();
  Sync.start();
  runApp(const App());
}

class App extends StatelessWidget {
  const App({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        title: 'خريطة المكتب العقاري',
        theme: ThemeData(useMaterial3: true, colorSchemeSeed: Colors.teal),
        builder: (c, child) =>
            Directionality(textDirection: TextDirection.rtl, child: child!),
        home: const Gate(),
      );
}

class Gate extends StatefulWidget {
  const Gate({super.key});
  @override
  State<Gate> createState() => _GateState();
}

class _GateState extends State<Gate> {
  StreamSubscription? sub;
  @override
  void initState() {
    super.initState();
    if (Sync.enabled) {
      sub = Sync.sb.auth.onAuthStateChange.listen((_) {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      (!Sync.enabled || Sync.signedIn) ? const Home() : const LoginPage();
}

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});
  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final email = TextEditingController(), pass = TextEditingController();
  String? err;
  bool busy = false;

  Future<void> go() async {
    setState(() {
      busy = true;
      err = null;
    });
    try {
      await Sync.signIn(email.text.trim(), pass.text);
      Sync.kick();
    } on AuthException {
      err = 'البريد أو كلمة السر غير صحيحة';
    } catch (_) {
      err = 'تعذر الاتصال بالإنترنت';
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text('خريطة المكتب العقاري',
                    style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 16),
                TextField(
                    controller: email,
                    keyboardType: TextInputType.emailAddress,
                    decoration: const InputDecoration(labelText: 'البريد')),
                TextField(
                    controller: pass,
                    obscureText: true,
                    onSubmitted: (_) => go(),
                    decoration: const InputDecoration(labelText: 'كلمة السر')),
                if (err != null)
                  Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(err!, style: const TextStyle(color: Colors.red))),
                const SizedBox(height: 16),
                FilledButton(
                    onPressed: busy ? null : go,
                    child: Text(busy ? '...' : 'دخول')),
              ]),
            ),
          ),
        ),
      );
}

class SyncIcon extends StatelessWidget {
  const SyncIcon({super.key});
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String>(
        valueListenable: Sync.status,
        builder: (_, s, __) => IconButton(
          tooltip: s == 'ok'
              ? 'متزامن'
              : s == 'syncing'
                  ? 'جارٍ المزامنة'
                  : 'غير متصل - سيزامن لاحقاً',
          icon: Icon(s == 'ok'
              ? Icons.cloud_done
              : s == 'syncing'
                  ? Icons.cloud_sync
                  : Icons.cloud_off),
          onPressed: () {
            Sync.kick();
            if (s == 'offline' && Sync.error.value.isNotEmpty) {
              showDialog(
                  context: context,
                  builder: (_) => Directionality(
                        textDirection: TextDirection.rtl,
                        child: AlertDialog(
                          title: const Text('سبب فشل المزامنة'),
                          content: SelectableText(Sync.error.value),
                        ),
                      ));
            }
          },
        ),
      );
}

class Filt {
  String q = '';
  String? type, doc, status;
  double? maxPrice, minPrice;
  bool hideOthers = false;
  bool get active =>
      q.isNotEmpty ||
      type != null ||
      doc != null ||
      status != null ||
      maxPrice != null ||
      minPrice != null;
  bool match(Map<String, dynamic> p) {
    if (q.isNotEmpty &&
        !('${p['number']} ${p['owner'] ?? ''} ${p['phone']} ${p['notes']}').contains(q)) {
      return false;
    }
    if (type != null && p['type'] != type) return false;
    if (doc != null && p['doc'] != doc) return false;
    if (status != null && p['status'] != status) return false;
    if (maxPrice != null || minPrice != null) {
      final pr = double.tryParse(
          (p['price'] as String).replaceAll(RegExp(r'[^0-9.]'), ''));
      if (pr == null) return false;
      if (maxPrice != null && pr > maxPrice!) return false;
      if (minPrice != null && pr < minPrice!) return false;
    }
    return true;
  }
}

Widget chips(String label, List<String> items, String? cur,
    void Function(String?) on,
    {bool all = false}) {
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Wrap(spacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
      Text('$label: '),
      if (all)
        ChoiceChip(
            label: const Text('الكل'),
            selected: cur == null,
            onSelected: (_) => on(null)),
      for (final i in items)
        ChoiceChip(
            label: Text(i), selected: cur == i, onSelected: (_) => on(i)),
    ]),
  );
}

// ---------------------------------------------------------------- Home
class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

double _c01(double v) => v < 0 ? 0 : (v > 1 ? 1 : v);

class _HomeState extends State<Home> {
  void _r() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    Sync.changes.addListener(_r);
  }

  @override
  void dispose() {
    Sync.changes.removeListener(_r);
    posSub?.cancel();
    hlT?.cancel();
    super.dispose();
  }

  String? mapId, fitFor;
  double? fitW;
  bool draw = false, byType = true;
  int drawMode = 0; // 0 مستطيل، 1 مضلع
  List<Offset> drawPts = []; // نقاط المضلع أثناء الرسم (نموذج الإحداثيات)
  Map<String, dynamic>? editP; // الدار التي يُعدَّل شكلها
  List<Offset> editPts = [];
  int dragIdx = -2; // رأس يُسحب في وضع التعديل (-1 المركز، -2 لا شيء)
  double lastScale = 1;
  int lastCount = 1;
  String? hl; // الدار المميّزة بعد الانتقال إليها
  String? hlPoi; // المعلم المميّز بعد الانتقال إليه
  bool measuring = false; // أداة قياس المسافة بالدبابيس
  List<Offset> mPts = [];
  Map<String, dynamic>? placing; // معلم ينتظر تحديد موقعه بالضغط على الخريطة
  Timer? hlT;
  Map<String, dynamic>? focusP;
  int focusN = 0;
  StreamSubscription<Position>? posSub;
  LatLng? me;
  double meAcc = 0;
  MapController? lmc;
  String? lmcFor;
  int layer = savedLayer(0);
  final f = Filt();
  final tc = TransformationController();
  Size vp = Size.zero;
  Offset? a, b;

  void snack(String t) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));
    }
  }

  /// يضبط الخريطة كاملة في وسط الشاشة
  Matrix4 fitM(double w, double h) {
    final s = math.min(vp.width / w, vp.height / h);
    return Matrix4.identity()
      ..translate((vp.width - w * s) / 2, (vp.height - h * s) / 2)
      ..scale(s);
  }

  /// يوسّط الشاشة على دار في خريطة الصورة
  Matrix4 focusM(Map<String, dynamic> p, double w, double h) {
    final pts = shapePts(p);
    var x0 = pts.first.dx, x1 = x0, y0 = pts.first.dy, y1 = y0;
    for (final o in pts) {
      x0 = math.min(x0, o.dx);
      x1 = math.max(x1, o.dx);
      y0 = math.min(y0, o.dy);
      y1 = math.max(y1, o.dy);
    }
    final cx = (x0 + x1) / 2 * w, cy = (y0 + y1) / 2 * h;
    final bw = math.max((x1 - x0) * w, 1.0), bh = math.max((y1 - y0) * h, 1.0);
    final fit = math.min(vp.width / w, vp.height / h);
    final s = math.max(
        fit, math.min(math.min(vp.width / (bw * 4), vp.height / (bh * 4)), 12.0));
    return Matrix4.identity()
      ..translate(vp.width / 2 - cx * s, vp.height / 2 - cy * s)
      ..scale(s);
  }

  List<Map<String, dynamic>> get maps => DB.allMaps;
  Map<String, dynamic>? get cur {
    final l = maps;
    if (l.isEmpty) return null;
    return l.firstWhere((e) => e['id'] == mapId, orElse: () => l.first);
  }

  List<Map<String, dynamic>> get props =>
      DB.allProps.where((p) => p['mapId'] == cur?['id']).toList();

  /// في الخريطة الحية تظهر دور كل المناطق الحية معاً، لأن كل دار محفوظة بإحداثياتها.
  List<Map<String, dynamic>> get liveProps {
    // دور الصورة الجوية محفوظة بإحداثياتها، فتظهر على أي خريطة جوية
    // حتى لو حُذفت منطقتها الأصلية
    return DB.allProps.where((p) => p['lat1'] != null).toList();
  }

  void resetTools() {
    a = b = null;
    drawPts = [];
    draw = false;
    editP = null;
    editPts = [];
    focusP = null;
    placing = null;
    measuring = false;
    mPts = [];
  }

  bool get busyTool => draw || editP != null || placing != null || measuring;

  void zoom(double k) {
    final p = tc.toScene(Offset(vp.width / 2, vp.height / 2));
    tc.value = tc.value.clone()
      ..translate(p.dx, p.dy)
      ..scale(k)
      ..translate(-p.dx, -p.dy);
  }

  Future<void> openSettings() async {
    await Navigator.push(
        context, MaterialPageRoute(builder: (_) => const SettingsPage()));
    setState(() {});
  }

  Future<void> filterDialog() async {
    final q = TextEditingController(text: f.q);
    final price = TextEditingController(
        text: f.maxPrice == null ? '' : f.maxPrice!.toInt().toString());
    final minP = TextEditingController(
        text: f.minPrice == null ? '' : f.minPrice!.toInt().toString());
    var applied = false;
    await showDialog(
        context: context,
        builder: (_) => StatefulBuilder(
              builder: (c, set) => AlertDialog(
                title: const Text('بحث وفلترة'),
                content: SingleChildScrollView(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    TextField(
                        controller: q,
                        decoration: const InputDecoration(
                            labelText: 'رقم الدار / اسم المالك / هاتف / مواصفات')),
                    Row(children: [
                      Expanded(
                          child: TextField(
                              controller: minP,
                              keyboardType: TextInputType.number,
                              decoration:
                                  const InputDecoration(labelText: 'من سعر'))),
                      const SizedBox(width: 8),
                      Expanded(
                          child: TextField(
                              controller: price,
                              keyboardType: TextInputType.number,
                              decoration:
                                  const InputDecoration(labelText: 'إلى سعر'))),
                    ]),
                    SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('إخفاء الدور غير المطابقة'),
                        value: f.hideOthers,
                        onChanged: (v) => set(() => f.hideOthers = v)),
                    chips('النوع', types, f.type, (v) => set(() => f.type = v),
                        all: true),
                    chips('السند', docs, f.doc, (v) => set(() => f.doc = v),
                        all: true),
                    chips('الحالة', statuses, f.status,
                        (v) => set(() => f.status = v),
                        all: true),
                  ]),
                ),
                actions: [
                  TextButton(
                      onPressed: () {
                        f
                          ..q = ''
                          ..type = null
                          ..doc = null
                          ..status = null
                          ..maxPrice = null
                          ..minPrice = null
                          ..hideOthers = false;
                        Navigator.pop(c);
                      },
                      child: const Text('مسح')),
                  FilledButton(
                      onPressed: () {
                        f.q = q.text.trim();
                        f.maxPrice = double.tryParse(price.text.trim());
                        f.minPrice = double.tryParse(minP.text.trim());
                        applied = true;
                        Navigator.pop(c);
                      },
                      child: const Text('تطبيق')),
                ],
              ),
            ));
    setState(() {});
    if (applied && f.active && mounted) {
      final res = DB.allProps.where(f.match).toList();
      final pres = poiMatches();
      final exact = f.q.isEmpty
          ? <Map<String, dynamic>>[]
          : res.where((p) => '${p['number']}' == f.q).toList();
      // نتيجة واحدة (أو رقم دار مطابق تماماً): يذهب إليها مباشرة
      if (exact.length == 1) {
        goToProp(exact.first);
      } else if (res.length + pres.length == 1) {
        res.isNotEmpty ? goToProp(res.first) : goToPoi(pres.first);
      } else {
        showResults();
      }
    }
  }

  /// معالم يطابق اسمها نص البحث
  List<Map<String, dynamic>> poiMatches() => f.q.isEmpty
      ? []
      : DB.allPois.where((x) => '${x['name']}'.contains(f.q)).toList();

  /// قائمة نتائج الفلترة (من كل المناطق). الضغط على نتيجة ينقل الخريطة إليها.
  void showResults() {
    final res = DB.allProps.where(f.match).toList();
    final pres = poiMatches();
    showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        builder: (c) => DraggableScrollableSheet(
              expand: false,
              initialChildSize: .6,
              maxChildSize: .92,
              builder: (_, sc) => Column(children: [
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text('النتائج (${res.length + pres.length})',
                      style: Theme.of(context).textTheme.titleMedium),
                ),
                const Divider(height: 1),
                Expanded(
                  child: res.isEmpty && pres.isEmpty
                      ? const Center(child: Text('لا توجد نتائج مطابقة'))
                      : ListView.builder(
                          controller: sc,
                          itemCount: pres.length + res.length,
                          itemBuilder: (_, i) {
                            if (i < pres.length) {
                              final x = pres[i];
                              return ListTile(
                                leading: CircleAvatar(
                                    backgroundColor: poiColors[x['type']],
                                    child: Icon(poiIcons[x['type']],
                                        color: Colors.white)),
                                title: Text('${x['name']}'),
                                subtitle: Text('${x['type']} • معلم'),
                                trailing: const Icon(Icons.chevron_left),
                                onTap: () {
                                  Navigator.pop(c);
                                  goToPoi(x);
                                },
                              );
                            }
                            final p = res[i - pres.length];
                            return ListTile(
                              leading: Icon(Icons.square,
                                  color: byType
                                      ? typeColor(p['type'])
                                      : statusColors[p['status']]),
                              title: Text('دار ${p['number']} • ${p['type']}'),
                              subtitle: Text(
                                  '${mapNameOf(p['mapId'])} • ${p['status']}${fmtPrice(p['price']).isEmpty ? '' : ' • ${fmtPrice(p['price'])}'}'),
                              trailing: const Icon(Icons.chevron_left),
                              onTap: () {
                                Navigator.pop(c);
                                goToProp(p);
                              },
                            );
                          },
                        ),
                ),
              ]),
            ));
  }

  /// ينتقل إلى الدار (حتى لو كانت في منطقة أخرى) ويميّزها لثوانٍ
  void goToProp(Map<String, dynamic> p) {
    var target = p['mapId'] as String;
    if (!maps.any((x) => x['id'] == target)) {
      // خريطة الدار محذوفة
      if (p['lat1'] == null) {
        return snack('خريطة هذه الدار محذوفة. استرجعها من الإعدادات ← المحذوفات');
      }
      final live = maps.where((x) => x['kind'] == 'live').toList();
      if (live.isEmpty) return snack('أضف خريطة جوية لعرض هذه الدار');
      final cm = cur;
      target = ((cm != null && cm['kind'] == 'live') ? cm : live.first)['id'] as String;
    }
    goToTarget(target, p, propId: p['id']);
  }

  /// ينتقل إلى المعلم مباشرة. معالم الصورة الجوية تظهر في كل الخرائط الحية.
  void goToPoi(Map<String, dynamic> x) {
    if (x['lat'] != null) {
      Map<String, dynamic>? m = cur;
      if (m == null || m['kind'] != 'live') {
        final live = maps.where((e) => e['kind'] == 'live').toList();
        m = live.isEmpty ? null : live.first;
      }
      if (m == null) return snack('لا توجد خريطة جوية لعرض المعلم');
      goToTarget(m['id'] as String, {
        'lat1': x['lat'],
        'lng1': x['lng'],
        'lat2': x['lat'],
        'lng2': x['lng'],
      }, poiId: x['id']);
    } else {
      goToTarget(x['mapId'] as String,
          {'x': x['x'], 'y': x['y'], 'w': 0.0, 'h': 0.0},
          poiId: x['id']);
    }
  }

  void goToTarget(String targetMap, Map<String, dynamic> target,
      {String? propId, String? poiId}) {
    final m = maps.firstWhere((x) => x['id'] == targetMap, orElse: () => {});
    if (m.isEmpty) return;
    final pseudo = Map<String, dynamic>.from(target)..['mapId'] = targetMap;
    setState(() {
      resetTools();
      mapId = targetMap;
      hl = propId;
      hlPoi = poiId;
      focusP = pseudo;
      focusN++;
    });
    if (m['kind'] != 'live' && fitFor == m['id']) {
      tc.value =
          focusM(pseudo, (m['w'] as num).toDouble(), (m['h'] as num).toDouble());
    }
    hlT?.cancel();
    hlT = Timer(const Duration(seconds: 5), () {
      if (mounted) {
        setState(() {
          hl = null;
          hlPoi = null;
        });
      }
    });
  }

  // ---------------- المعالم
  Future<Map<String, String>?> poiDialog(
      {String title = 'إضافة معلم',
      String name = '',
      String type = 'جامع',
      String ok = 'تحديد الموقع على الخريطة'}) async {
    final nameC = TextEditingController(text: name);
    var t = type;
    return showDialog<Map<String, String>>(
        context: context,
        builder: (_) => StatefulBuilder(
              builder: (d, set) => AlertDialog(
                title: Text(title),
                content: SingleChildScrollView(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    TextField(
                        controller: nameC,
                        autofocus: true,
                        decoration: const InputDecoration(
                            labelText: 'اسم المعلم (مثال: جامع الرحمن)')),
                    const SizedBox(height: 12),
                    Wrap(spacing: 6, runSpacing: 4, children: [
                      for (final e in poiIcons.entries)
                        ChoiceChip(
                            avatar: Icon(e.value, size: 18, color: poiColors[e.key]),
                            label: Text(e.key),
                            selected: t == e.key,
                            onSelected: (_) => set(() => t = e.key)),
                    ]),
                  ]),
                ),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(d),
                      child: const Text('إلغاء')),
                  FilledButton(
                      onPressed: () => Navigator.pop(d, {
                            'name': nameC.text.trim().isEmpty ? t : nameC.text.trim(),
                            'type': t,
                          }),
                      child: Text(ok)),
                ],
              ),
            ));
  }

  /// يسأل عن الاسم والنوع ثم ينتظر الضغط على الخريطة لتحديد الموقع
  Future<void> addPoi() async {
    final r = await poiDialog();
    if (r == null || !mounted) return;
    setState(() {
      resetTools();
      placing = {'id': newId(), 'name': r['name'], 'type': r['type']};
    });
  }

  Future<void> placeLive(LatLng ll) async {
    final p = Map<String, dynamic>.from(placing!)
      ..['lat'] = ll.latitude
      ..['lng'] = ll.longitude
      ..remove('mapId')
      ..remove('x')
      ..remove('y');
    await DB.putPoi(p);
    if (mounted) {
      setState(() {
        placing = null;
        hlPoi = p['id'];
      });
    }
  }

  Future<void> placeImage(String mapId, double x, double y) async {
    final p = Map<String, dynamic>.from(placing!)
      ..['mapId'] = mapId
      ..['x'] = x
      ..['y'] = y
      ..remove('lat')
      ..remove('lng');
    await DB.putPoi(p);
    if (mounted) {
      setState(() {
        placing = null;
        hlPoi = p['id'];
      });
    }
  }

  /// قائمة المعالم: الضغط على معلم ينقل الخريطة إلى موقعه مباشرة
  void showPlaces() {
    var q = '';
    String? tf;
    showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        builder: (c) => StatefulBuilder(builder: (c, set) {
              final list = DB.allPois
                  .where((x) =>
                      (tf == null || x['type'] == tf) &&
                      (q.isEmpty || '${x['name']}'.contains(q)))
                  .toList();
              return DraggableScrollableSheet(
                expand: false,
                initialChildSize: .65,
                maxChildSize: .92,
                builder: (_, sc) => Column(children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
                    child: Row(children: [
                      Expanded(
                          child: TextField(
                              onChanged: (v) => set(() => q = v.trim()),
                              decoration: const InputDecoration(
                                  prefixIcon: Icon(Icons.search),
                                  hintText: 'ابحث عن معلم',
                                  isDense: true))),
                      const SizedBox(width: 8),
                      FilledButton.icon(
                          onPressed: () {
                            Navigator.pop(c);
                            addPoi();
                          },
                          icon: const Icon(Icons.add_location_alt),
                          label: const Text('إضافة')),
                    ]),
                  ),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(children: [
                      for (final t in [null, ...poiIcons.keys])
                        Padding(
                          padding: const EdgeInsets.only(left: 6),
                          child: ChoiceChip(
                              label: Text(t ?? 'الكل'),
                              selected: tf == t,
                              onSelected: (_) => set(() => tf = t)),
                        ),
                    ]),
                  ),
                  const Divider(height: 1),
                  Expanded(
                    child: list.isEmpty
                        ? const Center(
                            child: Text('لا توجد معالم. أضف جامعاً أو ملعباً أو مستشفى'))
                        : ListView.builder(
                            controller: sc,
                            itemCount: list.length,
                            itemBuilder: (_, i) {
                              final x = list[i];
                              return ListTile(
                                leading: CircleAvatar(
                                    backgroundColor: poiColors[x['type']],
                                    child: Icon(poiIcons[x['type']],
                                        color: Colors.white)),
                                title: Text('${x['name']}'),
                                subtitle: Text(
                                    '${x['type']}${x['mapId'] != null ? ' • ${mapNameOf(x['mapId'])}' : ''}'),
                                trailing: const Icon(Icons.chevron_left),
                                onTap: () {
                                  Navigator.pop(c);
                                  goToPoi(x);
                                },
                              );
                            },
                          ),
                  ),
                ]),
              );
            }));
  }

  void poiSheet(Map<String, dynamic> x) {
    showModalBottomSheet(
        context: context,
        builder: (c) => SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        CircleAvatar(
                            backgroundColor: poiColors[x['type']],
                            child: Icon(poiIcons[x['type']], color: Colors.white)),
                        const SizedBox(width: 12),
                        Expanded(
                            child: Text('${x['name']}',
                                style: Theme.of(context).textTheme.titleLarge)),
                      ]),
                      Text('${x['type']}',
                          style: const TextStyle(color: Colors.grey)),
                      const SizedBox(height: 12),
                      Wrap(spacing: 8, runSpacing: 6, children: [
                        FilledButton.icon(
                            onPressed: () async {
                              Navigator.pop(c);
                              final r = await poiDialog(
                                  title: 'تعديل المعلم',
                                  name: '${x['name']}',
                                  type: '${x['type']}',
                                  ok: 'حفظ');
                              if (r == null) return;
                              await DB.putPoi(Map<String, dynamic>.from(x)
                                ..['name'] = r['name']
                                ..['type'] = r['type']);
                              if (mounted) setState(() {});
                            },
                            icon: const Icon(Icons.edit),
                            label: const Text('تعديل')),
                        OutlinedButton.icon(
                            onPressed: () {
                              Navigator.pop(c);
                              setState(() {
                                resetTools();
                                placing = Map<String, dynamic>.from(x);
                              });
                            },
                            icon: const Icon(Icons.open_with),
                            label: const Text('نقل')),
                        OutlinedButton.icon(
                            onPressed: () async {
                              Navigator.pop(c);
                              if (await confirm(context,
                                  'حذف المعلم «${x['name']}»؟')) {
                                await DB.delPoi(x['id']);
                                if (!mounted) return;
                                setState(() {});
                                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                                    content: Text('تم حذف «${x['name']}»'),
                                    action: SnackBarAction(
                                        label: 'تراجع',
                                        onPressed: () async {
                                          await DB.restore('poi', x['id']);
                                          if (mounted) setState(() {});
                                        })));
                              }
                            },
                            icon: const Icon(Icons.delete),
                            label: const Text('حذف')),
                      ]),
                    ]),
              ),
            ));
  }

  /// علامة المعلم (دائرة بأيقونته + اسمه). k = معامل الحجم (1/التكبير في خريطة الصورة)
  Widget poiMarker(Map<String, dynamic> x, Offset o, double k, bool label) {
    final isHl = x['id'] == hlPoi;
    final col = poiColors[x['type']] ?? Colors.blueGrey;
    final d = (isHl ? 40 : 30) * k;
    return Positioned(
      left: o.dx - 70 * k,
      top: o.dy - d / 2,
      width: 140 * k,
      child: GestureDetector(
        onTap: busyTool ? null : () => poiSheet(x),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: d,
            height: d,
            decoration: BoxDecoration(
                color: col,
                shape: BoxShape.circle,
                border: Border.all(
                    color: isHl ? Colors.yellow : Colors.white, width: (isHl ? 3 : 2) * k),
                boxShadow: [BoxShadow(blurRadius: 4 * k, color: Colors.black45)]),
            child: Icon(poiIcons[x['type']] ?? Icons.place,
                color: Colors.white, size: d * .6),
          ),
          if (label || isHl)
            Container(
              margin: EdgeInsets.only(top: 2 * k),
              padding: EdgeInsets.symmetric(horizontal: 5 * k, vertical: 1 * k),
              decoration: BoxDecoration(
                  color: Colors.black.withOpacity(.65),
                  borderRadius: BorderRadius.circular(8 * k)),
              child: Text('${x['name']}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: Colors.white, fontSize: 11 * k)),
            ),
        ]),
      ),
    );
  }

  String mapNameOf(String id) {
    final r = DB.maps.get(id);
    if (r == null) return '';
    final m = asMap(r);
    return m['del'] == true ? '${m['name']} (محذوفة)' : '${m['name']}';
  }

  void details(Map<String, dynamic> p) {
    final photos = (p['photos'] as List? ?? []).cast<Uint8List>();
    final mt = metricOf(p);
    final area = areaOf(p, mt), ppm = perMeter(p, mt);
    final dims = dimsOf(shapePts(p), mt);
    Widget row(String l, String v) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(
                width: 90,
                child: Text(l, style: const TextStyle(color: Colors.grey))),
            Expanded(child: SelectableText(v.isEmpty ? '-' : v)),
          ]),
        );
    showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        builder: (c) => SafeArea(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('دار رقم ${p['number']}',
                          style: Theme.of(context).textTheme.titleLarge),
                      const Divider(),
                      row('المنطقة', mapNameOf(p['mapId'])),
                      row('النوع', p['type']),
                      row('السند', p['doc']),
                      row('الحالة', p['status']),
                      row('السعر', fmtPrice(p['price'])),
                      if (dims != null) row('الأبعاد', dims),
                      if (area != null) row('المساحة', '${fmtNum(area)} م²'),
                      if (ppm != null) row('سعر المتر', fmtNum(ppm)),
                      row('اسم المالك', (p['owner'] ?? '') as String),
                      row('هاتف المالك', p['phone']),
                      row('المواصفات', p['notes']),
                      if (photos.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        SizedBox(
                          height: 110,
                          child: ListView(
                              scrollDirection: Axis.horizontal,
                              children: [
                                for (final ph in photos)
                                  Padding(
                                    padding: const EdgeInsets.only(left: 8),
                                    child: GestureDetector(
                                      onTap: () => showDialog(
                                          context: context,
                                          builder: (_) => Dialog(
                                              child: InteractiveViewer(
                                                  child: Image.memory(ph)))),
                                      child: Image.memory(ph, height: 110),
                                    ),
                                  )
                              ]),
                        ),
                      ],
                      const SizedBox(height: 12),
                      Wrap(spacing: 8, runSpacing: 6, children: [
                        FilledButton.icon(
                            onPressed: () {
                              Navigator.pop(c);
                              showEditor(context, p, false)
                                  .then((_) => setState(() {}));
                            },
                            icon: const Icon(Icons.edit),
                            label: const Text('تعديل')),
                        OutlinedButton.icon(
                            onPressed: () {
                              Navigator.pop(c);
                              startEdit(p);
                            },
                            icon: const Icon(Icons.open_with),
                            label: const Text('تعديل الشكل')),
                        OutlinedButton.icon(
                            onPressed: () =>
                                shareProp(context, p, mapNameOf(p['mapId'])),
                            icon: const Icon(Icons.share),
                            label: const Text('مشاركة')),
                        OutlinedButton.icon(
                            onPressed: () async {
                              Navigator.pop(c);
                              if (await confirm(context,
                                  'حذف هذا الدار؟ (يمكن استرجاعها من المحذوفات)')) {
                                await DB.delProp(p['id']);
                                setState(() {});
                                if (mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                          content:
                                              Text('تم حذف دار ${p['number']}'),
                                          action: SnackBarAction(
                                              label: 'تراجع',
                                              onPressed: () async {
                                                final e = await DB.restore(
                                                    'prop', p['id']);
                                                if (e != null) snack(e);
                                                if (mounted) setState(() {});
                                              })));
                                }
                              }
                            },
                            icon: const Icon(Icons.delete),
                            label: const Text('حذف')),
                      ]),
                    ]),
              ),
            ));
  }

  // ---------------- تعديل شكل الدار
  // تعديل حر: اسحب أي نقطة، اضغط على أي خط لكتابة طوله بالمتر،
  // اضغط مطولاً على خط لإضافة نقطة وعلى نقطة لحذفها، والمقبض البرتقالي يحرّك الشكل كله.
  void startEdit(Map<String, dynamic> p) {
    setState(() {
      draw = false;
      a = b = null;
      drawPts = [];
      hl = null;
      editP = p;
      editPts = shapePts(p);
      dragIdx = -2;
      measuring = false;
      mPts = [];
    });
  }

  Future<void> saveEdit() async {
    final p = Map<String, dynamic>.from(editP!);
    setShape(p, editPts, isAxisRect(editPts), isLiveProp(p));
    await DB.putProp(p);
    if (mounted) {
      setState(() {
        editP = null;
        editPts = [];
      });
    }
  }

  void cancelEdit() => setState(() {
        editP = null;
        editPts = [];
      });

  String _plain(double v) {
    var s = v.toStringAsFixed(2);
    if (s.contains('.')) {
      s = s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
    }
    return s;
  }

  /// يغيّر طول الخط i إلى [len] متراً دون تغيير اتجاهه.
  /// الرباعي المتوازي الأضلاع (ومنه المستطيل) يحافظ على شكله وزواياه.
  void applyEdgeLength(int i, double len, bool fixFirst, Metric mt) {
    final n = editPts.length, j = (i + 1) % n;
    final q = [for (final o in editPts) mt.toM(o)];
    final fixedI = fixFirst ? i : j, movI = fixFirst ? j : i;
    final v = q[movI] - q[fixedI];
    final cur = v.distance;
    if (cur < 1e-9) return;
    final delta = v / cur * (len - cur);
    var parallelogram = false;
    if (n == 4) {
      final perim = (q[1] - q[0]).distance +
          (q[2] - q[1]).distance +
          (q[3] - q[2]).distance +
          (q[0] - q[3]).distance;
      parallelogram = ((q[0] + q[2]) - (q[1] + q[3])).distance < 0.02 * perim;
    }
    final live = mt.live;
    Offset fix(Offset o) => live ? o : Offset(_c01(o.dx), _c01(o.dy));
    editPts[movI] = fix(mt.fromM(q[movI] + delta));
    if (parallelogram) {
      final partner = fixFirst ? (j + 1) % n : (i - 1 + n) % n;
      editPts[partner] = fix(mt.fromM(q[partner] + delta));
    }
  }

  /// نافذة كتابة طول الخط. في خرائط الصور بلا مقياس تعمل كمعايرة للمقياس.
  Future<void> editEdge(int i) async {
    final p = editP!;
    final live = isLiveProp(p);
    final n = editPts.length, j = (i + 1) % n;
    final mt = metricOf(p);
    final cur = mt?.dist(editPts[i], editPts[j]);
    final c = TextEditingController(text: cur == null ? '' : _plain(cur));
    var fixFirst = true, calibrate = false;
    final ok = await showDialog<bool>(
        context: context,
        builder: (_) => StatefulBuilder(
              builder: (d, set) => AlertDialog(
                title: Text('طول الخط ${i + 1}'),
                content: SingleChildScrollView(
                  child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (mt == null)
                          const Padding(
                            padding: EdgeInsets.only(bottom: 8),
                            child: Text(
                                'هذه الخريطة بلا مقياس. اكتب الطول الحقيقي لهذا الخط بالمتر لمعايرة الخريطة، وبعدها تظهر كل الأطوال والمساحات بالمتر.'),
                          ),
                        TextField(
                            controller: c,
                            autofocus: true,
                            keyboardType: const TextInputType.numberWithOptions(
                                decimal: true),
                            decoration: const InputDecoration(
                                labelText: 'الطول الحقيقي بالمتر',
                                suffixText: 'م')),
                        if (mt != null) ...[
                          const SizedBox(height: 12),
                          const Text('الطرف الذي يبقى ثابتاً:'),
                          const SizedBox(height: 4),
                          SegmentedButton<bool>(
                            showSelectedIcon: false,
                            segments: const [
                              ButtonSegment(value: true, label: Text('بداية الخط')),
                              ButtonSegment(value: false, label: Text('نهاية الخط')),
                            ],
                            selected: {fixFirst},
                            onSelectionChanged: (s) => set(() => fixFirst = s.first),
                          ),
                          if (!live)
                            SwitchListTile(
                                contentPadding: EdgeInsets.zero,
                                title: const Text('اعتماد هذا الطول لمعايرة الخريطة'),
                                subtitle: const Text('بدل تغيير شكل الدار'),
                                value: calibrate,
                                onChanged: (v) => set(() => calibrate = v)),
                        ],
                      ]),
                ),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(d, false),
                      child: const Text('إلغاء')),
                  FilledButton(
                      onPressed: () => Navigator.pop(d, true),
                      child: const Text('حفظ')),
                ],
              ),
            ));
    if (ok != true) return;
    final v = numOf(c.text);
    if (v == null || v <= 0) return snack('اكتب رقماً صحيحاً أكبر من صفر');
    if (mt == null || calibrate) {
      final rec = DB.maps.get(p['mapId']);
      if (rec == null) return;
      final mr = asMap(rec);
      final dx = (editPts[i].dx - editPts[j].dx) * (mr['w'] as num).toDouble();
      final dy = (editPts[i].dy - editPts[j].dy) * (mr['h'] as num).toDouble();
      final px = math.sqrt(dx * dx + dy * dy);
      if (px < 1) return snack('الخط قصير جداً للمعايرة');
      mr['mpp'] = v / px;
      await DB.putMap(mr);
      snack('تمت معايرة الخريطة، ستظهر الأطوال والمساحات بالمتر');
      if (mounted) setState(() {});
    } else {
      setState(() => applyEdgeLength(i, v, fixFirst, mt));
    }
  }

  /// تحريك/تكبير الخريطة الجوية يدوياً (أثناء التعديل تُعطَّل حركتها الذاتية)
  void liveView(MapController mc, Offset focal, Offset delta, double ratio) {
    final cam = mc.camera;
    final half = Offset(cam.nonRotatedSize.width / 2, cam.nonRotatedSize.height / 2);
    final z = cam.zoom;
    final z2 = math.max(3.0, math.min(21.0, z + math.log(ratio) / math.ln2));
    final c = mercPx(cam.center.latitude, cam.center.longitude, z);
    final prev = focal - delta;
    final wf = (c + (prev - half)) * math.pow(2, z2 - z).toDouble();
    final c2 = wf - (focal - half);
    final ll = mercLatLng(c2, z2);
    mc.move(LatLng(ll.lat, ll.lng), z2);
  }

  void imageView(Offset focal, Offset delta, double ratio) {
    var r = ratio;
    final cs = tc.value.getMaxScaleOnAxis();
    if (cs * r < .02 || cs * r > 12) r = 1;
    final prev = focal - delta;
    final m = Matrix4.identity()
      ..translate(focal.dx, focal.dy)
      ..scale(r)
      ..translate(-prev.dx, -prev.dy);
    tc.value = m * tc.value;
  }

  /// طبقة التعديل فوق الخريطة. تستقبل كل اللمسات بنفسها (لا تنافس الخريطة).
  Widget editOverlay({
    required Offset Function(Offset) toScr,
    required Offset Function(Offset) fromScr,
    required void Function(Offset focal, Offset delta, double ratio) moveView,
    required Metric? metric,
  }) {
    List<Offset> scrPts() => [for (final o in editPts) toScr(o)];
    final lens = metric == null ? null : edgeLengths(editPts, metric);
    // رأس (0..n) أو -1 المركز أو -2 لا شيء
    int hit(Offset p) {
      final s = scrPts();
      var best = -2;
      var bd = 34.0;
      for (var i = 0; i < s.length; i++) {
        final d = (s[i] - p).distance;
        if (d < bd) {
          bd = d;
          best = i;
        }
      }
      if (best >= 0) return best;
      return (centroid(s) - p).distance < 36 ? -1 : -2;
    }

    int edgeAt(Offset p) {
      final s = scrPts();
      for (final o in s) {
        if ((o - p).distance < 30) return -1;
      }
      if ((centroid(s) - p).distance < 36) return -1;
      var best = -1;
      var bd = 28.0;
      for (var i = 0; i < s.length; i++) {
        final d = distToSeg(p, s[i], s[(i + 1) % s.length]);
        if (d < bd) {
          bd = d;
          best = i;
        }
      }
      return best;
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onScaleStart: (d) {
        lastScale = 1;
        lastCount = d.pointerCount;
        setState(() => dragIdx = d.pointerCount == 1 ? hit(d.localFocalPoint) : -2);
      },
      onScaleUpdate: (d) {
        final changed = d.pointerCount != lastCount;
        if (changed) {
          lastCount = d.pointerCount;
          lastScale = d.scale;
        }
        final delta = changed ? Offset.zero : d.focalPointDelta;
        if (d.pointerCount >= 2) {
          final r = d.scale / lastScale;
          lastScale = d.scale;
          if (dragIdx != -2) {
            setState(() => dragIdx = -2);
          }
          moveView(d.localFocalPoint, delta, r);
        } else if (dragIdx >= 0 && dragIdx < editPts.length) {
          setState(() => editPts[dragIdx] = fromScr(toScr(editPts[dragIdx]) + delta));
        } else if (dragIdx == -1) {
          setState(() => editPts = [for (final o in editPts) fromScr(toScr(o) + delta)]);
        } else {
          moveView(d.localFocalPoint, delta, 1);
        }
      },
      onScaleEnd: (_) => setState(() => dragIdx = -2),
      onTapUp: (d) {
        final i = edgeAt(d.localPosition);
        if (i >= 0) editEdge(i);
      },
      onLongPressStart: (d) {
        final p = d.localPosition, s = scrPts();
        final vi = hit(p);
        if (vi >= 0) {
          if (editPts.length > 3) {
            HapticFeedback.mediumImpact();
            setState(() => editPts.removeAt(vi));
          } else {
            snack('أقل عدد نقاط هو 3');
          }
          return;
        }
        final ei = edgeAt(p);
        if (ei >= 0) {
          HapticFeedback.mediumImpact();
          final q = fromScr(projOnSeg(p, s[ei], s[(ei + 1) % s.length]));
          setState(() => editPts.insert(ei + 1, q));
        }
      },
      child: CustomPaint(
          size: Size.infinite, painter: EditPainter(scrPts(), lens, dragIdx)),
    );
  }

  // ---------------- قياس المسافة بالدبابيس
  Widget measureFab() => FloatingActionButton.small(
        heroTag: 'ms',
        tooltip: 'قياس مسافة (دبابيس)',
        backgroundColor: measuring ? Colors.deepPurple : null,
        foregroundColor: measuring ? Colors.white : null,
        onPressed: () => setState(() {
          final on = !measuring;
          resetTools();
          measuring = on;
        }),
        child: const Icon(Icons.straighten),
      );

  /// مسافات المقاطع بالمتر الحقيقي، أو null إن كانت خريطة الصورة غير معايرة
  List<double>? measureSegs(Map<String, dynamic> m) {
    final live = m['kind'] == 'live';
    var mpp = 0.0, w = 0.0, h = 0.0;
    if (!live) {
      final v = numOf(m['mpp']);
      if (v == null || v <= 0) return null;
      mpp = v;
      w = (m['w'] as num).toDouble();
      h = (m['h'] as num).toDouble();
    }
    return [
      for (var i = 0; i + 1 < mPts.length; i++)
        live
            ? haversine(mPts[i].dy, mPts[i].dx, mPts[i + 1].dy, mPts[i + 1].dx)
            : Offset((mPts[i].dx - mPts[i + 1].dx) * w,
                        (mPts[i].dy - mPts[i + 1].dy) * h)
                    .distance *
                mpp
    ];
  }

  Widget measureBar(Map<String, dynamic> m) {
    final segs = measureSegs(m);
    final total = segs?.fold<double>(0, (a, b) => a + b);
    return Container(
      width: double.infinity,
      color: Colors.deepPurple.shade100,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (segs == null)
              const Text('هذه الخريطة غير معايرة، لا تُعرف المسافة بالمتر')
            else if (mPts.isEmpty)
              const Text('قياس المسافة: اضغط على الخريطة لوضع الدبوس الأول')
            else if (mPts.length < 2)
              const Text('ضع الدبوس التالي')
            else
              Text('المسافة: ${fmtDist(total!)}',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            if (segs == null && mPts.length >= 2)
              TextButton(
                  onPressed: () => calibrateMeasure(m),
                  child: const Text('معايرة بهذا الطول')),
            IconButton(
                tooltip: 'تراجع عن آخر دبوس',
                icon: const Icon(Icons.undo),
                onPressed: mPts.isEmpty ? null : () => setState(() => mPts.removeLast())),
            TextButton(
                onPressed: mPts.isEmpty ? null : () => setState(() => mPts = []),
                child: const Text('مسح')),
            TextButton(
                onPressed: () => setState(() {
                      measuring = false;
                      mPts = [];
                    }),
                child: const Text('إغلاق')),
          ]),
    );
  }

  /// معايرة خريطة صورة: المسافة الحقيقية بين أول دبوسين
  Future<void> calibrateMeasure(Map<String, dynamic> m) async {
    if (mPts.length < 2) return;
    final c = TextEditingController();
    final ok = await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
              title: const Text('معايرة الخريطة'),
              content: TextField(
                  controller: c,
                  autofocus: true,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                      labelText: 'المسافة الحقيقية بين الدبوسين 1 و 2',
                      suffixText: 'م')),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(d, false),
                    child: const Text('إلغاء')),
                FilledButton(
                    onPressed: () => Navigator.pop(d, true),
                    child: const Text('حفظ')),
              ],
            ));
    if (ok != true) return;
    final v = numOf(c.text);
    if (v == null || v <= 0) return snack('اكتب رقماً صحيحاً أكبر من صفر');
    final px = Offset((mPts[0].dx - mPts[1].dx) * (m['w'] as num).toDouble(),
            (mPts[0].dy - mPts[1].dy) * (m['h'] as num).toDouble())
        .distance;
    if (px < 1) return snack('الدبوسان متقاربان جداً');
    final rec = DB.maps.get(m['id']);
    if (rec == null) return;
    final mr = asMap(rec);
    mr['mpp'] = v / px;
    await DB.putMap(mr);
    if (mounted) setState(() {});
  }

  // ---------------- GPS
  Future<void> gpsPressed(MapController mc) async {
    if (posSub != null) {
      if (me != null) {
        mc.move(me!, math.max(mc.camera.zoom, 18.0));
      }
      return;
    }
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        return snack('فعّل خدمة الموقع (GPS) في الجهاز');
      }
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        return snack('لم يتم السماح للتطبيق بالوصول إلى الموقع');
      }
      var first = true;
      posSub = Geolocator.getPositionStream(
              locationSettings: const LocationSettings(
                  accuracy: LocationAccuracy.high, distanceFilter: 3))
          .listen((pos) {
        if (!mounted) return;
        final ll = LatLng(pos.latitude, pos.longitude);
        setState(() {
          me = ll;
          meAcc = pos.accuracy;
        });
        if (first) {
          first = false;
          final c = lmc;
          if (c != null) c.move(ll, math.max(c.camera.zoom, 18.0));
        }
      }, onError: (_) {
        snack('تعذر تحديد الموقع');
        stopGps();
      });
      setState(() {});
    } catch (_) {
      snack('تعذر تحديد الموقع');
    }
  }

  void stopGps() {
    posSub?.cancel();
    setState(() {
      posSub = null;
      me = null;
    });
  }

  List<Widget> meDot(MapCamera cam) {
    final o = cam.latLngToScreenOffset(me!);
    final mpp = 156543.03392 *
        math.cos(me!.latitude * math.pi / 180) /
        math.pow(2, cam.zoom);
    final r = math.min(meAcc / mpp, 2000.0);
    return [
      if (r > 14)
        Positioned(
            left: o.dx - r,
            top: o.dy - r,
            width: 2 * r,
            height: 2 * r,
            child: IgnorePointer(
                child: DecoratedBox(
                    decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Colors.blue.withOpacity(.15),
                        border:
                            Border.all(color: Colors.blue.withOpacity(.4)))))),
      Positioned(
          left: o.dx - 10,
          top: o.dy - 10,
          width: 20,
          height: 20,
          child: IgnorePointer(
              child: DecoratedBox(
                  decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.blue,
                      border: Border.all(color: Colors.white, width: 3),
                      boxShadow: const [
                    BoxShadow(blurRadius: 4, color: Colors.black38)
                  ])))),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final m = cur;
    return Scaffold(
      appBar: AppBar(
        title: m == null
            ? const Text('خريطة المكتب')
            : DropdownButton<String>(
                value: m['id'],
                underline: const SizedBox(),
                items: [
                  for (final x in maps)
                    DropdownMenuItem(value: x['id'] as String, child: Text(x['name']))
                ],
                onChanged: (v) => setState(() {
                  mapId = v;
                  resetTools();
                }),
              ),
        actions: [
          IconButton(
              tooltip: 'رسم دار جديد',
              isSelected: draw,
              icon: const Icon(Icons.add_box_outlined),
              selectedIcon: const Icon(Icons.add_box),
              onPressed: (m == null || editP != null || placing != null)
                  ? null
                  : () => setState(() {
                        draw = !draw;
                        a = b = null;
                        drawPts = [];
                        measuring = false;
                        mPts = [];
                      })),
          IconButton(
              tooltip: 'المعالم (جامع، ملعب، مستشفى...)',
              icon: const Icon(Icons.place),
              onPressed: m == null ? null : showPlaces),
          if (Sync.enabled) const SyncIcon(),
          IconButton(
              tooltip: 'بحث وفلترة',
              icon: Badge(
                  isLabelVisible: f.active, child: const Icon(Icons.search)),
              onPressed: filterDialog),
          IconButton(
              tooltip: 'الإعدادات',
              icon: const Icon(Icons.settings),
              onPressed: openSettings),
        ],
      ),
      body: m == null
          ? Center(
              child: FilledButton.icon(
                  onPressed: openSettings,
                  icon: const Icon(Icons.add_photo_alternate),
                  label: const Text('أضف خريطة من الإعدادات')))
          : Column(children: [
              if (draw)
                Container(
                    width: double.infinity,
                    color: Colors.amber.shade100,
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    child: Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          SegmentedButton<int>(
                            showSelectedIcon: false,
                            style: const ButtonStyle(
                                visualDensity: VisualDensity.compact),
                            segments: const [
                              ButtonSegment(
                                  value: 0,
                                  icon: Icon(Icons.crop_square),
                                  label: Text('مستطيل')),
                              ButtonSegment(
                                  value: 1,
                                  icon: Icon(Icons.change_history),
                                  label: Text('مضلع')),
                            ],
                            selected: {drawMode},
                            onSelectionChanged: (s) => setState(() {
                              drawMode = s.first;
                              a = b = null;
                              drawPts = [];
                            }),
                          ),
                          if (drawMode == 0)
                            const Text('اسحب لرسم الدار (التحريك معطل)')
                          else ...[
                            Text('اضغط لإضافة نقاط (${drawPts.length})'),
                            IconButton(
                                tooltip: 'تراجع عن آخر نقطة',
                                icon: const Icon(Icons.undo),
                                onPressed: drawPts.isEmpty
                                    ? null
                                    : () => setState(() => drawPts.removeLast())),
                            FilledButton(
                                onPressed:
                                    drawPts.length < 3 ? null : () => finishPoly(m),
                                child: const Text('إنهاء')),
                          ],
                        ])),
              if (measuring) measureBar(m),
              if (placing != null)
                Container(
                    width: double.infinity,
                    color: Colors.purple.shade100,
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    child: Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text('اضغط على الخريطة لتحديد موقع «${placing!['name']}»'),
                          if (me != null && m['kind'] == 'live')
                            TextButton.icon(
                                onPressed: () => placeLive(me!),
                                icon: const Icon(Icons.my_location),
                                label: const Text('موقعي الحالي')),
                          TextButton(
                              onPressed: () => setState(() => placing = null),
                              child: const Text('إلغاء')),
                        ])),
              if (editP != null)
                Container(
                    width: double.infinity,
                    color: Colors.lightBlue.shade100,
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    child: Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                              'تعديل شكل دار ${editP!['number']}: اسحب النقاط • اضغط على أي خط لكتابة طوله • مطولاً على خط لإضافة نقطة أو على نقطة لحذفها'),
                          FilledButton(onPressed: saveEdit, child: const Text('حفظ')),
                          TextButton(onPressed: cancelEdit, child: const Text('إلغاء')),
                        ])),
              // شريط واحد: دليل الألوان + التلوين + الفلاتر (يتمرر أفقياً)
              SizedBox(
                height: 44,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  children: [
                    Center(
                        child: Row(children: [
                      for (final e in (byType ? typeColors : statusColors).entries) ...[
                        Icon(Icons.square,
                            color: byType ? typeColor(e.key) : e.value, size: 14),
                        Text(' ${e.key}  '),
                      ],
                    ])),
                    const SizedBox(width: 4),
                    Center(
                      child: ActionChip(
                          visualDensity: VisualDensity.compact,
                          avatar: const Icon(Icons.palette_outlined, size: 16),
                          label: Text(byType ? 'النوع' : 'الحالة'),
                          onPressed: () => setState(() => byType = !byType)),
                    ),
                    const SizedBox(width: 10),
                    if (f.active)
                      Padding(
                        padding: const EdgeInsets.only(left: 6),
                        child: Center(
                          child: ActionChip(
                              visualDensity: VisualDensity.compact,
                              avatar: const Icon(Icons.list, size: 18),
                              label: Text(
                                  'النتائج (${DB.allProps.where(f.match).length})'),
                              onPressed: showResults),
                        ),
                      ),
                    for (final t in [null, ...types])
                      Padding(
                        padding: const EdgeInsets.only(left: 6),
                        child: Center(
                          child: ChoiceChip(
                              visualDensity: VisualDensity.compact,
                              label: Text(t == null ? 'الكل' : '$t فقط'),
                              selected: f.type == t,
                              onSelected: (_) => setState(() => f.type = t)),
                        ),
                      ),
                    const SizedBox(width: 6),
                    Center(
                      child: FilterChip(
                          visualDensity: VisualDensity.compact,
                          label: const Text('إخفاء الباقي'),
                          selected: f.hideOthers,
                          onSelected: (v) => setState(() => f.hideOthers = v)),
                    ),
                  ],
                ),
              ),
              Expanded(child: viewer(m)),
            ]),
    );
  }

  Widget viewer(Map<String, dynamic> m) {
    if (m['kind'] == 'live') return liveViewer(m);
    final w = (m['w'] as num).toDouble(), h = (m['h'] as num).toDouble();
    final ps = props;
    final mpp = numOf(m['mpp']);
    final imgMetric = (mpp != null && mpp > 0) ? Metric.image(w * mpp, h * mpp) : null;
    return LayoutBuilder(builder: (c, box) {
      vp = Size(box.maxWidth, box.maxHeight);
      if (fitFor != m['id'] || fitW != vp.width) {
        fitFor = m['id'];
        fitW = vp.width;
        final fp = (focusP != null && focusP!['mapId'] == m['id']) ? focusP : null;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          tc.value = fp != null ? focusM(fp, w, h) : fitM(w, h);
        });
      }
      final rectDraw = draw && drawMode == 0;
      return Stack(children: [
        ClipRect(
          child: InteractiveViewer(
            transformationController: tc,
            constrained: false,
            minScale: 0.02,
            maxScale: 12,
            boundaryMargin: const EdgeInsets.all(3000),
            panEnabled: !rectDraw && editP == null,
            scaleEnabled: !rectDraw && editP == null,
            child: SizedBox(
              width: w,
              height: h,
              child: Stack(children: [
                Image.memory(m['img'] as Uint8List,
                    width: w, height: h, fit: BoxFit.fill),
                AnimatedBuilder(
                  animation: tc,
                  builder: (_, __) {
                    final sc = tc.value.getMaxScaleOnAxis();
                    return Stack(children: [
                      for (final p in ps)
                        if (p['id'] != editP?['id']) shapeWidget(p, w, h, sc, imgMetric),
                      if (mPts.isNotEmpty)
                        Positioned.fill(
                            child: IgnorePointer(
                                child: CustomPaint(
                                    painter: MeasurePainter([
                          for (final o in mPts) Offset(o.dx * w, o.dy * h)
                        ], measureSegs(m), 1 / sc)))),
                      for (final x in DB.allPois)
                        if (x['lat'] == null && x['mapId'] == m['id'] && x['id'] != placing?['id'])
                          poiMarker(x, Offset((x['x'] as num) * w, (x['y'] as num) * h),
                              1 / sc, sc >= .3),
                      if (draw && drawMode == 1 && drawPts.isNotEmpty)
                        Positioned.fill(
                            child: IgnorePointer(
                                child: CustomPaint(
                                    painter: DraftPainter([
                          for (final o in drawPts) Offset(o.dx * w, o.dy * h)
                        ], 1 / sc)))),
                    ]);
                  },
                ),
                if (rectDraw)
                  Positioned.fill(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onPanStart: (d) => setState(() {
                        a = d.localPosition;
                        b = d.localPosition;
                      }),
                      onPanUpdate: (d) => setState(() => b = d.localPosition),
                      onPanEnd: (_) => finishDraw(m, w, h),
                    ),
                  ),
                if (measuring)
                  Positioned.fill(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTapUp: (d) => setState(() => mPts.add(Offset(
                          _c01(d.localPosition.dx / w),
                          _c01(d.localPosition.dy / h)))),
                    ),
                  ),
                if (placing != null)
                  Positioned.fill(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTapUp: (d) => placeImage(m['id'] as String,
                          _c01(d.localPosition.dx / w), _c01(d.localPosition.dy / h)),
                    ),
                  ),
                if (draw && drawMode == 1)
                  Positioned.fill(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTapUp: (d) => setState(() => drawPts.add(Offset(
                          _c01(d.localPosition.dx / w),
                          _c01(d.localPosition.dy / h)))),
                    ),
                  ),
                if (a != null && b != null)
                  Positioned.fromRect(
                    rect: Rect.fromPoints(a!, b!),
                    child: IgnorePointer(
                        child: Container(
                            decoration: BoxDecoration(
                                color: Colors.blue.withOpacity(.25),
                                border: Border.all(color: Colors.blue, width: 3)))),
                  ),
              ]),
            ),
          ),
        ),
        if (editP != null && editP!['mapId'] == m['id'])
          Positioned.fill(
            child: AnimatedBuilder(
              animation: tc,
              builder: (_, __) => editOverlay(
                toScr: (o) =>
                    MatrixUtils.transformPoint(tc.value, Offset(o.dx * w, o.dy * h)),
                fromScr: (s) {
                  final q = tc.toScene(s);
                  return Offset(_c01(q.dx / w), _c01(q.dy / h));
                },
                moveView: imageView,
                metric: metricOf(editP!),
              ),
            ),
          ),
        Positioned(
          left: 8,
          bottom: 8,
          child: Column(children: [
            measureFab(),
            const SizedBox(height: 6),
            FloatingActionButton.small(
                heroTag: 'zf',
                tooltip: 'توسيط الخريطة',
                onPressed: () => tc.value = fitM(w, h),
                child: const Icon(Icons.center_focus_strong)),
            const SizedBox(height: 6),
            FloatingActionButton.small(
                heroTag: 'zi',
                onPressed: () => zoom(1.4),
                child: const Icon(Icons.add)),
            const SizedBox(height: 6),
            FloatingActionButton.small(
                heroTag: 'zo',
                onPressed: () => zoom(1 / 1.4),
                child: const Icon(Icons.remove)),
          ]),
        ),
      ]);
    });
  }

  Color colOf(Map<String, dynamic> p) =>
      (byType ? typeColor(p['type']) : statusColors[p['status']]) ?? Colors.grey;

  /// مضلع الدار على نقاط الشاشة (الضغط داخل المضلع فقط) مع أطوال الأضلاع بالمتر
  Widget? polyBody(Map<String, dynamic> p, List<Offset> model, List<Offset> scr,
      double border, Metric? mt,
      {double k = 1}) {
    final ok = f.match(p);
    final isHl = p['id'] == hl;
    if (!ok && f.hideOthers && !isHl) return null;
    return GestureDetector(
      behavior: HitTestBehavior.deferToChild,
      onTap: busyTool ? null : () => details(p),
      child: Opacity(
        opacity: (ok || isHl) ? 1 : .12,
        child: CustomPaint(
          size: Size.infinite,
          painter: PolyPainter(scr, isHl ? Colors.yellow : colOf(p),
              isHl ? border * 2.5 : border,
              label: '${p['number']}',
              k: k,
              lens: mt == null ? null : edgeLengths(model, mt)),
        ),
      ),
    );
  }

  Widget shapeWidget(
      Map<String, dynamic> p, double w, double h, double sc, Metric? mt) {
    final model = shapePts(p);
    final scr = [for (final o in model) Offset(o.dx * w, o.dy * h)];
    final body = polyBody(p, model, scr, 2 / sc, mt, k: 1 / sc);
    return body == null ? const SizedBox.shrink() : Positioned.fill(child: body);
  }

  // ---------------- الصورة الجوية المباشرة
  Widget liveViewer(Map<String, dynamic> m) {
    final fk = '${m['id']}-$focusN';
    if (lmcFor != fk) {
      lmc = MapController();
      lmcFor = fk;
    }
    final mc = lmc!;
    final c0 = LatLng((m['lat'] as num).toDouble(), (m['lng'] as num).toDouble());
    final z0 = (m['zoom'] as num).toDouble();
    final fp = (focusP != null && focusP!['mapId'] == m['id']) ? focusP : null;
    var start = c0, startZ = z0;
    if (fp != null) {
      final c = centroid(shapePts(fp));
      start = LatLng(c.dy, c.dx);
      startZ = 19;
    }
    final ps = liveProps;
    final others = [
      for (final x in maps)
        if (x['kind'] == 'live' && x['id'] != m['id']) x
    ];
    void liveZoom(double dz) {
      final cam = mc.camera;
      mc.move(cam.center, math.max(3.0, math.min(21.0, cam.zoom + dz)));
    }

    return Stack(children: [
      FlutterMap(
        key: ValueKey(fk),
        mapController: mc,
        options: MapOptions(
          initialCenter: start,
          initialZoom: startZ,
          minZoom: 3,
          maxZoom: 21,
          interactionOptions: editP != null
              ? const InteractionOptions(flags: InteractiveFlag.none)
              : _liveInteraction,
          onTap: (tp, ll) {
            if (placing != null) {
              placeLive(ll);
            } else if (measuring) {
              setState(() => mPts.add(Offset(ll.longitude, ll.latitude)));
            } else if (draw && drawMode == 1) {
              setState(() => drawPts.add(Offset(ll.longitude, ll.latitude)));
            }
          },
        ),
        children: [
          ...baseLayers(layer),
          // مستطيلات ومضلعات الدور تتبع الخريطة عند التحريك والتكبير
          Builder(builder: (ctx) {
            final cam = MapCamera.of(ctx);
            Offset scr(Offset o) => cam.latLngToScreenOffset(LatLng(o.dy, o.dx));
            return Stack(children: [
              for (final p in ps)
                if (p['id'] != editP?['id']) liveShape(p, cam, p['mapId'] == m['id']),
              // أسماء المناطق الأخرى: اضغط للانتقال إليها
              for (final x in others) regionTag(x, cam),
              for (final x in DB.allPois)
                if (x['lat'] != null && x['id'] != placing?['id'])
                  poiMarker(
                      x,
                      cam.latLngToScreenOffset(LatLng(
                          (x['lat'] as num).toDouble(), (x['lng'] as num).toDouble())),
                      1,
                      cam.zoom >= 15),
              if (draw && drawMode == 1 && drawPts.isNotEmpty)
                Positioned.fill(
                    child: IgnorePointer(
                        child: CustomPaint(
                            painter: DraftPainter(
                                [for (final o in drawPts) scr(o)], 1)))),
              if (me != null) ...meDot(cam),
              if (mPts.isNotEmpty)
                Positioned.fill(
                    child: IgnorePointer(
                        child: CustomPaint(
                            painter: MeasurePainter(
                                [for (final o in mPts) scr(o)], measureSegs(m), 1)))),
            ]);
          }),
        ],
      ),
      if (editP != null && editP!['mapId'] == m['id'])
        Positioned.fill(
          child: StreamBuilder(
            stream: mc.mapEventStream,
            builder: (_, __) {
              final cam = mc.camera;
              return editOverlay(
                toScr: (o) => cam.latLngToScreenOffset(LatLng(o.dy, o.dx)),
                fromScr: (s) {
                  final ll = cam.screenOffsetToLatLng(s);
                  return Offset(ll.longitude, ll.latitude);
                },
                moveView: (f, d, r) => liveView(mc, f, d, r),
                metric: metricOf(editP!),
              );
            },
          ),
        ),
      if (draw && drawMode == 0)
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanStart: (d) => setState(() {
              a = d.localPosition;
              b = d.localPosition;
            }),
            onPanUpdate: (d) => setState(() => b = d.localPosition),
            onPanEnd: (_) => finishLive(m, mc),
          ),
        ),
      if (draw && drawMode == 0 && a != null && b != null)
        Positioned.fromRect(
          rect: Rect.fromPoints(a!, b!),
          child: IgnorePointer(
              child: Container(
                  decoration: BoxDecoration(
                      color: Colors.blue.withOpacity(.25),
                      border: Border.all(color: Colors.blue, width: 3)))),
        ),
      Positioned(
        left: 8,
        bottom: 8,
        child: Column(children: [
          Material(
              elevation: 3,
              shape: const CircleBorder(),
              child: layerMenu(layer, (v) => setState(() => layer = v))),
          const SizedBox(height: 6),
          measureFab(),
          const SizedBox(height: 6),
          GestureDetector(
            onLongPress: posSub == null ? null : stopGps,
            child: FloatingActionButton.small(
                heroTag: 'gps',
                tooltip: 'موقعي (اضغط مطولاً للإيقاف)',
                onPressed: () => gpsPressed(mc),
                child: (posSub != null && me == null)
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : Icon(posSub != null
                        ? Icons.my_location
                        : Icons.location_searching)),
          ),
          const SizedBox(height: 6),
          FloatingActionButton.small(
              heroTag: 'lc',
              tooltip: 'العودة للمنطقة',
              onPressed: () => mc.move(c0, z0),
              child: const Icon(Icons.center_focus_strong)),
          const SizedBox(height: 6),
          FloatingActionButton.small(
              heroTag: 'li',
              onPressed: () => liveZoom(1),
              child: const Icon(Icons.add)),
          const SizedBox(height: 6),
          FloatingActionButton.small(
              heroTag: 'lo',
              onPressed: () => liveZoom(-1),
              child: const Icon(Icons.remove)),
        ]),
      ),
    ]);
  }

  Widget regionTag(Map<String, dynamic> x, MapCamera cam) {
    final o = cam.latLngToScreenOffset(
        LatLng((x['lat'] as num).toDouble(), (x['lng'] as num).toDouble()));
    return Positioned(
      left: o.dx - 60,
      top: o.dy - 14,
      width: 120,
      child: GestureDetector(
        onTap: () => setState(() {
          mapId = x['id'] as String;
          resetTools();
        }),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
          decoration: BoxDecoration(
              color: Colors.black.withOpacity(.6),
              borderRadius: BorderRadius.circular(12)),
          child: Text('${x['name']}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white, fontSize: 12)),
        ),
      ),
    );
  }

  Widget liveShape(Map<String, dynamic> p, MapCamera cam, bool mine) {
    if (p['lat1'] == null) return const SizedBox.shrink();
    final model = shapePts(p);
    final scr = [
      for (final o in model) cam.latLngToScreenOffset(LatLng(o.dy, o.dx))
    ];
    final body = polyBody(p, model, scr, 2, Metric.live(centroid(model).dy));
    if (body == null) return const SizedBox.shrink();
    return Positioned.fill(child: mine ? body : Opacity(opacity: .75, child: body));
  }

  Map<String, dynamic> blankProp(String mapId) => <String, dynamic>{
        'id': newId(),
        'mapId': mapId,
        'x': 0.0,
        'y': 0.0,
        'w': 0.0,
        'h': 0.0,
        'number': '',
        'type': types[0],
        'doc': docs[0],
        'status': statuses[0],
        'price': '',
        'area': '',
        'owner': '',
        'phone': '',
        'notes': '',
        'photos': <Uint8List>[],
      };

  Future<void> finishLive(Map<String, dynamic> m, MapController mc) async {
    if (a == null || b == null) return;
    final pa = a!, pb = b!;
    setState(() => a = b = null);
    if ((pa.dx - pb.dx).abs() < 6 || (pa.dy - pb.dy).abs() < 6) return;
    final cam = mc.camera;
    final l1 = cam.screenOffsetToLatLng(pa), l2 = cam.screenOffsetToLatLng(pb);
    final p = blankProp(m['id'])
      ..['lat1'] = math.max(l1.latitude, l2.latitude)
      ..['lng1'] = math.min(l1.longitude, l2.longitude)
      ..['lat2'] = math.min(l1.latitude, l2.latitude)
      ..['lng2'] = math.max(l1.longitude, l2.longitude);
    await showEditor(context, p, true);
    setState(() => draw = false);
  }

  Future<void> finishDraw(Map<String, dynamic> m, double w, double h) async {
    if (a == null || b == null) return;
    final r = Rect.fromPoints(a!, b!).intersect(Rect.fromLTWH(0, 0, w, h));
    setState(() => a = b = null);
    if (r.width < 6 || r.height < 6) return;
    final p = blankProp(m['id'])
      ..['x'] = r.left / w
      ..['y'] = r.top / h
      ..['w'] = r.width / w
      ..['h'] = r.height / h;
    await showEditor(context, p, true);
    setState(() => draw = false);
  }

  Future<void> finishPoly(Map<String, dynamic> m) async {
    if (drawPts.length < 3) return;
    final p = blankProp(m['id']);
    setShape(p, List<Offset>.of(drawPts), false, m['kind'] == 'live');
    setState(() => drawPts = []);
    await showEditor(context, p, true);
    if (mounted) setState(() => draw = false);
  }
}

Future<bool> confirm(BuildContext c, String msg) async =>
    await showDialog<bool>(
        context: c,
        builder: (_) => AlertDialog(
              content: Text(msg),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(c, false),
                    child: const Text('إلغاء')),
                FilledButton(
                    onPressed: () => Navigator.pop(c, true),
                    child: const Text('نعم')),
              ],
            )) ??
    false;

/// موقعي الحالي مرة واحدة (يطلب الصلاحية عند الحاجة). null عند الفشل مع رسالة.
Future<Position?> getGpsPosition(BuildContext context) async {
  void msg(String t) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));
    }
  }

  try {
    if (!await Geolocator.isLocationServiceEnabled()) {
      msg('فعّل خدمة الموقع (GPS) في الجهاز');
      return null;
    }
    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) {
      perm = await Geolocator.requestPermission();
    }
    if (perm == LocationPermission.denied ||
        perm == LocationPermission.deniedForever) {
      msg('لم يتم السماح للتطبيق بالوصول إلى الموقع');
      return null;
    }
    return await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 20)));
  } catch (_) {
    msg('تعذر تحديد الموقع، تأكد من تشغيل GPS ثم أعد المحاولة');
    return null;
  }
}

/// مقياس الأمتار للدار: الصورة الجوية دائماً، وخريطة الصورة بعد معايرتها.
Metric? metricOf(Map<String, dynamic> p) {
  if (isLiveProp(p)) return Metric.live(centroid(shapePts(p)).dy);
  final r = DB.maps.get(p['mapId']);
  if (r == null) return null;
  final m = asMap(r);
  final mpp = numOf(m['mpp']);
  if (mpp == null || mpp <= 0) return null;
  return Metric.image((m['w'] as num).toDouble() * mpp, (m['h'] as num).toDouble() * mpp);
}

/// تأكيد يتطلب كتابة كلمة معينة (للحذف الخطير)
Future<bool> confirmTyped(BuildContext c, String msg, String word) async {
  final t = TextEditingController();
  return await showDialog<bool>(
          context: c,
          builder: (_) => StatefulBuilder(
                builder: (d, set) => AlertDialog(
                  content: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(msg),
                        const SizedBox(height: 12),
                        TextField(
                            controller: t,
                            autofocus: true,
                            onChanged: (_) => set(() {}),
                            decoration: InputDecoration(
                                labelText: 'اكتب «$word» للتأكيد')),
                      ]),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(d, false),
                        child: const Text('إلغاء')),
                    FilledButton(
                        onPressed: t.text.trim() == word.trim()
                            ? () => Navigator.pop(d, true)
                            : null,
                        child: const Text('حذف')),
                  ],
                ),
              )) ??
      false;
}

/// يعرض مؤشر انتظار أثناء عملية طويلة (مثل ضغط الصور)
Future<T> withBusy<T>(BuildContext c, String msg, Future<T> Function() job) async {
  showDialog(
      context: c,
      barrierDismissible: false,
      builder: (_) => PopScope(
            canPop: false,
            child: AlertDialog(
                content: Row(children: [
              const CircularProgressIndicator(),
              const SizedBox(width: 16),
              Expanded(child: Text(msg)),
            ])),
          ));
  try {
    return await job();
  } finally {
    if (c.mounted) Navigator.of(c).pop();
  }
}

/// مشاركة الدار (صور + تفاصيل) عبر واتساب أو غيره، بدون اسم المالك ورقمه.
Future<void> shareProp(
    BuildContext context, Map<String, dynamic> p, String region) async {
  final mt = metricOf(p);
  final area = areaOf(p, mt), ppm = perMeter(p, mt);
  final dims = dimsOf(shapePts(p), mt);
  String? loc;
  if (isLiveProp(p)) {
    final c = centroid(shapePts(p));
    loc = 'https://www.google.com/maps?q=${c.dy.toStringAsFixed(6)},${c.dx.toStringAsFixed(6)}';
  }
  final price = fmtPrice('${p['price'] ?? ''}');
  final notes = '${p['notes'] ?? ''}'.trim();
  final text = [
    'دار رقم ${p['number']}${region.isEmpty ? '' : ' - $region'}',
    'النوع: ${p['type']}',
    'السند: ${p['doc']}',
    'الحالة: ${p['status']}',
    if (price.isNotEmpty) 'السعر: $price',
    if (dims != null) 'الأبعاد: $dims',
    if (area != null) 'المساحة: ${fmtNum(area)} م²',
    if (ppm != null) 'سعر المتر: ${fmtNum(ppm)}',
    if (notes.isNotEmpty) 'المواصفات: $notes',
    if (loc != null) 'الموقع: $loc',
  ].join('\n');
  final photos = (p['photos'] as List? ?? []).cast<Uint8List>().take(6).toList();
  try {
    if (photos.isNotEmpty) {
      await Share.shareXFiles([
        for (var i = 0; i < photos.length; i++)
          XFile.fromData(photos[i],
              mimeType: photos[i].isNotEmpty && photos[i][0] == 0x89
                  ? 'image/png'
                  : 'image/jpeg',
              name: 'dar_${p['number']}_${i + 1}.${photos[i].isNotEmpty && photos[i][0] == 0x89 ? 'png' : 'jpg'}')
      ], text: text);
    } else {
      await Share.share(text);
    }
  } catch (_) {
    try {
      await Share.share(text);
    } catch (_) {
      await Clipboard.setData(ClipboardData(text: text));
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('تعذرت المشاركة، تم نسخ التفاصيل إلى الحافظة')));
      }
    }
  }
}

Future<void> showEditor(
    BuildContext c, Map<String, dynamic> p, bool isNew) async {
  await showModalBottomSheet(
      context: c,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => Directionality(
          textDirection: TextDirection.rtl, child: PropEditor(p, isNew)));
}

class PropEditor extends StatefulWidget {
  final Map<String, dynamic> p;
  final bool isNew;
  const PropEditor(this.p, this.isNew, {super.key});
  @override
  State<PropEditor> createState() => _PropEditorState();
}

class _PropEditorState extends State<PropEditor> {
  late Map<String, dynamic> p;
  late TextEditingController num, price, area, owner, phone, notes;
  late List<Uint8List> photos;

  @override
  void initState() {
    super.initState();
    p = Map.from(widget.p);
    num = TextEditingController(text: p['number']);
    price = TextEditingController(text: p['price']);
    area = TextEditingController(text: '${p['area'] ?? ''}');
    owner = TextEditingController(text: p['owner'] ?? '');
    phone = TextEditingController(text: p['phone']);
    notes = TextEditingController(text: p['notes']);
    photos = (p['photos'] as List? ?? []).cast<Uint8List>().toList();
  }

  Future<void> addPhotos() async {
    final r = await FilePicker.platform
        .pickFiles(type: FileType.image, allowMultiple: true, withData: true);
    if (r == null) return;
    final raw = [
      for (final f in r.files)
        if (f.bytes != null) f.bytes!
    ];
    if (raw.isEmpty || !mounted) return;
    // تصغير وضغط الصور قبل حفظها (أسرع مزامنة وأقل استهلاكاً للمساحة)
    final out = await withBusy(context, 'جارٍ تصغير الصور...',
        () => Future.wait([for (final b in raw) compressImage(b)]));
    if (!mounted) return;
    setState(() => photos.addAll(out));
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
          bottom: MediaQuery.of(context).viewInsets.bottom,
          left: 16,
          right: 16,
          top: 16),
      child: SingleChildScrollView(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(widget.isNew ? 'إضافة دار' : 'تعديل الدار',
              style: Theme.of(context).textTheme.titleLarge),
          TextField(
              controller: num,
              decoration: const InputDecoration(labelText: 'رقم الدار')),
          chips('النوع', types, p['type'], (v) => setState(() => p['type'] = v)),
          chips('السند', docs, p['doc'], (v) => setState(() => p['doc'] = v)),
          chips('الحالة', statuses, p['status'],
              (v) => setState(() => p['status'] = v)),
          TextField(
              controller: price,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'السعر')),
          TextField(
              controller: area,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                  labelText: 'المساحة (م²)',
                  helperText: autoArea(p, metricOf(p)) == null
                      ? 'اتركها فارغة إن لم تعرفها (تُحسب تلقائياً بعد معايرة الخريطة)'
                      : 'اتركها فارغة لتُحسب تلقائياً من الرسم (${fmtNum(autoArea(p, metricOf(p))!)} م²)')),
          TextField(
              controller: owner,
              decoration: const InputDecoration(labelText: 'اسم المالك')),
          TextField(
              controller: phone,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(labelText: 'رقم المالك')),
          TextField(
              controller: notes,
              maxLines: 3,
              decoration: const InputDecoration(labelText: 'المواصفات')),
          const SizedBox(height: 8),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (var i = 0; i < photos.length; i++)
              Stack(children: [
                Image.memory(photos[i], width: 80, height: 80, fit: BoxFit.cover),
                Positioned(
                    top: 0,
                    right: 0,
                    child: InkWell(
                        onTap: () => setState(() => photos.removeAt(i)),
                        child: const CircleAvatar(
                            radius: 10,
                            backgroundColor: Colors.red,
                            child: Icon(Icons.close, size: 12, color: Colors.white)))),
              ]),
            OutlinedButton.icon(
                onPressed: addPhotos,
                icon: const Icon(Icons.add_a_photo),
                label: const Text('صور')),
          ]),
          const SizedBox(height: 12),
          Row(children: [
            FilledButton(
                onPressed: () async {
                  p['number'] = num.text.trim();
                  p['price'] = price.text.trim();
                  p['area'] = area.text.trim();
                  p['owner'] = owner.text.trim();
                  p['phone'] = phone.text.trim();
                  p['notes'] = notes.text.trim();
                  p['photos'] = photos;
                  await DB.putProp(p);
                  if (mounted) Navigator.pop(context);
                },
                child: const Text('حفظ')),
            const SizedBox(width: 8),
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('إلغاء')),
          ]),
          const SizedBox(height: 16),
        ]),
      ),
    );
  }
}

// ---------------------------------------------------------------- Settings
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  void _r() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    Sync.changes.addListener(_r);
  }

  @override
  void dispose() {
    Sync.changes.removeListener(_r);
    super.dispose();
  }

  Future<String?> askName(String init) async {
    final t = TextEditingController(text: init);
    return showDialog<String>(
        context: context,
        builder: (c) => AlertDialog(
              title: const Text('اسم المنطقة'),
              content: TextField(controller: t, autofocus: true),
              actions: [
                FilledButton(
                    onPressed: () => Navigator.pop(c, t.text.trim()),
                    child: const Text('حفظ'))
              ],
            ));
  }

  Future<void> addMap() async {
    final kind = await showModalBottomSheet<String>(
        context: context,
        builder: (c) => SafeArea(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                ListTile(
                    leading: const Icon(Icons.image),
                    title: const Text('صورة خريطة من الجهاز'),
                    subtitle: const Text('ارفع صورة خريطة وحدد عليها'),
                    onTap: () => Navigator.pop(c, 'image')),
                ListTile(
                    leading: const Icon(Icons.satellite_alt),
                    title: const Text('صورة جوية مباشرة'),
                    subtitle: const Text(
                        'قمر صناعي: تحرك وكبّر وحدد عليه (يحتاج إنترنت)'),
                    onTap: () => Navigator.pop(c, 'live')),
              ]),
            ));
    if (kind == 'image') await addImageMap();
    if (kind == 'live') await addLiveMap();
  }

  Future<void> addImageMap() async {
    final r = await FilePicker.platform
        .pickFiles(type: FileType.image, withData: true);
    if (r == null || r.files.first.bytes == null) return;
    final name = await askName('');
    if (name == null || name.isEmpty || !mounted) return;
    final bytes = await withBusy(context, 'جارٍ تجهيز الصورة...',
        () => compressMapImage(r.files.first.bytes!));
    final img = await decodeImageFromList(bytes);
    final id = newId();
    await DB.putMap({
      'id': id,
      'name': name,
      'img': bytes,
      'w': img.width,
      'h': img.height,
    });
    setState(() {});
  }

  Future<void> addLiveMap() async {
    final r = await Navigator.push<Map<String, dynamic>>(
        context, MaterialPageRoute(builder: (_) => const LivePicker()));
    if (r == null || !mounted) return;
    final name = await askName('');
    if (name == null || name.isEmpty) return;
    await DB.putMap({
      'id': newId(),
      'name': name,
      'kind': 'live',
      'lat': r['lat'],
      'lng': r['lng'],
      'zoom': r['zoom'],
    });
    setState(() {});
  }

  Future<void> pickColor(String t) async {
    final cur = typeColor(t).toARGB32();
    final c = await showDialog<Color>(
        context: context,
        builder: (d) => AlertDialog(
              title: Text('لون $t'),
              content: Wrap(spacing: 10, runSpacing: 10, children: [
                for (final col in palette)
                  GestureDetector(
                    onTap: () => Navigator.pop(d, col),
                    child: CircleAvatar(
                      backgroundColor: col,
                      radius: 18,
                      child: col.toARGB32() == cur
                          ? const Icon(Icons.check, color: Colors.white)
                          : null,
                    ),
                  ),
              ]),
            ));
    if (c != null) {
      await DB.setColor(t, c.toARGB32());
      setState(() {});
    }
  }

  Future<void> recompressAll() async {
    if (!await confirm(context,
        'سيتم تصغير كل الصور والخرائط المحفوظة (حتى 1600 بكسل للدور) وإعادة رفعها. الملفات القديمة تبقى في Supabase Storage حتى تحذفها يدوياً. متابعة؟')) {
      return;
    }
    var saved = 0;
    await withBusy(context, 'جارٍ تصغير الصور...', () async {
      for (final p in DB.allProps) {
        final old = (p['photos'] as List? ?? []).cast<Uint8List>();
        if (old.isEmpty) continue;
        final neu = [for (final b in old) await compressImage(b)];
        var changed = false;
        for (var i = 0; i < old.length; i++) {
          if (neu[i].length < old[i].length) {
            changed = true;
            saved += old[i].length - neu[i].length;
          }
        }
        if (changed) {
          p['photos'] = neu;
          await DB.putProp(p);
        }
      }
      for (final m in DB.allMaps) {
        if (m['img'] == null) continue;
        final old = m['img'] as Uint8List;
        final neu = await compressMapImage(old);
        if (neu.length < old.length) {
          final im = await decodeImageFromList(neu);
          saved += old.length - neu.length;
          final oldW = (m['w'] as num).toDouble();
          final oldMpp = numOf(m['mpp']);
          if (oldMpp != null && oldMpp > 0) m['mpp'] = oldMpp * oldW / im.width;
          m['img'] = neu;
          m['w'] = im.width;
          m['h'] = im.height;
          await DB.putMap(m);
        }
      }
    });
    if (mounted) {
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              'تم توفير ${(saved / 1048576).toStringAsFixed(1)} ميغابايت')));
    }
  }

  Future<void> export() async {
    final data = {
      'maps': [
        for (final m in DB.allMaps)
          {...m, if (m['img'] != null) 'img': base64Encode(m['img'] as Uint8List)}
      ],
      'pois': DB.allPois,
      'props': [
        for (final p in DB.allProps)
          {
            ...p,
            'photos': [
              for (final x in (p['photos'] as List? ?? []).cast<Uint8List>())
                base64Encode(x)
            ]
          }
      ],
    };
    await FileSaver.instance.saveFile(
        name: 'نسخة_احتياطية_${DateTime.now().toString().substring(0, 10)}',
        bytes: Uint8List.fromList(utf8.encode(jsonEncode(data))),
        ext: 'json',
        mimeType: MimeType.json);
  }

  Future<void> import() async {
    final r = await FilePicker.platform.pickFiles(
        type: FileType.custom, allowedExtensions: ['json'], withData: true);
    if (r == null || r.files.first.bytes == null) return;
    try {
      final d = jsonDecode(utf8.decode(r.files.first.bytes!));
      for (final m in d['maps']) {
        final x = asMap(m);
        if (x['img'] is String) x['img'] = base64Decode(x['img'] as String);
        await DB.putMap(x);
      }
      for (final x in (d['pois'] as List? ?? [])) {
        await DB.putPoi(asMap(x));
      }
      for (final p in d['props']) {
        final x = asMap(p);
        x['photos'] = [
          for (final s in (x['photos'] as List)) base64Decode(s as String)
        ];
        await DB.putProp(x);
      }
      setState(() {});
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('تم الاستيراد')));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('ملف غير صالح')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final maps = DB.allMaps;
    final props = DB.allProps;
    String mapName(String id) =>
        maps.firstWhere((m) => m['id'] == id, orElse: () => {'name': '?'})['name'];
    return Scaffold(
      appBar: AppBar(title: const Text('الإعدادات')),
      body: ListView(children: [
        if (Sync.enabled) ...[
          ListTile(
              leading: const Icon(Icons.sync),
              title: const Text('مزامنة الآن'),
              subtitle: ValueListenableBuilder<String>(
                  valueListenable: Sync.status,
                  builder: (_, s, __) => Text(s == 'ok'
                      ? 'كل البيانات متزامنة'
                      : s == 'syncing'
                          ? 'جارٍ المزامنة...'
                          : 'فشلت المزامنة (${DB.dirty.length} تغيير بانتظار الإرسال)\n${Sync.error.value}')),
              onTap: Sync.kick),
          ListTile(
              leading: const Icon(Icons.logout),
              title: const Text('تسجيل الخروج'),
              onTap: () async {
                await Sync.signOut();
                if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
              }),
          const Divider(),
        ],
        const ListTile(title: Text('ألوان التظليل (حسب النوع)')),
        for (final t in types)
          ListTile(
            leading: CircleAvatar(backgroundColor: typeColor(t), radius: 14),
            title: Text(t),
            subtitle: const Text('يغيّر لون كل الدور من هذا النوع'),
            trailing: const Icon(Icons.palette),
            onTap: () => pickColor(t),
          ),
        const Divider(),
        const ListTile(title: Text('المناطق (الخرائط)')),
        for (final m in maps)
          ListTile(
            leading: Icon(m['kind'] == 'live' ? Icons.satellite_alt : Icons.map),
            title: Text(m['name']),
            subtitle: Text(
                '${props.where((p) => p['mapId'] == m['id']).length} دار'),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(
                  icon: const Icon(Icons.edit),
                  onPressed: () async {
                    final n = await askName(m['name']);
                    if (n != null && n.isNotEmpty) {
                      m['name'] = n;
                      await DB.putMap(m);
                      setState(() {});
                    }
                  }),
              IconButton(
                  icon: const Icon(Icons.delete),
                  onPressed: () async {
                    final n = props.where((p) => p['mapId'] == m['id']).length;
                    // حذف الخريطة لا يحذف الدور: تبقى محفوظة بكامل معلوماتها
                    if (await confirmCode(context,
                        'حذف خريطة «${m['name']}»؟\nالدور والأراضي ($n) تبقى محفوظة بمعلوماتها كاملة، ويمكن استرجاع الخريطة من المحذوفات.')) {
                      await DB.delMap(m['id']);
                      setState(() {});
                    }
                  }),
            ]),
          ),
        ListTile(
            leading: const Icon(Icons.add_photo_alternate),
            title: const Text('إضافة خريطة جديدة'),
            onTap: addMap),
        const Divider(),
        const ListTile(title: Text('الدور المسجلة')),
        for (final p in props)
          ListTile(
            title: Text('دار ${p['number']} - ${p['type']} (${p['status']})'),
            subtitle: Text('${mapName(p['mapId'])} • ${fmtPrice(p['price'])}'),
            onTap: () async {
              await showEditor(context, p, false);
              setState(() {});
            },
            trailing: IconButton(
                icon: const Icon(Icons.delete),
                onPressed: () async {
                  if (await confirm(
                      context, 'حذف هذا الدار؟ (يمكن استرجاعها من المحذوفات)')) {
                    await DB.delProp(p['id']);
                    setState(() {});
                  }
                }),
          ),
        const Divider(),
        ListTile(
            leading: const Icon(Icons.delete_sweep),
            title: const Text('المحذوفات والتعارضات'),
            subtitle: Text(
                '${DB.deletedMaps.length + DB.deletedProps.length} محذوف • ${DB.conflicts.length} تعارض'),
            onTap: () async {
              await Navigator.push(context,
                  MaterialPageRoute(builder: (_) => const TrashPage()));
              setState(() {});
            }),
        if (!kIsWeb)
          ListTile(
              leading: const Icon(Icons.map_outlined),
              title: const Text('الخرائط المخزنة للعمل بلا إنترنت'),
              subtitle: Text(
                  '${(CachedTileProvider.totalBytes / 1048576).toStringAsFixed(0)} ميغابايت • ${CachedTileProvider.count} مربع. تُحفظ تلقائياً ما تعرضه أثناء الاتصال. اضغط للمسح.'),
              onTap: () async {
                if (await confirm(context, 'مسح الخرائط المخزنة؟')) {
                  await CachedTileProvider.clear();
                  setState(() {});
                }
              }),
        ListTile(
            leading: const Icon(Icons.compress),
            title: const Text('تصغير الصور الموجودة'),
            subtitle: const Text('يضغط صور الدور والخرائط المحفوظة ويوفّر المساحة'),
            onTap: recompressAll),
        ListTile(
            leading: const Icon(Icons.download),
            title: const Text('تصدير نسخة احتياطية'),
            onTap: export),
        ListTile(
            leading: const Icon(Icons.upload),
            title: const Text('استيراد نسخة احتياطية'),
            onTap: import),
      ]),
    );
  }
}

// ---------------------------------------------------------------- اختيار منطقة الصورة الجوية
class LivePicker extends StatefulWidget {
  const LivePicker({super.key});
  @override
  State<LivePicker> createState() => _LivePickerState();
}

class _LivePickerState extends State<LivePicker> {
  final mc = MapController();
  int layer = savedLayer(1);

  /// ينقل الخريطة إلى موقعي الحالي
  Future<void> useGps() async {
    final pos = await getGpsPosition(context);
    if (pos == null || !mounted) return;
    mc.move(LatLng(pos.latitude, pos.longitude), 18);
  }

  Future<void> goCoords() async {
    final t = TextEditingController();
    final s = await showDialog<String>(
        context: context,
        builder: (c) => AlertDialog(
              title: const Text('الانتقال لإحداثيات'),
              content: TextField(
                  controller: t,
                  autofocus: true,
                  textDirection: TextDirection.ltr,
                  decoration: const InputDecoration(
                      hintText: '31.9961, 44.3148',
                      helperText: 'الصق الإحداثيات من خرائط جوجل')),
              actions: [
                TextButton.icon(
                    onPressed: () => Navigator.pop(c, '__gps__'),
                    icon: const Icon(Icons.my_location),
                    label: const Text('موقعي (GPS)')),
                FilledButton(
                    onPressed: () => Navigator.pop(c, t.text),
                    child: const Text('انتقال'))
              ],
            ));
    if (s == null) return;
    if (s == '__gps__') return useGps();
    final m = RegExp(r'(-?\d+(?:\.\d+)?)\s*[,،\s]\s*(-?\d+(?:\.\d+)?)')
        .firstMatch(s);
    if (m == null) return;
    final la = double.parse(m[1]!), ln = double.parse(m[2]!);
    if (la.abs() > 90 || ln.abs() > 180) return;
    mc.move(LatLng(la, ln), 17);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('حرّك الخريطة إلى المنطقة'),
          actions: [
            IconButton(
                tooltip: 'موقعي الحالي (GPS)',
                icon: const Icon(Icons.my_location),
                onPressed: useGps),
            IconButton(
                tooltip: 'إحداثيات',
                icon: const Icon(Icons.pin_drop),
                onPressed: goCoords),
            layerMenu(layer, (v) => setState(() => layer = v)),
          ],
        ),
        body: Stack(children: [
          FlutterMap(
            mapController: mc,
            options: const MapOptions(
              initialCenter: LatLng(33.2, 43.7),
              initialZoom: 6,
              minZoom: 3,
              maxZoom: 21,
              interactionOptions: _liveInteraction,
            ),
            children: baseLayers(layer),
          ),
          const IgnorePointer(
              child: Center(child: Icon(Icons.add, size: 36, color: Colors.red))),
          Positioned(
            left: 16,
            right: 16,
            bottom: 16,
            child: FilledButton.icon(
                onPressed: () {
                  final c = mc.camera;
                  Navigator.pop(context, {
                    'lat': c.center.latitude,
                    'lng': c.center.longitude,
                    'zoom': c.zoom,
                  });
                },
                icon: const Icon(Icons.check),
                label: const Text('اعتماد هذه المنطقة')),
          ),
        ]),
      );
}
