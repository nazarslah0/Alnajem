import 'dart:math' as math;
import 'package:flutter/material.dart';

/// شكل الدار: مستطيل (x,y,w,h أو lat1,lng1,lat2,lng2) أو مضلع (pts).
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

double? numOf(dynamic v) => double.tryParse(
    latinDigits('${v ?? ''}').replaceAll(RegExp(r'[^0-9.]'), ''));

/// المساحة بالمتر المربع محسوبة من الإحداثيات (للصورة الجوية فقط).
double? autoArea(Map<String, dynamic> p) {
  if (!isLiveProp(p)) return null;
  final pts = shapePts(p);
  final o = pts.first;
  final lat0 = pts.map((e) => e.dy).reduce((a, b) => a + b) / pts.length;
  final kx = 111320.0 * math.cos(lat0 * math.pi / 180), ky = 110574.0;
  final q = [for (final e in pts) Offset((e.dx - o.dx) * kx, (e.dy - o.dy) * ky)];
  var s = 0.0;
  for (var i = 0; i < q.length; i++) {
    final a = q[i], b = q[(i + 1) % q.length];
    s += a.dx * b.dy - b.dx * a.dy;
  }
  return s.abs() / 2;
}

/// المساحة المدخلة يدوياً إن وجدت، وإلا المحسوبة تلقائياً.
double? areaOf(Map<String, dynamic> p) {
  final m = numOf(p['area']);
  if (m != null && m > 0) return m;
  return autoArea(p);
}

double? perMeter(Map<String, dynamic> p) {
  final pr = numOf(p['price']), a = areaOf(p);
  if (pr == null || pr <= 0 || a == null || a <= 0) return null;
  return pr / a;
}

String fmtNum(double v) => v
    .round()
    .toString()
    .replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (m) => ',');

/// يرسم مضلع الدار (تعبئة + حدود + رقم الدار). الضغط يُحتسب داخل المضلع فقط.
class PolyPainter extends CustomPainter {
  final List<Offset> pts;
  final Color color;
  final double border, fontSize;
  final String? label;
  PolyPainter(this.pts, this.color, this.border,
      {this.label, this.fontSize = 14});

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
                  fontSize: fontSize,
                  fontWeight: FontWeight.bold)),
          textDirection: TextDirection.rtl)
        ..layout();
      tp.paint(c, centroid(pts) - Offset(tp.width / 2, tp.height / 2));
    }
  }

  @override
  bool? hitTest(Offset position) => _path.contains(position);

  @override
  bool shouldRepaint(covariant PolyPainter old) => true;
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
