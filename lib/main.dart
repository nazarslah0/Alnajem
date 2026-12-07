import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:file_saver/file_saver.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' show LatLng;
import 'package:supabase_flutter/supabase_flutter.dart' show AuthException;
import 'db.dart';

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
            urlTemplate: _osm, userAgentPackageName: _pkg, maxNativeZoom: 19)
      else if (layer >= 3)
        _google(const {3: 's', 4: 'y', 5: 'm', 6: 'p'}[layer]!)
      else ...[
        TileLayer(
            urlTemplate: _esriImagery,
            userAgentPackageName: _pkg,
            maxNativeZoom: 19),
        if (layer == 1)
          TileLayer(
              urlTemplate: _esriLabels,
              userAgentPackageName: _pkg,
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
    super.dispose();
  }

  String? mapId, fitFor;
  double? fitW;

  /// يضبط الخريطة كاملة في وسط الشاشة
  Matrix4 fitM(double w, double h) {
    final s = math.min(vp.width / w, vp.height / h);
    return Matrix4.identity()
      ..translate((vp.width - w * s) / 2, (vp.height - h * s) / 2)
      ..scale(s);
  }
  bool draw = false, byType = true;
  MapController? lmc;
  String? lmcFor;
  int layer = savedLayer(0);
  final f = Filt();
  final tc = TransformationController();
  Size vp = Size.zero;
  Offset? a, b;

  List<Map<String, dynamic>> get maps => DB.allMaps;
  Map<String, dynamic>? get cur {
    final l = maps;
    if (l.isEmpty) return null;
    return l.firstWhere((e) => e['id'] == mapId, orElse: () => l.first);
  }

  List<Map<String, dynamic>> get props => DB.allProps
      .where((p) => p['mapId'] == cur?['id'])
      .toList();

  /// في الخريطة الحية تظهر دور كل المناطق الحية معاً، لأن كل دار محفوظة بإحداثياتها.
  List<Map<String, dynamic>> get liveProps {
    final liveIds = {
      for (final x in maps)
        if (x['kind'] == 'live') x['id']
    };
    return DB.allProps
        .where((p) => liveIds.contains(p['mapId']) && p['lat1'] != null)
        .toList();
  }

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
                        Navigator.pop(c);
                      },
                      child: const Text('تطبيق')),
                ],
              ),
            ));
    setState(() {});
  }

  String mapNameOf(String id) => maps.firstWhere((m) => m['id'] == id,
      orElse: () => {'name': ''})['name'] as String;

  void details(Map<String, dynamic> p) {
    final photos = (p['photos'] as List? ?? []).cast<Uint8List>();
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
                      Row(children: [
                        FilledButton.icon(
                            onPressed: () {
                              Navigator.pop(c);
                              showEditor(context, p, false)
                                  .then((_) => setState(() {}));
                            },
                            icon: const Icon(Icons.edit),
                            label: const Text('تعديل')),
                        const SizedBox(width: 8),
                        OutlinedButton.icon(
                            onPressed: () async {
                              Navigator.pop(c);
                              if (await confirm(context, 'حذف هذا الدار؟')) {
                                await DB.delProp(p['id']);
                                setState(() {});
                              }
                            },
                            icon: const Icon(Icons.delete),
                            label: const Text('حذف')),
                      ]),
                    ]),
              ),
            ));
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
                  a = b = null;
                }),
              ),
        actions: [
          IconButton(
              tooltip: 'رسم دار جديد',
              isSelected: draw,
              icon: const Icon(Icons.add_box_outlined),
              selectedIcon: const Icon(Icons.add_box),
              onPressed: m == null ? null : () => setState(() => draw = !draw)),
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
                    padding: const EdgeInsets.all(6),
                    child: const Text(
                        'وضع الرسم: اسحب على الخريطة لرسم الدار (التحريك معطل)')),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(children: [
                  for (final e in (byType ? typeColors : statusColors).entries) ...[
                    Icon(Icons.square, color: byType ? typeColor(e.key) : e.value, size: 14),
                    Text(' ${e.key}   '),
                  ],
                  const Spacer(),
                  TextButton(
                      onPressed: () => setState(() => byType = !byType),
                      child: Text(byType ? 'التلوين: النوع' : 'التلوين: الحالة')),
                ]),
              ),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(children: [
                  for (final t in [null, ...types])
                    Padding(
                      padding: const EdgeInsets.only(left: 6),
                      child: ChoiceChip(
                          label: Text(t == null ? 'الكل' : '$t فقط'),
                          selected: f.type == t,
                          onSelected: (_) => setState(() => f.type = t)),
                    ),
                  const SizedBox(width: 6),
                  FilterChip(
                      label: const Text('إخفاء الباقي'),
                      selected: f.hideOthers,
                      onSelected: (v) => setState(() => f.hideOthers = v)),
                ]),
              ),
              Expanded(child: viewer(m)),
            ]),
    );
  }

  Widget viewer(Map<String, dynamic> m) {
    if (m['kind'] == 'live') return liveViewer(m);
    final w = (m['w'] as num).toDouble(), h = (m['h'] as num).toDouble();
    final ps = props;
    return LayoutBuilder(builder: (c, box) {
      vp = Size(box.maxWidth, box.maxHeight);
      if (fitFor != m['id'] || fitW != vp.width) {
        fitFor = m['id'];
        fitW = vp.width;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          tc.value = fitM(w, h);
        });
      }
      return Stack(children: [
        ClipRect(
          child: InteractiveViewer(
            transformationController: tc,
            constrained: false,
            minScale: 0.02,
            maxScale: 12,
            boundaryMargin: const EdgeInsets.all(3000),
            panEnabled: !draw,
            scaleEnabled: !draw,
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
                      for (final p in ps) rect(p, w, h, sc),
                    ]);
                  },
                ),
                if (draw)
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
        Positioned(
          left: 8,
          bottom: 8,
          child: Column(children: [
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

  /// صندوق الدار الملوّن (مشترك بين الخريطة الصورة والصورة الجوية)
  Widget? propBody(Map<String, dynamic> p, double border) {
    final ok = f.match(p);
    if (!ok && f.hideOthers) return null;
    final col = (byType ? typeColor(p['type']) : statusColors[p['status']]) ??
        Colors.grey;
    return GestureDetector(
      onTap: draw ? null : () => details(p),
      child: Opacity(
        opacity: ok ? 1 : .12,
        child: Container(
          decoration: BoxDecoration(
              color: col.withOpacity(.35),
              border: Border.all(color: col, width: border)),
          alignment: Alignment.center,
          child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text('${p['number']}',
                  style: const TextStyle(fontWeight: FontWeight.bold))),
        ),
      ),
    );
  }

  Widget rect(Map<String, dynamic> p, double w, double h, double sc) {
    final body = propBody(p, 2 / sc);
    if (body == null) return const SizedBox.shrink();
    return Positioned(
      left: (p['x'] as num) * w,
      top: (p['y'] as num) * h,
      width: (p['w'] as num) * w,
      height: (p['h'] as num) * h,
      child: body,
    );
  }

  // ---------------- الصورة الجوية المباشرة
  Widget liveViewer(Map<String, dynamic> m) {
    if (lmcFor != m['id']) {
      lmc = MapController();
      lmcFor = m['id'];
    }
    final mc = lmc!;
    final c0 = LatLng((m['lat'] as num).toDouble(), (m['lng'] as num).toDouble());
    final z0 = (m['zoom'] as num).toDouble();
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
        key: ValueKey(m['id']),
        mapController: mc,
        options: MapOptions(
          initialCenter: c0,
          initialZoom: z0,
          minZoom: 3,
          maxZoom: 21,
          interactionOptions: _liveInteraction,
        ),
        children: [
          ...baseLayers(layer),
          // مستطيلات الدور تتبع الخريطة عند التحريك والتكبير
          Builder(builder: (ctx) {
            final cam = MapCamera.of(ctx);
            return Stack(children: [
              for (final p in ps) liveRect(p, cam, p['mapId'] == m['id']),
              // أسماء المناطق الأخرى: اضغط للانتقال إليها
              for (final x in others) regionTag(x, cam),
            ]);
          }),
        ],
      ),
      if (draw)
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
      if (draw && a != null && b != null)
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
          a = b = null;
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

  Widget liveRect(Map<String, dynamic> p, MapCamera cam, bool mine) {
    if (p['lat1'] == null) return const SizedBox.shrink();
    final body = propBody(p, 2);
    if (body == null) return const SizedBox.shrink();
    final o1 = cam.latLngToScreenOffset(LatLng(
        (p['lat1'] as num).toDouble(), (p['lng1'] as num).toDouble()));
    final o2 = cam.latLngToScreenOffset(LatLng(
        (p['lat2'] as num).toDouble(), (p['lng2'] as num).toDouble()));
    return Positioned.fromRect(
        rect: Rect.fromPoints(o1, o2),
        child: mine ? body : Opacity(opacity: .75, child: body));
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
  late TextEditingController num, price, owner, phone, notes;
  late List<Uint8List> photos;

  @override
  void initState() {
    super.initState();
    p = Map.from(widget.p);
    num = TextEditingController(text: p['number']);
    price = TextEditingController(text: p['price']);
    owner = TextEditingController(text: p['owner'] ?? '');
    phone = TextEditingController(text: p['phone']);
    notes = TextEditingController(text: p['notes']);
    photos = (p['photos'] as List? ?? []).cast<Uint8List>().toList();
  }

  Future<void> addPhotos() async {
    final r = await FilePicker.platform
        .pickFiles(type: FileType.image, allowMultiple: true, withData: true);
    if (r == null) return;
    setState(() {
      for (final f in r.files) {
        if (f.bytes != null) photos.add(f.bytes!);
      }
    });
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
    final bytes = r.files.first.bytes!;
    final name = await askName('');
    if (name == null || name.isEmpty) return;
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

  Future<void> export() async {
    final data = {
      'maps': [
        for (final m in DB.allMaps)
          {...m, if (m['img'] != null) 'img': base64Encode(m['img'] as Uint8List)}
      ],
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
                    if (await confirm(
                        context, 'حذف المنطقة وكل دورها؟')) {
                      for (final p in props.where((p) => p['mapId'] == m['id'])) {
                        await DB.delProp(p['id']);
                      }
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
                  if (await confirm(context, 'حذف هذا الدار؟')) {
                    await DB.delProp(p['id']);
                    setState(() {});
                  }
                }),
          ),
        const Divider(),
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
                FilledButton(
                    onPressed: () => Navigator.pop(c, t.text),
                    child: const Text('انتقال'))
              ],
            ));
    if (s == null) return;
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
