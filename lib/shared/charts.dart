import 'dart:math' as math;
import 'package:flutter/material.dart';

// Anneau de progression (design 1 — objectifs)
class RingPainter extends CustomPainter {
  final double value;
  final Color color, track;
  RingPainter(this.value, this.color, this.track);
  @override
  void paint(Canvas c, Size s) {
    final r = Rect.fromLTWH(6, 6, s.width - 12, s.height - 12);
    final base = Paint()..style = PaintingStyle.stroke..strokeWidth = 10..strokeCap = StrokeCap.round..color = track;
    c.drawArc(r, 0, math.pi * 2, false, base);
    base.color = color;
    c.drawArc(r, -math.pi / 2, math.pi * 2 * value.clamp(0, 1), false, base);
  }
  @override
  bool shouldRepaint(covariant RingPainter o) => o.value != value || o.color != color;
}

class Ring extends StatelessWidget {
  final double value;
  final Color color, track;
  final double size;
  final Widget? child;
  const Ring(this.value, this.color, this.track, {super.key, this.size = 96, this.child});
  @override
  Widget build(BuildContext context) => SizedBox(width: size, height: size, child: CustomPaint(painter: RingPainter(value, color, track), child: Center(child: child)));
}

// Donut (design 6 — répartition des dépenses)
class DonutPainter extends CustomPainter {
  final List<double> values;
  final List<Color> colors;
  DonutPainter(this.values, this.colors);
  @override
  void paint(Canvas c, Size s) {
    final total = values.fold<double>(0, (a, b) => a + b);
    final r = Rect.fromLTWH(10, 10, s.width - 20, s.height - 20);
    final p = Paint()..style = PaintingStyle.stroke..strokeWidth = 22;
    if (total <= 0) { p.color = Colors.grey.withAlpha(60); c.drawArc(r, 0, math.pi * 2, false, p); return; }
    var start = -math.pi / 2;
    for (var i = 0; i < values.length; i++) {
      final sweep = values[i] / total * math.pi * 2;
      p.color = colors[i % colors.length];
      c.drawArc(r, start, math.max(sweep - 0.04, 0.01), false, p);
      start += sweep;
    }
  }
  @override
  bool shouldRepaint(covariant DonutPainter o) => o.values != values;
}

// Courbe (designs 2 et 6)
class LinePainter extends CustomPainter {
  final List<double> v;
  final Color color;
  LinePainter(this.v, this.color);
  @override
  void paint(Canvas c, Size s) {
    if (v.length < 2) return;
    final mx = v.reduce(math.max), mn = v.reduce(math.min);
    final range = (mx - mn) == 0 ? 1 : (mx - mn);
    Offset pt(int i) => Offset(s.width * i / (v.length - 1), s.height - 8 - (s.height - 16) * ((v[i] - mn) / range));
    final path = Path()..moveTo(pt(0).dx, pt(0).dy);
    for (var i = 1; i < v.length; i++) {
      final a = pt(i - 1), b = pt(i);
      path.cubicTo((a.dx + b.dx) / 2, a.dy, (a.dx + b.dx) / 2, b.dy, b.dx, b.dy);
    }
    final fill = Path.from(path)..lineTo(s.width, s.height)..lineTo(0, s.height)..close();
    c.drawPath(fill, Paint()..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [color.withAlpha(90), color.withAlpha(0)]).createShader(Offset.zero & s));
    c.drawPath(path, Paint()..style = PaintingStyle.stroke..strokeWidth = 3..strokeCap = StrokeCap.round..color = color);
    c.drawCircle(pt(v.length - 1), 5, Paint()..color = color);
  }
  @override
  bool shouldRepaint(covariant LinePainter o) => o.v != v;
}

class LineChartK extends StatelessWidget {
  final List<double> values;
  final Color color;
  final double height;
  const LineChartK(this.values, this.color, {super.key, this.height = 140});
  @override
  Widget build(BuildContext context) => SizedBox(height: height, width: double.infinity, child: CustomPaint(painter: LinePainter(values, color)));
}

// Barres revenus / dépenses (designs 2 et 3)
class BarsK extends StatelessWidget {
  final List<double> a, b;
  final Color ca, cb;
  final double height;
  const BarsK(this.a, this.b, this.ca, this.cb, {super.key, this.height = 130});
  @override
  Widget build(BuildContext context) {
    final mx = [...a, ...b, 1.0].reduce(math.max);
    return SizedBox(
      height: height,
      child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        for (var i = 0; i < a.length; i++)
          Expanded(
            child: Row(crossAxisAlignment: CrossAxisAlignment.end, mainAxisAlignment: MainAxisAlignment.center, children: [
              Container(width: 6, height: math.max(3, height * a[i] / mx), decoration: BoxDecoration(color: ca, borderRadius: BorderRadius.circular(4))),
              const SizedBox(width: 2),
              Container(width: 6, height: math.max(3, height * b[i] / mx), decoration: BoxDecoration(color: cb, borderRadius: BorderRadius.circular(4))),
            ]),
          ),
      ]),
    );
  }
}

class DonutK extends StatelessWidget {
  final List<double> values;
  final List<Color> colors;
  final double size;
  final Widget? center;
  const DonutK(this.values, this.colors, {super.key, this.size = 150, this.center});
  @override
  Widget build(BuildContext context) => SizedBox(width: size, height: size, child: CustomPaint(painter: DonutPainter(values, colors), child: Center(child: center)));
}
