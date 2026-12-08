import 'dart:math' as math;
import 'package:flutter/material.dart';

/// شكل الدار: مستطيل (x,y,w,h أو lat1,lng1,lat2,lng2) أو مضلع حر (pts).
/// النقاط تُعاد كـ Offset: في خريطة الصورة (x,y) بنسبة 0..1،
/// وفي الصورة الجوية (خط الطول، خط العرض).
bool isLiveProp(Map<String, dynamic> p) => p['lat1'] != null;

List<Offset> shapePts(Map<String, dynamic> p) {
  final raw = p['pts'];
  if (raw is List && raw.length >= 3) {
    return [
      for (final e in raw) Offset((e[0] as num).toDouble(), (e[1] as num).toDouble())
    ];
  }
  if (isLiveProp(p)) {
    final la1 = (p['lat1'] as num).toDouble(), ln1 = (p['lng1'] as num).toDouble();
    final la2 = (p['lat2'] as num).toDouble(), ln2 = (p['lng2'] as num).toDouble();
    return [Offset(ln1, la1), Offset(ln2, la1), Offset(ln2, la2), Offset(ln1, la2)];
  }
  final x = (p['x'] as num).toDouble(), y = (p['y'] as num).toDouble();
  final w = (p['w'] as num).toDouble(), h = (p['h'] as num).toDouble();
  return [Offset(x, y), Offset(x + w, y), Offset(x + w, y + h), Offset(x, y + h)];
}

/// هل النقاط الأربع مستطيل موازٍ للمحاور بترتيبه القياسي؟
bool isAxisRect(List<Offset> p) {
  if (p.length != 4) return false;
  bool eq(double a, double b) => (a - b).abs() < 1e-10;
  return eq(p[0].dy, p[1].dy) &&
      eq(p[1].dx, p[2].dx) &&
      eq(p[2].dy, p[3].dy) &&
      eq(p[3].dx, p[0].dx);
}

/// يكتب الشكل في السجل. المستطيل يُحفظ بحقوله القديمة (متوافق مع النسخ السابقة)،
/// والمضلع يُحفظ بنقاطه مع مستطيل محيط به.
void setShape(Map<String, dynamic> p, List<Offset> pts, bool rect, bool live) {
  var minX = pts.first.dx, maxX = pts.first.dx;
  var minY = pts.first.dy, maxY = pts.first.dy;
  for (final o in pts) {
    minX = math.min(minX, o.dx);
    maxX = math.max(maxX, o.dx);
    minY = math.min(minY, o.dy);
    maxY = math.max(maxY, o.dy);
  }
  if (live) {
    p['lat1'] = maxY;
    p['lng1'] = minX;
    p['lat2'] = minY;
    p['lng2'] = maxX;
  } else {
    p['x'] = minX;
    p['y'] = minY;
    p['w'] = maxX - minX;
    p['h'] = maxY - minY;
  }
  if (rect) {
    p.remove('pts');
  } else {
    p['pts'] = [
      for (final o in pts) [o.dx, o.dy]
    ];
  }
}

Offset centroid(List<Offset> pts) {
  var x = 0.0, y = 0.0;
  for (final o in pts) {
    x += o.dx;
    y += o.dy;
  }
  return Offset(x / pts.length, y / pts.length);
}

String latinDigits(String s) {
  const ar = '٠١٢٣٤٥٦٧٨٩', fa = '۰۱۲۳۴۵۶۷۸۹';
  final b = StringBuffer();
  for (final c in s.runes) {
    final ch = String.fromCharCode(c);
    var i = ar.indexOf(ch);
    if (i < 0) i = fa.indexOf(ch);
    b.write(i >= 0 ? '$i' : ch);
  }
  return b.toString();
}

double? numOf(dynamic v) => double.tryParse(latinDigits('${v ?? ''}')
    .replaceAll('٫', '.')
    .replaceAll(',', '.')
    .replaceAll(RegExp(r'[^0-9.]'), ''));

/// تحويل إحداثيات الشكل إلى أمتار حقيقية.
/// - الصورة الجوية: من خط الطول/العرض مباشرة.
/// - خريطة الصورة: تحتاج مقياساً (متر لكل بكسل) تتم معايرته بكتابة طول خط معروف.
class Metric {
  final bool live;
  final double lat0, mw, mh; // mw/mh: الأمتار التي تغطيها كامل عرض/ارتفاع الصورة
  const Metric.live(this.lat0)
      : live = true,
        mw = 0,
        mh = 0;
  const Metric.image(this.mw, this.mh)
      : live = false,
        lat0 = 0;

  double get _kx => 111320.0 * math.cos(lat0 * math.pi / 180);
  static const _ky = 110574.0;

  Offset toM(Offset o) => live ? Offset(o.dx * _kx, o.dy * _ky) : Offset(o.dx * mw, o.dy * mh);
  Offset fromM(Offset m) => live ? Offset(m.dx / _kx, m.dy / _ky) : Offset(m.dx / mw, m.dy / mh);
  double dist(Offset a, Offset b) => (toM(a) - toM(b)).distance;
}

List<double> edgeLengths(List<Offset> pts, Metric m) => [
      for (var i = 0; i < pts.length; i++) m.dist(pts[i], pts[(i + 1) % pts.length])
    ];

double polyArea(List<Offset> pts, Metric m) {
  final q = [for (final e in pts) m.toM(e)];
  final o = q.first;
  var s = 0.0;
  for (var i = 0; i < q.length; i++) {
    final a = q[i] - o, b = q[(i + 1) % q.length] - o;
    s += a.dx * b.dy - b.dx * a.dy;
  }
  return s.abs() / 2;
}

/// المساحة بالمتر المربع محسوبة من الرسم (إن وُجد مقياس).
double? autoArea(Map<String, dynamic> p, [Metric? mt]) {
  final pts = shapePts(p);
  final m = mt ?? (isLiveProp(p) ? Metric.live(centroid(pts).dy) : null);
  return m == null ? null : polyArea(pts, m);
}

/// المساحة المدخلة يدوياً إن وجدت، وإلا المحسوبة تلقائياً.
double? areaOf(Map<String, dynamic> p, [Metric? mt]) {
  final m = numOf(p['area']);
  if (m != null && m > 0) return m;
  return autoArea(p, mt);
}

double? perMeter(Map<String, dynamic> p, [Metric? mt]) {
  final pr = numOf(p['price']), a = areaOf(p, mt);
  if (pr == null || pr <= 0 || a == null || a <= 0) return null;
  return pr / a;
}

String fmtNum(double v) => v
    .round()
    .toString()
    .replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (m) => ',');

/// طول بالمتر: 12.5 م أو 120 م
String fmtLen(double m) {
  var s = m >= 100 ? m.round().toString() : m.toStringAsFixed(1);
  if (s.endsWith('.0')) s = s.substring(0, s.length - 2);
  return '$s م';
}

/// الأبعاد: للشكل الرباعي «طول × عرض»، وللمضلع أطوال أضلاعه.
String? dimsOf(List<Offset> pts, Metric? m) {
  if (m == null) return null;
  final l = edgeLengths(pts, m);
  if (pts.length == 4) return '${fmtLen(l[0])} × ${fmtLen(l[1])}';
  return l.map(fmtLen).join(' • ');
}

// ---- مسافات وإسقاط على خط (بالبكسل)
double distToSeg(Offset p, Offset a, Offset b) => (p - projOnSeg(p, a, b)).distance;

Offset projOnSeg(Offset p, Offset a, Offset b) {
  final d = b - a;
  final l2 = d.dx * d.dx + d.dy * d.dy;
  if (l2 == 0) return a;
  final t = (((p.dx - a.dx) * d.dx + (p.dy - a.dy) * d.dy) / l2).clamp(0.0, 1.0);
  return a + d * t.toDouble();
}

// ---- إسقاط ويب ميركاتور (لتحريك وتكبير الخريطة الجوية يدوياً أثناء التعديل)
Offset mercPx(double lat, double lng, double z) {
  final s = 256 * math.pow(2, z).toDouble();
  final sl = math.max(-0.9999, math.min(0.9999, math.sin(lat * math.pi / 180)));
  return Offset((lng + 180) / 360 * s,
      (0.5 - math.log((1 + sl) / (1 - sl)) / (4 * math.pi)) * s);
}

({double lat, double lng}) mercLatLng(Offset p, double z) {
  final s = 256 * math.pow(2, z).toDouble();
  final n = math.pi - 2 * math.pi * p.dy / s;
  return (
    lat: 180 / math.pi * math.atan(0.5 * (math.exp(n) - math.exp(-n))),
    lng: p.dx / s * 360 - 180
  );
}

/// يرسم أطوال الأضلاع بجانب كل خط (مائلة مع الخط). تُخفى الأضلاع القصيرة على الشاشة.
void drawEdgeLabels(Canvas c, List<Offset> pts, List<double>? lens, double k,
    {double minLen = 55, Color bg = const Color(0xCC000000)}) {
  if (lens == null || pts.length < 3) return;
  final ctr = centroid(pts);
  for (var i = 0; i < pts.length; i++) {
    final a = pts[i], b = pts[(i + 1) % pts.length];
    final d = b - a;
    final len = d.distance;
    if (len < minLen * k || len == 0) continue;
    var ang = math.atan2(d.dy, d.dx);
    if (ang > math.pi / 2 || ang < -math.pi / 2) ang += math.pi;
    final mid = (a + b) / 2;
    var nrm = Offset(-d.dy, d.dx) / len;
    final away = mid - ctr;
    if (away.dx * nrm.dx + away.dy * nrm.dy < 0) nrm = -nrm;
    final pos = mid + nrm * (11 * k);
    final tp = TextPainter(
        text: TextSpan(
            text: fmtLen(lens[i]),
            style: TextStyle(
                color: Colors.white,
                fontSize: 11 * k,
                fontWeight: FontWeight.w600)),
        textDirection: TextDirection.ltr)
      ..layout();
    c.save();
    c.translate(pos.dx, pos.dy);
    c.rotate(ang);
    c.drawRRect(
        RRect.fromRectAndRadius(
            Rect.fromCenter(
                center: Offset.zero,
                width: tp.width + 8 * k,
                height: tp.height + 3 * k),
            Radius.circular(6 * k)),
        Paint()..color = bg);
    tp.paint(c, Offset(-tp.width / 2, -tp.height / 2));
    c.restore();
  }
}

/// يرسم مضلع الدار (تعبئة + حدود + رقم الدار + أطوال الأضلاع).
/// الضغط يُحتسب داخل المضلع فقط. k = معامل الحجم (1/التكبير في خريطة الصورة).
class PolyPainter extends CustomPainter {
  final List<Offset> pts;
  final Color color;
  final double border, k;
  final String? label;
  final List<double>? lens;
  PolyPainter(this.pts, this.color, this.border,
      {this.label, this.k = 1, this.lens});

  Path get _path => Path()..addPolygon(pts, true);

  @override
  void paint(Canvas c, Size s) {
    final path = _path;
    c.drawPath(path, Paint()..color = color.withOpacity(.35));
    c.drawPath(
        path,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = border);
    if (label != null && label!.isNotEmpty && pts.isNotEmpty) {
      final tp = TextPainter(
          text: TextSpan(
              text: label,
              style: TextStyle(
                  color: Colors.black,
                  fontSize: 14 * k,
                  fontWeight: FontWeight.bold)),
          textDirection: TextDirection.rtl)
        ..layout();
      tp.paint(c, centroid(pts) - Offset(tp.width / 2, tp.height / 2));
    }
    drawEdgeLabels(c, pts, lens, k);
  }

  @override
  bool? hitTest(Offset position) => _path.contains(position);

  @override
  bool shouldRepaint(covariant PolyPainter old) => true;
}

/// رسم وضع التعديل: المضلع + الأطوال + نقاط الرؤوس + مقبض التحريك في الوسط.
class EditPainter extends CustomPainter {
  final List<Offset> pts;
  final List<double>? lens;
  final int active; // رأس يُسحب الآن (-1 = المركز، -2 = لا شيء)
  EditPainter(this.pts, this.lens, this.active);

  @override
  void paint(Canvas c, Size s) {
    final path = Path()..addPolygon(pts, true);
    c.drawPath(path, Paint()..color = Colors.blue.withOpacity(.18));
    c.drawPath(
        path,
        Paint()
          ..color = Colors.blue
          ..style = PaintingStyle.stroke
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = 3);
    drawEdgeLabels(c, pts, lens, 1, minLen: 34, bg: const Color(0xE60D47A1));
    for (var i = 0; i < pts.length; i++) {
      final on = active == i;
      c.drawCircle(pts[i], on ? 15 : 11, Paint()..color = Colors.white);
      c.drawCircle(
          pts[i],
          on ? 15 : 11,
          Paint()
            ..color = on ? Colors.deepOrange : Colors.blue
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3.5);
    }
    final m = centroid(pts);
    c.drawCircle(m, active == -1 ? 20 : 17, Paint()..color = Colors.deepOrange);
    final ic = Icons.open_with;
    final tp = TextPainter(
        text: TextSpan(
            text: String.fromCharCode(ic.codePoint),
            style: TextStyle(
                fontFamily: ic.fontFamily,
                package: ic.fontPackage,
                fontSize: 22,
                color: Colors.white)),
        textDirection: TextDirection.ltr)
      ..layout();
    tp.paint(c, m - Offset(tp.width / 2, tp.height / 2));
  }

  @override
  bool shouldRepaint(covariant EditPainter old) => true;
}

/// مسودة المضلع أثناء الرسم (خط مفتوح ونقاط).
class DraftPainter extends CustomPainter {
  final List<Offset> pts;
  final double k;
  DraftPainter(this.pts, this.k);

  @override
  void paint(Canvas c, Size s) {
    if (pts.isEmpty) return;
    if (pts.length >= 3) {
      c.drawPath(Path()..addPolygon(pts, true),
          Paint()..color = Colors.blue.withOpacity(.2));
    }
    c.drawPath(
        Path()..addPolygon(pts, false),
        Paint()
          ..color = Colors.blue
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3 * k
          ..strokeJoin = StrokeJoin.round);
    for (final o in pts) {
      c.drawCircle(o, 6 * k, Paint()..color = Colors.white);
      c.drawCircle(
          o,
          6 * k,
          Paint()
            ..color = Colors.blue
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2 * k);
    }
  }

  @override
  bool shouldRepaint(covariant DraftPainter old) => true;
}
