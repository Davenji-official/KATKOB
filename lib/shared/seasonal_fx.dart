import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/api.dart' show n, s;
import '../core/providers.dart';
import 'ambient_music.dart';

// =====================================================================================================
//  AMBIANCES ANIMÉES — tout est dessiné en vectoriel (aucune image, aucune police d'emojis à télécharger).
//  Couches: guirlandes lumineuses sur les 4 bords, décor suspendu en haut, particules qui tombent,
//  scènes dans les coins, et un passage spécial toutes les 5 minutes (Père Noël, sorcière, cupidon, lapin...).
// =====================================================================================================

/// Animations activées par l'utilisateur (mémorisé sur l'appareil).
final fxEnabledProvider = StateProvider<bool>((ref) => ref.read(prefsProvider).getBool('fx_enabled') ?? true);

/// Incrémenté par l'admin (bouton « Voir le passage maintenant ») pour lancer le passage spécial tout de suite.
final fxPreviewProvider = StateProvider<int>((ref) => 0);

const _snowy = {'noel', 'hiver'};
const _flyDur = <String, double>{'noel': 16.0, 'halloween': 13.0, 'saint_valentin': 13.0, 'paques': 15.0};
const _flyFirst = 12.0;     // premier passage 12 s après l'ouverture
const _flyEvery = 300.0;    // puis toutes les 5 minutes

// Deux pinceaux réutilisés (aucune allocation à chaque image = animation plus fluide). Chaque appel modifie puis renvoie
// le même objet: ne jamais garder le résultat d'un appel pendant qu'un autre appel est fait.
final Paint _fp = Paint()..style = PaintingStyle.fill;
final Paint _sp = Paint()..style = PaintingStyle.stroke..strokeCap = StrokeCap.round;
Paint _fill(Color c) { _fp.color = c; return _fp; }
Paint _stroke(Color c, double w) { _sp.color = c; _sp.strokeWidth = w; return _sp; }

/// Hauteur occupée par la barre de navigation du bas quand elle est visible (0 = aucune). Les décors ne la recouvrent jamais.
final navReserveProvider = StateProvider<double>((ref) => 0);

final Map<String, TextPainter> _tpCache = {};
TextPainter _tp(String text, double size, Color color) {
  final key = '$text|$size|${color.value}';
  return _tpCache.putIfAbsent(key, () => TextPainter(text: TextSpan(text: text, style: TextStyle(color: color, fontSize: size, fontWeight: FontWeight.w900)), textDirection: TextDirection.ltr)..layout());
}

// ------------------------------------------------------------------ formes de base
void _heart(Canvas c, Offset o, double s, Color col) {
  final p = Path()
    ..moveTo(o.dx, o.dy + s * 0.35)
    ..cubicTo(o.dx - s * 0.6, o.dy - s * 0.05, o.dx - s * 0.5, o.dy - s * 0.55, o.dx, o.dy - s * 0.2)
    ..cubicTo(o.dx + s * 0.5, o.dy - s * 0.55, o.dx + s * 0.6, o.dy - s * 0.05, o.dx, o.dy + s * 0.35)
    ..close();
  c.drawPath(p, _fill(col));
}

void _star(Canvas c, Offset o, double r, Color col, [double rot = 0]) {
  final p = Path();
  for (var i = 0; i < 10; i++) {
    final a = rot - math.pi / 2 + i * math.pi / 5;
    final rr = i.isEven ? r : r * 0.45;
    final x = o.dx + math.cos(a) * rr, y = o.dy + math.sin(a) * rr;
    if (i == 0) { p.moveTo(x, y); } else { p.lineTo(x, y); }
  }
  p.close();
  c.drawPath(p, _fill(col));
}

void _flake(Canvas c, Offset o, double r, Color col, double rot) {
  final pt = _stroke(col, math.max(1.0, r * 0.12));
  c.save();
  c.translate(o.dx, o.dy);
  c.rotate(rot);
  for (var i = 0; i < 6; i++) {
    c.rotate(math.pi / 3);
    c.drawLine(Offset.zero, Offset(0, -r), pt);
    c.drawLine(Offset(0, -r * 0.55), Offset(-r * 0.22, -r * 0.8), pt);
    c.drawLine(Offset(0, -r * 0.55), Offset(r * 0.22, -r * 0.8), pt);
  }
  c.restore();
}

void _bulb(Canvas c, Offset o, Color col, double a, [bool glow = true]) {
  final aa = a.clamp(0.0, 1.0);
  if (glow) { c.drawCircle(o, 7, _fill(col.withOpacity(0.22 * aa))); }
  c.drawCircle(o, 3.4, _fill(col.withOpacity(0.5 + 0.5 * aa)));
  c.drawCircle(o.translate(-1, -1), 1.1, _fill(Colors.white.withOpacity(0.7 * aa)));
}

void _leaf(Canvas c, Offset o, double s, Color col, double rot) {
  c.save();
  c.translate(o.dx, o.dy);
  c.rotate(rot);
  final p = Path()
    ..moveTo(0, -s)
    ..quadraticBezierTo(s * 0.95, -s * 0.2, 0, s)
    ..quadraticBezierTo(-s * 0.95, -s * 0.2, 0, -s);
  c.drawPath(p, _fill(col));
  c.drawLine(Offset(0, -s * 0.9), Offset(0, s * 0.9), _stroke(Colors.black.withOpacity(0.25), 1));
  c.restore();
}

void _petal(Canvas c, Offset o, double s, Color col, double rot) {
  c.save();
  c.translate(o.dx, o.dy);
  c.rotate(rot);
  c.drawOval(Rect.fromCenter(center: Offset.zero, width: s * 0.62, height: s), _fill(col));
  c.restore();
}

void _egg(Canvas c, Offset o, double s, Color col, Color stripe) {
  final r = Rect.fromCenter(center: o, width: s * 0.78, height: s);
  c.drawOval(r, _fill(col));
  c.save();
  c.clipPath(Path()..addOval(r));
  final zig = Path()..moveTo(o.dx - s * 0.4, o.dy);
  for (var i = 0; i < 6; i++) { zig.lineTo(o.dx - s * 0.4 + (i + 1) * s * 0.8 / 6, o.dy + (i.isEven ? -s * 0.12 : s * 0.12)); }
  c.drawPath(zig, _stroke(stripe, math.max(1.5, s * 0.1)));
  c.drawCircle(o.translate(-s * 0.15, -s * 0.28), s * 0.06, _fill(stripe));
  c.drawCircle(o.translate(s * 0.15, s * 0.28), s * 0.06, _fill(stripe));
  c.restore();
}

void _gift(Canvas c, Offset base, double s, Color col, Color rib) {
  final r = Rect.fromLTWH(base.dx - s / 2, base.dy - s, s, s);
  c.drawRRect(RRect.fromRectAndRadius(r, Radius.circular(s * 0.08)), _fill(col));
  c.drawRect(Rect.fromLTWH(base.dx - s * 0.08, base.dy - s, s * 0.16, s), _fill(rib));
  c.drawRect(Rect.fromLTWH(base.dx - s / 2, base.dy - s * 0.58, s, s * 0.16), _fill(rib));
  c.drawOval(Rect.fromCenter(center: Offset(base.dx - s * 0.17, base.dy - s * 1.08), width: s * 0.34, height: s * 0.22), _stroke(rib, s * 0.07));
  c.drawOval(Rect.fromCenter(center: Offset(base.dx + s * 0.17, base.dy - s * 1.08), width: s * 0.34, height: s * 0.22), _stroke(rib, s * 0.07));
}

void _tree(Canvas c, Offset base, double h, double t) {
  final w = h * 0.62;
  c.drawRect(Rect.fromLTWH(base.dx - w * 0.07, base.dy - h * 0.13, w * 0.14, h * 0.13), _fill(const Color(0xFF6D4C41)));
  const greens = [Color(0xFF1B5E20), Color(0xFF2E7D32), Color(0xFF43A047)];
  for (var i = 0; i < 3; i++) {
    final apex = base.dy - h + i * h * 0.24;
    final bot = base.dy - h * 0.12 - (2 - i) * h * 0.22;
    final hw = w * (0.30 + 0.17 * i);
    final p = Path()..moveTo(base.dx, apex)..lineTo(base.dx + hw, bot)..lineTo(base.dx - hw, bot)..close();
    c.drawPath(p, _fill(greens[i]));
  }
  const cols = [Colors.redAccent, Color(0xFFFFD54F), Colors.lightBlueAccent, Colors.pinkAccent];
  for (var i = 0; i < 7; i++) {
    final yy = base.dy - h * (0.25 + 0.1 * i);
    final xx = base.dx + (i.isEven ? -1 : 1) * w * (0.06 + 0.035 * (7 - i));
    final a = 0.55 + 0.45 * math.sin(t * 3 + i * 1.3);
    c.drawCircle(Offset(xx, yy), h * 0.028, _fill(cols[i % cols.length].withOpacity(a.clamp(0.3, 1.0))));
  }
  _star(c, Offset(base.dx, base.dy - h - h * 0.02), h * 0.09, const Color(0xFFFFD54F), t * 0.5);
}

void _snowman(Canvas c, Offset base, double h) {
  final r1 = h * 0.30, r2 = h * 0.22, r3 = h * 0.16;
  final y1 = base.dy - r1, y2 = y1 - r1 - r2 * 0.55, y3 = y2 - r2 - r3 * 0.5;
  final body = _fill(Colors.white), edge = _stroke(const Color(0xFFB0BEC5), 1.2);
  for (final e in [[y1, r1], [y2, r2], [y3, r3]]) { c.drawCircle(Offset(base.dx, e[0]), e[1], body); c.drawCircle(Offset(base.dx, e[0]), e[1], edge); }
  c.drawRect(Rect.fromCenter(center: Offset(base.dx, y3 - r3 * 0.9), width: r3 * 1.5, height: r3 * 0.25), _fill(const Color(0xFF212121)));
  c.drawRect(Rect.fromCenter(center: Offset(base.dx, y3 - r3 * 1.35), width: r3 * 0.95, height: r3 * 0.9), _fill(const Color(0xFF212121)));
  c.drawCircle(Offset(base.dx - r3 * 0.35, y3 - r3 * 0.15), r3 * 0.1, _fill(Colors.black));
  c.drawCircle(Offset(base.dx + r3 * 0.35, y3 - r3 * 0.15), r3 * 0.1, _fill(Colors.black));
  final nose = Path()..moveTo(base.dx, y3 + r3 * 0.05)..lineTo(base.dx + r3 * 1.1, y3 + r3 * 0.2)..lineTo(base.dx, y3 + r3 * 0.35)..close();
  c.drawPath(nose, _fill(const Color(0xFFFF8F00)));
  c.drawRect(Rect.fromCenter(center: Offset(base.dx, y3 + r3 * 0.85), width: r3 * 2.0, height: r3 * 0.4), _fill(const Color(0xFFD32F2F)));
  for (var i = 0; i < 3; i++) { c.drawCircle(Offset(base.dx, y2 - r2 * 0.4 + i * r2 * 0.4), r2 * 0.09, _fill(Colors.black87)); }
}

void _house(Canvas c, Offset base, double s) {
  final w = s, h = s * 0.62;
  c.drawRect(Rect.fromLTWH(base.dx - w / 2, base.dy - h, w, h), _fill(const Color(0xFF8D5524)));
  final roof = Path()..moveTo(base.dx - w * 0.6, base.dy - h)..lineTo(base.dx, base.dy - h - s * 0.4)..lineTo(base.dx + w * 0.6, base.dy - h)..close();
  c.drawPath(roof, _fill(const Color(0xFFB71C1C)));
  c.drawPath(roof, _stroke(Colors.white, 2.2));
  c.drawRect(Rect.fromLTWH(base.dx - w * 0.1, base.dy - h * 0.62, w * 0.2, h * 0.62), _fill(const Color(0xFF5D3A1A)));
  c.drawRect(Rect.fromLTWH(base.dx + w * 0.2, base.dy - h * 0.7, w * 0.18, h * 0.3), _fill(const Color(0xFFFFE082)));
  c.drawRect(Rect.fromLTWH(base.dx - w * 0.38, base.dy - h * 0.7, w * 0.18, h * 0.3), _fill(const Color(0xFFFFE082)));
  for (var i = 0; i < 5; i++) { c.drawCircle(Offset(base.dx - w * 0.45 + i * w * 0.22, base.dy - h - s * 0.01), s * 0.035, _fill(i.isEven ? Colors.greenAccent : Colors.white)); }
}

void _pumpkin(Canvas c, Offset base, double s, double t) {
  final cen = Offset(base.dx, base.dy - s * 0.4);
  c.drawOval(Rect.fromCenter(center: cen, width: s, height: s * 0.8), _fill(const Color(0xFFF57C00)));
  c.drawOval(Rect.fromCenter(center: cen.translate(-s * 0.22, 0), width: s * 0.5, height: s * 0.8), _stroke(const Color(0xFFE65100), 1.6));
  c.drawOval(Rect.fromCenter(center: cen.translate(s * 0.22, 0), width: s * 0.5, height: s * 0.8), _stroke(const Color(0xFFE65100), 1.6));
  c.drawRect(Rect.fromLTWH(base.dx - s * 0.05, cen.dy - s * 0.52, s * 0.1, s * 0.16), _fill(const Color(0xFF33691E)));
  final glow = (0.7 + 0.3 * math.sin(t * 6 + s)).clamp(0.4, 1.0);
  final eye = _fill(const Color(0xFFFFEB3B).withOpacity(glow));
  c.drawPath(Path()..moveTo(cen.dx - s * 0.28, cen.dy - s * 0.05)..lineTo(cen.dx - s * 0.1, cen.dy - s * 0.05)..lineTo(cen.dx - s * 0.19, cen.dy - s * 0.2)..close(), eye);
  c.drawPath(Path()..moveTo(cen.dx + s * 0.28, cen.dy - s * 0.05)..lineTo(cen.dx + s * 0.1, cen.dy - s * 0.05)..lineTo(cen.dx + s * 0.19, cen.dy - s * 0.2)..close(), eye);
  final m = Path()..moveTo(cen.dx - s * 0.3, cen.dy + s * 0.1);
  for (var i = 1; i <= 6; i++) { m.lineTo(cen.dx - s * 0.3 + i * s * 0.1, cen.dy + s * 0.1 + (i.isOdd ? s * 0.12 : 0)); }
  c.drawPath(m, _stroke(const Color(0xFFFFEB3B).withOpacity(glow), 2.2));
}

void _cauldron(Canvas c, Offset base, double s, double t) {
  final pot = Path()
    ..moveTo(base.dx - s * 0.5, base.dy - s * 0.62)
    ..quadraticBezierTo(base.dx - s * 0.62, base.dy - s * 0.05, base.dx - s * 0.3, base.dy - s * 0.04)
    ..lineTo(base.dx + s * 0.3, base.dy - s * 0.04)
    ..quadraticBezierTo(base.dx + s * 0.62, base.dy - s * 0.05, base.dx + s * 0.5, base.dy - s * 0.62)
    ..close();
  c.drawPath(pot, _fill(const Color(0xFF212121)));
  c.drawOval(Rect.fromCenter(center: Offset(base.dx, base.dy - s * 0.62), width: s * 1.05, height: s * 0.2), _fill(const Color(0xFF424242)));
  c.drawOval(Rect.fromCenter(center: Offset(base.dx, base.dy - s * 0.62), width: s * 0.9, height: s * 0.14), _fill(const Color(0xFF76FF03).withOpacity(0.9)));
  c.drawLine(Offset(base.dx - s * 0.28, base.dy - s * 0.04), Offset(base.dx - s * 0.34, base.dy), _stroke(const Color(0xFF212121), 3));
  c.drawLine(Offset(base.dx + s * 0.28, base.dy - s * 0.04), Offset(base.dx + s * 0.34, base.dy), _stroke(const Color(0xFF212121), 3));
  for (var i = 0; i < 4; i++) {
    final k = (t * 0.6 + i * 0.27) % 1.0;
    c.drawCircle(Offset(base.dx + (i - 1.5) * s * 0.18 + math.sin(t * 3 + i) * 3, base.dy - s * 0.66 - k * s * 0.55), s * 0.05 * (1 - k * 0.5), _fill(const Color(0xFF76FF03).withOpacity((1 - k).clamp(0.0, 1.0))));
  }
}

void _potion(Canvas c, Offset base, double s, Color liquid) {
  c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(base.dx - s * 0.1, base.dy - s, s * 0.2, s * 0.35), Radius.circular(2)), _fill(const Color(0x66B3E5FC)));
  c.drawCircle(Offset(base.dx, base.dy - s * 0.28), s * 0.3, _fill(const Color(0x55B3E5FC)));
  c.drawCircle(Offset(base.dx, base.dy - s * 0.24), s * 0.24, _fill(liquid));
  c.drawCircle(Offset(base.dx - s * 0.08, base.dy - s * 0.3), s * 0.05, _fill(Colors.white.withOpacity(0.7)));
  c.drawRect(Rect.fromLTWH(base.dx - s * 0.08, base.dy - s * 1.08, s * 0.16, s * 0.1), _fill(const Color(0xFF8D6E63)));
}

void _bat(Canvas c, Offset o, double s, double flap) {
  const col = Color(0xFF1A1325);
  for (final sg in [-1.0, 1.0]) {
    final p = Path()
      ..moveTo(o.dx, o.dy)
      ..quadraticBezierTo(o.dx + sg * s * 0.5, o.dy - s * (0.45 + 0.35 * flap), o.dx + sg * s, o.dy - s * (0.12 + 0.3 * flap))
      ..quadraticBezierTo(o.dx + sg * s * 0.76, o.dy + s * 0.05, o.dx + sg * s * 0.5, o.dy + s * 0.12)
      ..quadraticBezierTo(o.dx + sg * s * 0.25, o.dy + s * 0.02, o.dx, o.dy + s * 0.2)
      ..close();
    c.drawPath(p, _fill(col));
  }
  c.drawCircle(o.translate(0, s * 0.06), s * 0.13, _fill(col));
  c.drawPath(Path()..moveTo(o.dx - s * 0.1, o.dy - s * 0.04)..lineTo(o.dx - s * 0.06, o.dy - s * 0.2)..lineTo(o.dx - s * 0.02, o.dy - s * 0.04)..close(), _fill(col));
  c.drawPath(Path()..moveTo(o.dx + s * 0.1, o.dy - s * 0.04)..lineTo(o.dx + s * 0.06, o.dy - s * 0.2)..lineTo(o.dx + s * 0.02, o.dy - s * 0.04)..close(), _fill(col));
  c.drawCircle(o.translate(-s * 0.05, s * 0.05), s * 0.025, _fill(const Color(0xFFFFEB3B)));
  c.drawCircle(o.translate(s * 0.05, s * 0.05), s * 0.025, _fill(const Color(0xFFFFEB3B)));
}

void _spider(Canvas c, Offset anchor, double len, double s) {
  final b = Offset(anchor.dx, anchor.dy + len);
  c.drawLine(anchor, b, _stroke(Colors.white.withOpacity(0.55), 1));
  c.drawCircle(b.translate(0, s * 0.3), s * 0.3, _fill(const Color(0xFF212121)));
  c.drawCircle(b, s * 0.2, _fill(const Color(0xFF212121)));
  for (var i = 0; i < 4; i++) {
    final dy = (i - 1.5) * s * 0.1;
    c.drawLine(b.translate(0, s * 0.3 + dy), b.translate(-s * 0.55, s * 0.15 + dy * 2), _stroke(const Color(0xFF212121), 1.4));
    c.drawLine(b.translate(0, s * 0.3 + dy), b.translate(s * 0.55, s * 0.15 + dy * 2), _stroke(const Color(0xFF212121), 1.4));
  }
}

void _web(Canvas c, Offset corner, double r, double dirX) {
  final pt = _stroke(Colors.white.withOpacity(0.45), 1);
  for (var i = 0; i <= 4; i++) {
    final a = i * math.pi / 8;
    c.drawLine(corner, Offset(corner.dx + dirX * math.cos(a) * r, corner.dy + math.sin(a) * r), pt);
  }
  for (var k = 1; k <= 4; k++) {
    final rr = r * k / 4;
    final p = Path()..moveTo(corner.dx + dirX * rr, corner.dy);
    for (var i = 1; i <= 4; i++) {
      final a = i * math.pi / 8;
      p.quadraticBezierTo(corner.dx + dirX * math.cos(a - math.pi / 16) * rr * 0.9, corner.dy + math.sin(a - math.pi / 16) * rr * 0.9, corner.dx + dirX * math.cos(a) * rr, corner.dy + math.sin(a) * rr);
    }
    c.drawPath(p, pt);
  }
}

void _balloonHeart(Canvas c, Offset o, double s, Color col, double t, double ph) {
  final sway = math.sin(t * 1.4 + ph) * 5;
  final top = Offset(o.dx + sway, o.dy - s * 2.2);
  c.drawPath(Path()..moveTo(o.dx, o.dy)..quadraticBezierTo(o.dx + sway * 0.2, o.dy - s, top.dx, top.dy + s * 0.35), _stroke(Colors.white.withOpacity(0.7), 1.2));
  _heart(c, top, s, col);
  c.drawCircle(top.translate(-s * 0.18, -s * 0.12), s * 0.07, _fill(Colors.white.withOpacity(0.6)));
}

void _balloon(Canvas c, Offset o, double s, Color col, double t, double ph) {
  final sway = math.sin(t * 1.3 + ph) * 5;
  final top = Offset(o.dx + sway, o.dy - s * 2.2);
  c.drawPath(Path()..moveTo(o.dx, o.dy)..quadraticBezierTo(o.dx + sway * 0.3, o.dy - s, top.dx, top.dy + s * 0.5), _stroke(Colors.white.withOpacity(0.7), 1.2));
  c.drawOval(Rect.fromCenter(center: top, width: s * 0.85, height: s), _fill(col));
  c.drawCircle(top.translate(-s * 0.18, -s * 0.2), s * 0.08, _fill(Colors.white.withOpacity(0.55)));
}

void _bunny(Canvas c, Offset base, double s, double t) {
  const body = Color(0xFFF5F5F5);
  final ear = math.sin(t * 2) * 0.08;
  for (final sg in [-1.0, 1.0]) {
    c.save();
    c.translate(base.dx + sg * s * 0.14, base.dy - s * 0.78);
    c.rotate(sg * 0.15 + ear * sg);
    c.drawOval(Rect.fromCenter(center: Offset(0, -s * 0.22), width: s * 0.17, height: s * 0.5), _fill(body));
    c.drawOval(Rect.fromCenter(center: Offset(0, -s * 0.22), width: s * 0.08, height: s * 0.38), _fill(const Color(0xFFF8BBD0)));
    c.restore();
  }
  c.drawOval(Rect.fromCenter(center: Offset(base.dx, base.dy - s * 0.28), width: s * 0.62, height: s * 0.56), _fill(body));
  c.drawCircle(Offset(base.dx, base.dy - s * 0.66), s * 0.23, _fill(body));
  c.drawCircle(Offset(base.dx - s * 0.08, base.dy - s * 0.68), s * 0.03, _fill(Colors.black87));
  c.drawCircle(Offset(base.dx + s * 0.08, base.dy - s * 0.68), s * 0.03, _fill(Colors.black87));
  c.drawCircle(Offset(base.dx, base.dy - s * 0.6), s * 0.035, _fill(const Color(0xFFF48FB1)));
  c.drawCircle(Offset(base.dx + s * 0.32, base.dy - s * 0.2), s * 0.1, _fill(Colors.white));
  c.drawCircle(Offset(base.dx, base.dy - s * 0.28), s * 0.0, _fill(body));
}

void _tulip(Canvas c, Offset base, double h, Color col, double t, double ph) {
  final sw = math.sin(t * 1.6 + ph) * h * 0.08;
  final top = Offset(base.dx + sw, base.dy - h);
  c.drawPath(Path()..moveTo(base.dx, base.dy)..quadraticBezierTo(base.dx, base.dy - h * 0.5, top.dx, top.dy), _stroke(const Color(0xFF2E7D32), 2.2));
  c.drawOval(Rect.fromCenter(center: Offset(base.dx - h * 0.1, base.dy - h * 0.3), width: h * 0.22, height: h * 0.1), _fill(const Color(0xFF43A047)));
  final head = Path()..moveTo(top.dx - h * 0.13, top.dy)..quadraticBezierTo(top.dx - h * 0.15, top.dy - h * 0.2, top.dx - h * 0.06, top.dy - h * 0.2)..lineTo(top.dx, top.dy - h * 0.1)..lineTo(top.dx + h * 0.06, top.dy - h * 0.2)..quadraticBezierTo(top.dx + h * 0.15, top.dy - h * 0.2, top.dx + h * 0.13, top.dy)..close();
  c.drawPath(head, _fill(col));
}

void _daisy(Canvas c, Offset base, double h, double t, double ph) {
  final sw = math.sin(t * 1.5 + ph) * h * 0.07;
  final top = Offset(base.dx + sw, base.dy - h);
  c.drawPath(Path()..moveTo(base.dx, base.dy)..quadraticBezierTo(base.dx, base.dy - h * 0.5, top.dx, top.dy), _stroke(const Color(0xFF2E7D32), 2));
  for (var i = 0; i < 8; i++) { _petal(c, top.translate(math.cos(i * math.pi / 4) * h * 0.13, math.sin(i * math.pi / 4) * h * 0.13), h * 0.22, Colors.white, i * math.pi / 4 + math.pi / 2); }
  c.drawCircle(top, h * 0.07, _fill(const Color(0xFFFFC107)));
}

void _palm(Canvas c, Offset base, double h, double t) {
  final top = Offset(base.dx + h * 0.12, base.dy - h);
  c.drawPath(Path()..moveTo(base.dx, base.dy)..quadraticBezierTo(base.dx + h * 0.2, base.dy - h * 0.5, top.dx, top.dy), _stroke(const Color(0xFF8D6E63), h * 0.08));
  for (var i = 0; i < 6; i++) {
    final a = -math.pi * (0.1 + i * 0.16) + math.sin(t * 1.4 + i) * 0.05;
    final end = Offset(top.dx + math.cos(a) * h * 0.5, top.dy + math.sin(a) * h * 0.2 + h * 0.18);
    c.drawPath(Path()..moveTo(top.dx, top.dy)..quadraticBezierTo(top.dx + math.cos(a) * h * 0.3, top.dy - h * 0.18, end.dx, end.dy), _stroke(const Color(0xFF2E9D4A), h * 0.07));
  }
  c.drawCircle(top.translate(-2, 3), h * 0.045, _fill(const Color(0xFF5D4037)));
  c.drawCircle(top.translate(4, 4), h * 0.045, _fill(const Color(0xFF5D4037)));
}

void _sun(Canvas c, Offset o, double r, double t) {
  c.drawCircle(o, r * 1.7, _fill(const Color(0xFFFFEB3B).withOpacity(0.18)));
  for (var i = 0; i < 12; i++) {
    final a = t * 0.4 + i * math.pi / 6;
    c.drawLine(Offset(o.dx + math.cos(a) * r * 1.25, o.dy + math.sin(a) * r * 1.25), Offset(o.dx + math.cos(a) * r * 1.65, o.dy + math.sin(a) * r * 1.65), _stroke(const Color(0xFFFFCA28), 3));
  }
  c.drawCircle(o, r, _fill(const Color(0xFFFFCA28)));
}

void _flag(Canvas c, Offset pole, double h, double t) {
  c.drawLine(pole, Offset(pole.dx, pole.dy - h * 1.35), _stroke(const Color(0xFFCFD8DC), 2.4));
  final w = h * 0.95, fh = h * 0.6;
  const n = 14;
  for (var i = 0; i < n; i++) {
    final x = pole.dx + i * w / n;
    final off = math.sin(t * 4 - i * 0.55) * (1 + i * 0.35);
    final y0 = pole.dy - h * 1.35 + off;
    c.drawRect(Rect.fromLTWH(x, y0, w / n + 0.6, fh / 2), _fill(const Color(0xFF00209F)));
    c.drawRect(Rect.fromLTWH(x, y0 + fh / 2, w / n + 0.6, fh / 2), _fill(const Color(0xFFD21034)));
  }
  c.drawRect(Rect.fromCenter(center: Offset(pole.dx + w / 2, pole.dy - h * 1.35 + fh / 2 + math.sin(t * 4 - 7 * 0.55) * 3), width: fh * 0.34, height: fh * 0.26), _fill(Colors.white));
}

void _tag(Canvas c, Offset o, double s, Color col, String text, double rot) {
  c.save();
  c.translate(o.dx, o.dy);
  c.rotate(rot);
  final p = Path()..moveTo(-s * 0.5, -s * 0.28)..lineTo(s * 0.28, -s * 0.28)..lineTo(s * 0.5, 0)..lineTo(s * 0.28, s * 0.28)..lineTo(-s * 0.5, s * 0.28)..close();
  c.drawPath(p, _fill(col));
  c.drawCircle(Offset(s * 0.3, 0), s * 0.05, _fill(Colors.white));
  final tp = _tp(text, s * 0.3, Colors.white);
  tp.paint(c, Offset(-s * 0.44, -tp.height / 2));
  c.restore();
}


// ------------------------------------------------------------------ formes sport / météo / recueillement
void _ball(Canvas c, Offset o, double r, double rot) {
  c.drawCircle(o, r, _fill(Colors.white));
  c.save();
  c.translate(o.dx, o.dy);
  c.rotate(rot);
  final pent = Path();
  for (var i = 0; i < 5; i++) {
    final a = -math.pi / 2 + i * 2 * math.pi / 5;
    final x = math.cos(a) * r * 0.36, y = math.sin(a) * r * 0.36;
    if (i == 0) { pent.moveTo(x, y); } else { pent.lineTo(x, y); }
  }
  pent.close();
  c.drawPath(pent, _fill(Colors.black87));
  for (var i = 0; i < 5; i++) {
    final a = -math.pi / 2 + i * 2 * math.pi / 5;
    c.drawLine(Offset(math.cos(a) * r * 0.36, math.sin(a) * r * 0.36), Offset(math.cos(a) * r * 0.74, math.sin(a) * r * 0.74), _stroke(Colors.black54, math.max(1.0, r * 0.08)));
    c.drawCircle(Offset(math.cos(a) * r * 0.86, math.sin(a) * r * 0.86), r * 0.15, _fill(Colors.black87));
  }
  c.restore();
  c.drawCircle(o, r, _stroke(Colors.black26, 1));
}

void _basket(Canvas c, Offset o, double r, double rot) {
  c.drawCircle(o, r, _fill(const Color(0xFFEF6C00)));
  c.save();
  c.translate(o.dx, o.dy);
  c.rotate(rot);
  c.clipPath(Path()..addOval(Rect.fromCircle(center: Offset.zero, radius: r)));
  final ln = _stroke(Colors.black87, math.max(1.0, r * 0.1));
  c.drawLine(Offset(-r, 0), Offset(r, 0), ln);
  c.drawLine(Offset(0, -r), Offset(0, r), ln);
  c.drawArc(Rect.fromCircle(center: Offset(-r * 1.15, 0), radius: r), -0.9, 1.8, false, ln);
  c.drawArc(Rect.fromCircle(center: Offset(r * 1.15, 0), radius: r), math.pi - 0.9, 1.8, false, ln);
  c.restore();
}

void _trophy(Canvas c, Offset base, double h, double t) {
  const gold = Color(0xFFFFC107), dark = Color(0xFFFF8F00);
  c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(base.dx - h * 0.28, base.dy - h * 0.12, h * 0.56, h * 0.12), Radius.circular(h * 0.03)), _fill(const Color(0xFF5D4037)));
  c.drawRect(Rect.fromLTWH(base.dx - h * 0.06, base.dy - h * 0.34, h * 0.12, h * 0.22), _fill(dark));
  final cup = Path()
    ..moveTo(base.dx - h * 0.3, base.dy - h * 0.95)
    ..lineTo(base.dx + h * 0.3, base.dy - h * 0.95)
    ..quadraticBezierTo(base.dx + h * 0.3, base.dy - h * 0.42, base.dx, base.dy - h * 0.36)
    ..quadraticBezierTo(base.dx - h * 0.3, base.dy - h * 0.42, base.dx - h * 0.3, base.dy - h * 0.95)
    ..close();
  c.drawPath(cup, _fill(gold));
  c.drawArc(Rect.fromCenter(center: Offset(base.dx - h * 0.3, base.dy - h * 0.72), width: h * 0.28, height: h * 0.3), math.pi / 2, math.pi, false, _stroke(gold, h * 0.05));
  c.drawArc(Rect.fromCenter(center: Offset(base.dx + h * 0.3, base.dy - h * 0.72), width: h * 0.28, height: h * 0.3), -math.pi / 2, math.pi, false, _stroke(gold, h * 0.05));
  c.drawLine(Offset(base.dx - h * 0.14, base.dy - h * 0.85), Offset(base.dx - h * 0.1, base.dy - h * 0.55), _stroke(Colors.white.withOpacity(0.5 + 0.4 * math.sin(t * 3)), h * 0.04));
  _star(c, Offset(base.dx, base.dy - h * 0.66), h * 0.1, Colors.white.withOpacity(0.75), 0);
}

void _medal(Canvas c, Offset o, double r, double t) {
  c.drawRect(Rect.fromLTWH(o.dx - r * 0.5, o.dy - r * 1.7, r * 0.4, r * 1.2), _fill(const Color(0xFF1565C0)));
  c.drawRect(Rect.fromLTWH(o.dx + r * 0.1, o.dy - r * 1.7, r * 0.4, r * 1.2), _fill(const Color(0xFFE53935)));
  c.drawCircle(o, r, _fill(const Color(0xFFFFC107)));
  c.drawCircle(o, r * 0.72, _stroke(const Color(0xFFFF8F00), 2));
  _star(c, o, r * 0.5, const Color(0xFFFF8F00), t * 0.5);
}

void _candle(Canvas c, Offset base, double h, double t, double ph) {
  c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(base.dx - h * 0.14, base.dy - h * 0.7, h * 0.28, h * 0.7), const Radius.circular(3)), _fill(const Color(0xFFF5F0E1)));
  c.drawLine(Offset(base.dx, base.dy - h * 0.7), Offset(base.dx, base.dy - h * 0.78), _stroke(Colors.black87, 1.4));
  final fl = 1 + 0.12 * math.sin(t * 9 + ph);
  c.drawCircle(Offset(base.dx, base.dy - h * 0.9), h * 0.42, _fill(const Color(0xFFFFB300).withOpacity(0.10 + 0.04 * math.sin(t * 9 + ph))));
  c.drawOval(Rect.fromCenter(center: Offset(base.dx, base.dy - h * 0.9), width: h * 0.18 * fl, height: h * 0.3 * fl), _fill(const Color(0xFFFFB300)));
  c.drawOval(Rect.fromCenter(center: Offset(base.dx, base.dy - h * 0.88), width: h * 0.09 * fl, height: h * 0.17 * fl), _fill(const Color(0xFFFFF59D)));
}

void _cloud(Canvas c, Offset o, double s, Color col) {
  final p = _fill(col);
  c.drawCircle(o.translate(-s * 0.3, s * 0.05), s * 0.26, p);
  c.drawCircle(o.translate(0, -s * 0.12), s * 0.34, p);
  c.drawCircle(o.translate(s * 0.32, s * 0.05), s * 0.24, p);
  c.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: o.translate(0, s * 0.14), width: s * 1.0, height: s * 0.3), Radius.circular(s * 0.15)), p);
}

void _bolt(Canvas c, Offset o, double h, Color col) {
  final p = Path()
    ..moveTo(o.dx, o.dy)
    ..lineTo(o.dx - h * 0.16, o.dy + h * 0.45)
    ..lineTo(o.dx + h * 0.02, o.dy + h * 0.45)
    ..lineTo(o.dx - h * 0.12, o.dy + h)
    ..lineTo(o.dx + h * 0.2, o.dy + h * 0.38)
    ..lineTo(o.dx + h * 0.02, o.dy + h * 0.38)
    ..lineTo(o.dx + h * 0.14, o.dy)
    ..close();
  c.drawPath(p, _fill(col));
}

void _ribbon(Canvas c, Offset o, double s) {
  final p = _fill(const Color(0xFF212121));
  c.drawOval(Rect.fromCenter(center: o.translate(-s * 0.3, -s * 0.1), width: s * 0.6, height: s * 0.4), p);
  c.drawOval(Rect.fromCenter(center: o.translate(s * 0.3, -s * 0.1), width: s * 0.6, height: s * 0.4), p);
  c.drawPath(Path()..moveTo(o.dx - s * 0.05, o.dy)..lineTo(o.dx - s * 0.4, o.dy + s * 0.8)..lineTo(o.dx - s * 0.15, o.dy + s * 0.7)..lineTo(o.dx, o.dy + s * 0.2)..close(), p);
  c.drawPath(Path()..moveTo(o.dx + s * 0.05, o.dy)..lineTo(o.dx + s * 0.4, o.dy + s * 0.8)..lineTo(o.dx + s * 0.15, o.dy + s * 0.7)..lineTo(o.dx, o.dy + s * 0.2)..close(), p);
  c.drawCircle(o, s * 0.13, _fill(const Color(0xFF616161)));
}

// ------------------------------------------------------------------ passages spéciaux
void _santa(Canvas c, double t, double sc) {
  c.save();
  c.scale(sc);
  // harnais
  final harness = _stroke(const Color(0xFFFFD54F), 1.6);
  c.drawPath(Path()..moveTo(44, -14)..lineTo(66, -24)..lineTo(124, -24)..lineTo(182, -24)..lineTo(240, -24), harness);
  // rennes (le dernier a le nez rouge)
  for (var i = 0; i < 3; i++) {
    final x0 = 84.0 + i * 58;
    final bob = math.sin(t * 8 + i) * 3;
    c.drawOval(Rect.fromCenter(center: Offset(x0, -22 + bob), width: 36, height: 18), _fill(const Color(0xFF8D5524)));
    for (var l = 0; l < 4; l++) {
      final lx = x0 + (l < 2 ? -10 : 10) + (l.isEven ? 0 : 4);
      final sw = math.sin(t * 10 + i + l * 1.6) * 6;
      c.drawLine(Offset(lx, -14 + bob), Offset(lx + sw, 0 + bob * 0.3), _stroke(const Color(0xFF5D3A1A), 3));
    }
    c.drawLine(Offset(x0 + 14, -26 + bob), Offset(x0 + 22, -36 + bob), _stroke(const Color(0xFF8D5524), 7));
    c.drawCircle(Offset(x0 + 24, -38 + bob), 6.5, _fill(const Color(0xFF8D5524)));
    c.drawCircle(Offset(x0 + 30, -37 + bob), 2.6, _fill(i == 2 ? const Color(0xFFFF1744) : const Color(0xFF3E2723)));
    c.drawCircle(Offset(x0 + 25, -40 + bob), 1.2, _fill(Colors.white));
    final ant = _stroke(const Color(0xFFD7CCC8), 1.8);
    c.drawLine(Offset(x0 + 21, -43 + bob), Offset(x0 + 17, -56 + bob), ant);
    c.drawLine(Offset(x0 + 19, -50 + bob), Offset(x0 + 13, -52 + bob), ant);
    c.drawLine(Offset(x0 + 25, -43 + bob), Offset(x0 + 28, -56 + bob), ant);
    c.drawLine(Offset(x0 + 27, -50 + bob), Offset(x0 + 33, -52 + bob), ant);
    c.drawCircle(Offset(x0 - 18, -26 + bob), 3.2, _fill(Colors.white));
    if (i == 2) { c.drawCircle(Offset(x0 + 30, -37 + bob), 8, _fill(const Color(0xFFFF1744).withOpacity(0.25 + 0.2 * math.sin(t * 8)))); }
  }
  // traîneau
  final body = Path()..moveTo(-40, -18)..quadraticBezierTo(-42, -1, -24, 0)..lineTo(26, 0)..quadraticBezierTo(42, -3, 46, -27)..quadraticBezierTo(32, -20, 26, -18)..close();
  c.drawPath(body, _fill(const Color(0xFFC62828)));
  c.drawPath(Path()..moveTo(-42, 7)..lineTo(36, 7)..quadraticBezierTo(52, 7, 50, -7), _stroke(const Color(0xFFFFD54F), 3));
  c.drawLine(Offset(-24, 0), Offset(-24, 7), _stroke(const Color(0xFFFFD54F), 2));
  c.drawLine(Offset(18, 0), Offset(18, 7), _stroke(const Color(0xFFFFD54F), 2));
  c.drawOval(Rect.fromCenter(center: const Offset(-26, -26), width: 22, height: 18), _fill(const Color(0xFF6D4C41)));
  c.drawCircle(const Offset(-26, -34), 3, _fill(Colors.greenAccent));
  // le Père Noël (il fait coucou)
  c.drawCircle(const Offset(2, -26), 11, _fill(const Color(0xFFD32F2F)));
  c.drawCircle(const Offset(3, -42), 7, _fill(const Color(0xFFFFCCBC)));
  c.drawCircle(const Offset(5, -38), 6.2, _fill(Colors.white));
  c.drawCircle(const Offset(5, -43), 0.9, _fill(Colors.black));
  c.drawCircle(const Offset(8, -43), 0.9, _fill(Colors.black));
  c.drawPath(Path()..moveTo(-4, -47)..lineTo(11, -47)..lineTo(-6, -62)..close(), _fill(const Color(0xFFD32F2F)));
  c.drawCircle(const Offset(-6, -62), 3.3, _fill(Colors.white));
  c.drawRect(Rect.fromLTWH(-4, -49, 15, 3), _fill(Colors.white));
  final ang = 0.9 + 0.7 * math.sin(t * 7);
  final hand = Offset(6 + 15 * math.cos(ang), -30 - 15 * math.sin(ang));
  c.drawLine(const Offset(6, -30), hand, _stroke(const Color(0xFFD32F2F), 4.5));
  c.drawCircle(hand, 3.2, _fill(Colors.white));
  c.restore();
}

void _witch(Canvas c, double t, double sc) {
  c.save();
  c.scale(sc);
  c.drawLine(const Offset(-44, 2), const Offset(40, -8), _stroke(const Color(0xFF6D4C41), 4));
  for (var i = 0; i < 6; i++) { c.drawLine(const Offset(-44, 2), Offset(-66, -6 + i * 3.5 + math.sin(t * 9 + i) * 2), _stroke(const Color(0xFFBCAAA4), 2)); }
  final cloak = Path()..moveTo(-4, -26)..quadraticBezierTo(-22, -10, -18, -4)..lineTo(16, -8)..quadraticBezierTo(10, -20, 4, -26)..close();
  c.drawPath(cloak, _fill(const Color(0xFF1A1325)));
  c.drawCircle(const Offset(2, -34), 8, _fill(const Color(0xFF9CCC65)));
  c.drawPath(Path()..moveTo(-12, -38)..lineTo(16, -38)..lineTo(4, -64)..close(), _fill(const Color(0xFF1A1325)));
  c.drawRect(Rect.fromLTWH(-10, -41, 22, 4), _fill(const Color(0xFF6A1B9A)));
  c.drawCircle(const Offset(5, -35), 1.2, _fill(Colors.black));
  c.drawLine(const Offset(2, -31), const Offset(8, -32), _stroke(Colors.black, 1));
  c.drawPath(Path()..moveTo(-8, -18)..lineTo(24, -16)..lineTo(30, -22), _stroke(const Color(0xFF1A1325), 3));
  // chat noir sur le balai
  c.drawOval(Rect.fromCenter(center: const Offset(-26, -9), width: 16, height: 10), _fill(const Color(0xFF212121)));
  c.drawCircle(const Offset(-20, -15), 4.2, _fill(const Color(0xFF212121)));
  c.drawCircle(const Offset(-19, -16), 0.9, _fill(const Color(0xFFFFEB3B)));
  c.restore();
}

void _cupid(Canvas c, double t, double sc) {
  c.save();
  c.scale(sc);
  final flap = math.sin(t * 12);
  for (final sg in [-1.0, 1.0]) {
    c.save();
    c.translate(0, -10);
    c.rotate(sg * (0.5 + 0.35 * flap));
    c.drawOval(Rect.fromCenter(center: Offset(sg * 12, -8), width: 22, height: 10), _fill(Colors.white));
    c.restore();
  }
  c.drawCircle(const Offset(0, 0), 10, _fill(const Color(0xFFFFCCBC)));
  c.drawCircle(const Offset(7, -12), 8, _fill(const Color(0xFFFFCCBC)));
  c.drawCircle(const Offset(10, -13), 1.1, _fill(Colors.black87));
  c.drawPath(Path()..moveTo(14, -10)..quadraticBezierTo(34, -4, 14, 10), _stroke(const Color(0xFF8D5524), 2.4));
  c.drawLine(const Offset(14, -10), const Offset(14, 10), _stroke(Colors.white70, 1));
  c.drawLine(const Offset(14, 0), const Offset(42, 0), _stroke(const Color(0xFF795548), 2));
  _heart(c, const Offset(44, 0), 9, const Color(0xFFE91E63));
  c.restore();
}

void _flyby(Canvas c, Size s, double t, String id, double local) {
  final dur = _flyDur[id]!;
  final p = (local / dur).clamp(0.0, 1.0);
  final sc = math.max(0.6, math.min(1.1, s.width / 400));
  if (id == 'noel') {
    final span = s.width + 520 * sc;
    final x = -270 * sc + p * span;
    final y = s.height * 0.11 + math.sin(p * math.pi * 3) * 14 * sc;
    // traînée d'étoiles
    for (var i = 0; i < 14; i++) { final q = p - i * 0.006; if (q > 0) { final tx = -270 * sc + q * span; _star(c, Offset(tx + 8 * sc, y + (i.isEven ? 6 : -4) * sc + math.sin(i + t * 5) * 3), (4 - i * 0.2).clamp(1.0, 4.0), const Color(0xFFFFE082).withOpacity((1 - i / 14).clamp(0.0, 1.0)), t * 2); } }
    // cadeaux lâchés
    const cols = [Color(0xFFE53935), Color(0xFF1E88E5), Color(0xFF43A047), Color(0xFFFFB300), Color(0xFF8E24AA)];
    for (var i = 0; i < 7; i++) {
      final dp = 0.10 + i * 0.115;
      if (p <= dp) continue;
      final dt = (p - dp) * dur;
      if (dt > 4.6) continue;
      final gx = -270 * sc + dp * span + 20 * sc + dt * 16;
      final gy = s.height * 0.11 + math.sin(dp * math.pi * 3) * 14 * sc + dt * dt * 48 * sc;
      if (gy > s.height + 20) continue;
      c.save();
      c.translate(gx, gy);
      c.rotate(dt * 2.2 + i);
      _gift(c, Offset.zero, 20 * sc, cols[i % cols.length], const Color(0xFFFFF59D));
      c.restore();
    }
    c.save();
    c.translate(x, y);
    _santa(c, t, sc);
    if (p > 0.3 && p < 0.55) {
      final tp = _tp('Ho Ho Ho !', 18 * sc, Colors.white);
      final bx = 30 * sc, by = -86 * sc;
      c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(bx - 8, by - 4, tp.width + 16, tp.height + 8), const Radius.circular(12)), _fill(const Color(0xFFD32F2F)));
      tp.paint(c, Offset(bx, by));
    }
    c.restore();
  } else if (id == 'halloween') {
    final span = s.width + 260 * sc;
    final x = -140 * sc + p * span;
    final y = s.height * 0.17 + math.sin(p * math.pi * 4) * 22 * sc;
    for (var i = 0; i < 12; i++) { final q = p - i * 0.01; if (q > 0) { c.drawCircle(Offset(-140 * sc + q * span - 30 * sc, s.height * 0.17 + math.sin(q * math.pi * 4) * 22 * sc + math.sin(i * 2 + t * 6) * 4), (4.5 - i * 0.3).clamp(1.0, 4.5), _fill(const Color(0xFFB388FF).withOpacity((1 - i / 12).clamp(0.0, 1.0)))); } }
    c.save();
    c.translate(x, y);
    c.rotate(math.sin(p * math.pi * 4) * 0.12);
    _witch(c, t, sc * 1.2);
    c.restore();
    for (var i = 0; i < 4; i++) { _bat(c, Offset(x - (50 + i * 34) * sc, y + math.sin(t * 3 + i) * 18 * sc), 15 * sc, math.sin(t * 14 + i)); }
  } else if (id == 'saint_valentin') {
    final span = s.width + 220 * sc;
    final x = -110 * sc + p * span;
    final y = s.height * 0.2 + math.sin(p * math.pi * 3) * 26 * sc;
    for (var i = 0; i < 8; i++) {
      final dp = 0.08 + i * 0.1;
      if (p <= dp) continue;
      final dt = (p - dp) * dur;
      if (dt > 4.5) continue;
      final hx = -110 * sc + dp * span + dt * 10 + math.sin(dt * 3 + i) * 12;
      final hy = s.height * 0.2 + math.sin(dp * math.pi * 3) * 26 * sc + dt * dt * 40 * sc;
      if (hy > s.height + 20) continue;
      _heart(c, Offset(hx, hy), (14 + (i % 3) * 5) * sc, (i.isEven ? const Color(0xFFFF4081) : const Color(0xFFE91E63)).withOpacity((1 - dt / 4.5).clamp(0.2, 1.0)));
    }
    c.save();
    c.translate(x, y);
    _cupid(c, t, sc * 1.25);
    c.restore();
  } else if (id == 'paques') {
    final x = -60 * sc + p * (s.width + 120 * sc);
    final hop = math.sin(p * 20 * math.pi).abs();
    final y = s.height - 20 - hop * 44 * sc;
    const eggCols = [Color(0xFFF48FB1), Color(0xFF81D4FA), Color(0xFFFFF176), Color(0xFFA5D6A7), Color(0xFFCE93D8)];
    for (var i = 0; i < 9; i++) {
      final dp = 0.06 + i * 0.1;
      if (p <= dp) continue;
      final ex = -60 * sc + dp * (s.width + 120 * sc);
      final dt = (p - dp) * dur;
      final ey = math.min(s.height - 16, s.height - 20 - 44 * sc + dt * dt * 90);
      _egg(c, Offset(ex, ey), 20 * sc, eggCols[i % eggCols.length], Colors.white);
    }
    c.save();
    c.translate(x, y);
    _bunny(c, Offset.zero, 56 * sc, t);
    c.restore();
  }
}

// ------------------------------------------------------------------ feux d'artifice
void _fireworks(Canvas c, Size s, double t, List<Color> cols, int ql) {
  final count = const [5, 3, 2][ql];
  for (var i = 0; i < count; i++) {
    final period = 3.4 + i * 0.37;
    final cycle = ((t + i * 1.31) / period).floor();
    final ph = ((t + i * 1.31) % period) / period;
    final rnd = math.Random(cycle * 31 + i * 7);
    final x = s.width * (0.15 + 0.7 * rnd.nextDouble());
    final y = s.height * (0.12 + 0.25 * rnd.nextDouble());
    final col = cols[(cycle + i) % cols.length];
    if (ph < 0.22) {
      final k = ph / 0.22;
      final yy = s.height - (s.height - y) * k;
      c.drawLine(Offset(x, yy), Offset(x, yy + 22), _stroke(Colors.white.withOpacity(0.8), 2));
    } else {
      final k = ((ph - 0.22) / 0.78).clamp(0.0, 1.0);
      final r = 20 + 70 * Curves.easeOut.transform(k);
      final a = (1 - k).clamp(0.0, 1.0);
      for (var j = 0; j < 20; j++) {
        final ang = j * math.pi * 2 / 20;
        final px = x + math.cos(ang) * r, py = y + math.sin(ang) * r + k * k * 30;
        c.drawCircle(Offset(px, py), 2.2, _fill(col.withOpacity(a)));
        c.drawLine(Offset(x + math.cos(ang) * r * 0.8, y + math.sin(ang) * r * 0.8 + k * k * 24), Offset(px, py), _stroke(col.withOpacity(a * 0.6), 1.2));
      }
    }
  }
}

// ------------------------------------------------------------------ données par ambiance
class _PS {
  final String kind;
  final int n;
  final List<Color> colors;
  final double speed;
  const _PS(this.kind, this.n, this.colors, this.speed);
}

const _pastel = [Color(0xFFF48FB1), Color(0xFF81D4FA), Color(0xFFFFF176), Color(0xFFA5D6A7), Color(0xFFCE93D8)];
const _specs = <String, List<_PS>>{
  'noel': [_PS('snow', 44, [Colors.white], 36), _PS('flake', 8, [Color(0xFFE3F2FD)], 22)],
  'hiver': [_PS('snow', 46, [Colors.white], 34), _PS('flake', 10, [Color(0xFFE1F5FE)], 20)],
  'reveillon': [_PS('confetti', 36, [Color(0xFFFFD54F), Colors.white, Color(0xFFB39DDB), Color(0xFF80DEEA)], 44), _PS('sparkle', 16, [Color(0xFFFFE082)], 0)],
  'nouvel_an': [_PS('confetti', 36, [Color(0xFFFFD54F), Color(0xFFFF80AB), Color(0xFF80D8FF), Colors.white], 44), _PS('sparkle', 16, [Color(0xFFFFE082)], 0)],
  'saint_valentin': [_PS('petal', 26, [Color(0xFFF06292), Color(0xFFE91E63), Color(0xFFFF80AB)], 30), _PS('heart', 14, [Color(0xFFFF4081), Color(0xFFE91E63), Colors.white], 26)],
  'paques': [_PS('confetti', 24, _pastel, 30), _PS('petal', 14, [Color(0xFFF8BBD0), Colors.white], 24), _PS('butterfly', 4, [Color(0xFFFFB74D), Color(0xFF81D4FA)], 0)],
  'halloween': [_PS('bat', 8, [Color(0xFF1A1325)], 34), _PS('ember', 16, [Color(0xFFFF9800), Color(0xFFFFC107)], -26)],
  'thanksgiving': [_PS('leaf', 26, [Color(0xFFEF6C00), Color(0xFFBF360C), Color(0xFFFFB300), Color(0xFF8D6E63)], 32)],
  'automne': [_PS('leaf', 28, [Color(0xFFE65100), Color(0xFFD84315), Color(0xFFFFA000), Color(0xFF8D6E63)], 32)],
  'black_friday': [_PS('tag', 16, [Color(0xFFE53935), Color(0xFFFFC107)], 40), _PS('sparkle', 14, [Colors.white], 0)],
  'drapeau': [_PS('confetti', 36, [Color(0xFF00209F), Color(0xFFD21034), Colors.white], 40)],
  'printemps': [_PS('petal', 26, [Color(0xFFF8BBD0), Colors.white, Color(0xFFFFF59D)], 26), _PS('butterfly', 5, [Color(0xFFFFB74D), Color(0xFF81D4FA), Color(0xFFCE93D8)], 0)],
  'ete': [_PS('bubble', 18, [Color(0xFF80DEEA)], -22), _PS('sparkle', 16, [Color(0xFFFFF59D)], 0)],
  'tempete': [_PS('rain', 64, [Color(0xFF90CAF9)], 520), _PS('wind', 9, [Colors.white], 170)],
  'catastrophe': [_PS('petal', 12, [Colors.white], 14), _PS('sparkle', 10, [Color(0xFFCFD8DC)], 0)],
  'sport': [_PS('confetti', 26, [Color(0xFF2E7D32), Color(0xFFFF6D00), Colors.white, Color(0xFFFFEB3B)], 40), _PS('ballfall', 5, [Colors.white], 46)],
  'champion': [_PS('confetti', 40, [Color(0xFFFFC107), Colors.white, Color(0xFFFFE082)], 46), _PS('sparkle', 18, [Color(0xFFFFE082)], 0)],
  'mondial': [_PS('confetti', 40, [Color(0xFF1565C0), Color(0xFFE53935), Color(0xFFFFEB3B), Color(0xFF2E7D32), Colors.white], 44), _PS('ballfall', 5, [Colors.white], 48)],
  'championnat': [_PS('confetti', 32, [Color(0xFFE53935), Color(0xFF1565C0), Colors.white, Color(0xFFFFC107)], 42), _PS('sparkle', 14, [Colors.white], 0)],
};

const _spots = {'champion', 'mondial', 'championnat'};
const _fireworkCols = <String, List<Color>>{
  'reveillon': [Color(0xFFFFD54F), Color(0xFFFF80AB), Color(0xFF80D8FF), Color(0xFFB9F6CA)],
  'nouvel_an': [Color(0xFFFFD54F), Color(0xFFFF80AB), Color(0xFF80D8FF), Color(0xFFB9F6CA)],
  'drapeau': [Color(0xFF448AFF), Color(0xFFFF5252), Colors.white],
  'champion': [Color(0xFFFFD54F), Colors.white, Color(0xFFFFAB40)],
  'mondial': [Color(0xFF448AFF), Color(0xFFFF5252), Color(0xFFFFEB3B), Color(0xFF69F0AE)],
  'championnat': [Color(0xFFFF5252), Color(0xFF448AFF), Colors.white, Color(0xFFFFD54F)],
};
const _buntCols = <String, List<Color>>{
  'drapeau': [Color(0xFF00209F), Color(0xFFD21034)],
  'championnat': [Color(0xFFE53935), Color(0xFF1565C0), Colors.white],
  'sport': [Color(0xFF2E7D32), Color(0xFFFF6D00), Colors.white],
  'mondial': [Color(0xFF2E7D32), Color(0xFFFFEB3B), Color(0xFF1565C0), Color(0xFFE53935)],
};

const _bulbColors = <String, List<Color>>{
  'noel': [Color(0xFFFF1744), Color(0xFF00E676), Color(0xFFFFEA00), Color(0xFF2979FF), Colors.white],
  'hiver': [Color(0xFF80D8FF), Colors.white, Color(0xFF82B1FF)],
  'reveillon': [Color(0xFFFFD740), Colors.white, Color(0xFFB0BEC5)],
  'nouvel_an': [Color(0xFFFFD740), Color(0xFFE040FB), Colors.white],
  'saint_valentin': [Color(0xFFFF4081), Color(0xFFFF1744), Colors.white],
  'paques': [Color(0xFFF48FB1), Color(0xFFFFF176), Color(0xFF81D4FA), Color(0xFFA5D6A7)],
  'halloween': [Color(0xFFFF9100), Color(0xFFAA00FF), Color(0xFF76FF03)],
  'thanksgiving': [Color(0xFFFF9100), Color(0xFFFFC400), Color(0xFFBF360C)],
  'automne': [Color(0xFFFF9100), Color(0xFFFFC400), Color(0xFFD84315)],
  'black_friday': [Color(0xFFFFEA00), Colors.white],
  'drapeau': [Color(0xFF2962FF), Color(0xFFFF1744)],
  'printemps': [Color(0xFFF48FB1), Color(0xFFFFEE58), Color(0xFF69F0AE)],
  'ete': [Color(0xFFFFEA00), Color(0xFF18FFFF), Color(0xFFFF9100)],
  'tempete': [Color(0xFF90A4AE), Color(0xFFFFC107), Color(0xFF78909C)],
  'catastrophe': [Color(0xFFB0BEC5), Colors.white, Color(0xFFCFD8DC)],
  'sport': [Color(0xFF69F0AE), Color(0xFFFF9100), Colors.white],
  'champion': [Color(0xFFFFD740), Colors.white, Color(0xFFFFAB40)],
  'mondial': [Color(0xFF69F0AE), Color(0xFFFFEA00), Color(0xFF40C4FF), Color(0xFFFF5252)],
  'championnat': [Color(0xFFFF5252), Color(0xFF448AFF), Colors.white],
};

const _topDeco = <String, String>{
  'noel': 'garland', 'hiver': 'icicles', 'drapeau': 'bunting', 'saint_valentin': 'hearts',
  'automne': 'leaves', 'thanksgiving': 'leaves', 'halloween': 'web',
  'tempete': 'storm', 'catastrophe': 'ribbon', 'championnat': 'bunting', 'sport': 'bunting', 'mondial': 'bunting',
};

class _Pt {
  final double x0, y0, spd, size, ph, sway;
  final int ci;
  const _Pt(this.x0, this.y0, this.spd, this.size, this.ph, this.sway, this.ci);
}

List<_Pt> _makePoints(int n, int seed) {
  final r = math.Random(seed);
  return List<_Pt>.generate(n, (i) => _Pt(r.nextDouble(), r.nextDouble(), 0.6 + r.nextDouble() * 0.8, 0.6 + r.nextDouble() * 0.9, r.nextDouble() * 6.28, 6 + r.nextDouble() * 18, r.nextInt(97)));
}

// ------------------------------------------------------------------ le peintre
class _Sched {
  double? previewAt;
}

class _FxPainter extends CustomPainter {
  final String id;
  final ValueListenable<double> clock;
  final ValueListenable<int> quality;
  final List<List<_Pt>> groups;
  final List<_PS> specs;
  final _Sched sched;
  final double navReserve;   // hauteur de la barre de navigation visible (0 = aucune)
  _FxPainter(this.id, this.clock, this.quality, this.groups, this.specs, this.sched, this.navReserve) : super(repaint: clock);

  @override
  bool shouldRepaint(covariant _FxPainter old) => old.id != id || old.navReserve != navReserve;

  @override
  void paint(Canvas c, Size s) {
    if (s.width < 60 || s.height < 60) return;
    final t = clock.value;
    final ql = quality.value;
    _bulbs(c, s, t, ql);
    _top(c, s, t);
    if (_snowy.contains(id) && navReserve > 0) { _snowGround(c, s); }
    if (_spots.contains(id)) { _spotlights(c, s, t); }
    for (var g = 0; g < specs.length; g++) { _particles(c, s, t, specs[g], groups[g], ql); }
    if (navReserve > 0) { _scene(c, s, t); }
    final fw = _fireworkCols[id];
    if (fw != null) { _fireworks(c, s, t, fw, ql); }
    if (id == 'tempete') { _storm(c, s, t); }
    final dur = _flyDur[id];
    if (dur != null) {
      double? local;
      final pa = sched.previewAt;
      if (pa != null && t - pa >= 0 && t - pa < dur) {
        local = t - pa;
      } else if (t >= _flyFirst) {
        final l = (t - _flyFirst) % _flyEvery;
        if (l < dur) { local = l; }
      }
      if (local != null) { _flyby(c, s, t, id, local); }
    }
  }

  // Lumières sur les bords haut, gauche et droit. Rien en bas: la barre de navigation reste entièrement libre.
  void _bulbs(Canvas c, Size s, double t, int ql) {
    final cols = _bulbColors[id] ?? const [Colors.white];
    final gap = const [34.0, 48.0, 72.0][ql];
    final glow = ql == 0;
    var k = 0;
    void bulb(Offset o) {
      final tw = id == 'black_friday'
          ? (math.sin(t * 9 + k) > 0 ? 1.0 : 0.25)
          : (id == 'catastrophe' ? 0.55 + 0.25 * math.sin(t * 1.2 + k) : 0.5 + 0.5 * math.sin(t * 3.2 + k * 1.7));
      _bulb(c, o, cols[k % cols.length], tw, glow);
      k++;
    }
    final n = math.max(4, (s.width / gap).floor());
    final step = s.width / n;
    final wire = Path()..moveTo(0, 0);
    for (var i = 0; i < n; i++) { wire.quadraticBezierTo(step * i + step / 2, 14, step * (i + 1), 0); }
    if (id == 'noel') {
      c.drawPath(wire, _stroke(const Color(0xFF1B5E20).withOpacity(0.95), 7));
      c.drawPath(wire, _stroke(const Color(0xFF43A047).withOpacity(0.7), 3));
    }
    c.drawPath(wire, _stroke(const Color(0xFF263238).withOpacity(0.85), 1.3));
    for (var i = 0; i < n; i++) { bulb(Offset(step * i + step / 2, 8)); }
    final bottom = s.height - (navReserve > 0 ? navReserve + 6 : 16);
    final m = math.max(4, (bottom / gap).floor());
    final stepV = bottom / m;
    for (var i = 1; i < m; i++) { bulb(Offset(3, stepV * i)); bulb(Offset(s.width - 3, stepV * i)); }
  }

  void _top(Canvas c, Size s, double t) {
    final kind = _topDeco[id];
    if (kind == null) return;
    final n = math.max(4, (s.width / 34).floor());
    final step = s.width / n;
    switch (kind) {
      case 'garland':
        for (var i = 0; i < n; i += 3) { c.drawCircle(Offset(step * i + step / 2, 14), 3, _fill(const Color(0xFFD32F2F))); }
        break;
      case 'icicles':
        for (var i = 0; i < n * 2; i++) {
          final x = i * step / 2 + 6, hh = 10.0 + ((i * 7) % 5) * 5;
          c.drawPath(Path()..moveTo(x - 4, 0)..lineTo(x + 4, 0)..lineTo(x, hh + 12)..close(), _fill(const Color(0xFFB3E5FC).withOpacity(0.85)));
        }
        break;
      case 'bunting':
        final bc = _buntCols[id] ?? const [Color(0xFF00209F), Color(0xFFD21034)];
        for (var i = 0; i < n; i++) {
          final x = step * i + step / 2;
          c.drawPath(Path()..moveTo(x - 9, 10)..lineTo(x + 9, 10)..lineTo(x, 30 + math.sin(t * 2 + i) * 2)..close(), _fill(bc[i % bc.length]));
        }
        break;
      case 'hearts':
        for (var i = 0; i < n; i += 2) {
          final x = step * i + step / 2, len = 14.0 + (i % 4) * 6;
          c.drawLine(Offset(x, 9), Offset(x, 9 + len), _stroke(Colors.white.withOpacity(0.6), 1));
          _heart(c, Offset(x, 9 + len + 7), 14 + math.sin(t * 3 + i) * 2, i % 4 == 0 ? const Color(0xFFFF4081) : const Color(0xFFE91E63));
        }
        break;
      case 'leaves':
        const lc = [Color(0xFFEF6C00), Color(0xFFBF360C), Color(0xFFFFB300)];
        for (var i = 0; i < n; i++) { _leaf(c, Offset(step * i + step / 2, 18 + math.sin(t * 1.6 + i) * 2), 8, lc[i % 3], math.sin(t + i) * 0.5); }
        break;
      case 'web':
        _web(c, Offset.zero, 70, 1);
        _web(c, Offset(s.width, 0), 70, -1);
        _spider(c, Offset(s.width * 0.22, 6), 40 + math.sin(t * 0.9) * 22, 14);
        _spider(c, Offset(s.width * 0.78, 6), 30 + math.sin(t * 1.1 + 2) * 18, 12);
        break;
      case 'storm':
        _cloud(c, const Offset(40, 30), 56, const Color(0xFF37474F).withOpacity(0.8));
        _cloud(c, Offset(s.width - 40, 26), 50, const Color(0xFF455A64).withOpacity(0.8));
        if (math.sin(t * 6.0) > 0.86) { _bolt(c, const Offset(40, 44), 24, const Color(0xFFFFEE58)); }
        if (math.sin(t * 5.0 + 2) > 0.88) { _bolt(c, Offset(s.width - 40, 40), 22, const Color(0xFFFFEE58)); }
        break;
      case 'ribbon':
        _ribbon(c, const Offset(24, 20), 24);
        _ribbon(c, Offset(s.width - 24, 20), 24);
        break;
    }
  }

  // Neige posée sur le haut de la barre de navigation.
  void _snowGround(Canvas c, Size s) {
    final y = s.height - navReserve;
    final p = Path()..moveTo(0, y + 6);
    final n = math.max(4, (s.width / 44).floor());
    final st = s.width / n;
    for (var i = 0; i <= n; i++) { p.quadraticBezierTo(st * i - st / 2, y - 6 - (i % 2) * 4, st * i, y + 1); }
    p.lineTo(s.width, y + 8);
    p.lineTo(0, y + 8);
    p.close();
    c.drawPath(p, _fill(Colors.white.withOpacity(0.92)));
  }

  void _spotlights(Canvas c, Size s, double t) {
    for (var sg = 0; sg < 2; sg++) {
      final x0 = sg == 0 ? 0.0 : s.width;
      final ang = (sg == 0 ? 0.45 : -0.45) + math.sin(t * 0.6 + sg * 1.7) * 0.28;
      final len = s.height * 0.85;
      final ex = x0 + math.sin(ang) * len, ey = math.cos(ang) * len;
      final px = math.cos(ang) * len * 0.16, py = -math.sin(ang) * len * 0.16;
      final p = Path()..moveTo(x0, 0)..lineTo(ex + px, ey + py)..lineTo(ex - px, ey - py)..close();
      c.drawPath(p, _fill(Colors.white.withOpacity(0.07)));
    }
  }

  // Éclairs: lumière très brève et discrète, une fois toutes les 7 secondes.
  void _storm(Canvas c, Size s, double t) {
    final ph = t % 7.0;
    var a = 0.0;
    if (ph < 0.12) { a = 0.14 * (1 - ph / 0.12); } else if (ph > 0.3 && ph < 0.36) { a = 0.09 * (1 - (ph - 0.3) / 0.06); }
    if (a > 0) {
      c.drawRect(Offset.zero & s, _fill(Colors.white.withOpacity(a)));
      final cyc = (t / 7.0).floor();
      final bx = s.width * (0.2 + 0.6 * ((cyc * 37) % 100) / 100.0);
      _bolt(c, Offset(bx, 24), 100, Colors.white.withOpacity((a * 5).clamp(0.0, 0.8)));
    }
  }

  void _particles(Canvas c, Size s, double t, _PS sp, List<_Pt> pts, int ql) {
    final cnt = (pts.length * const [1.0, 0.6, 0.3][ql]).ceil();
    for (var pi = 0; pi < cnt; pi++) {
      final q = pts[pi];
      final col = sp.colors[q.ci % sp.colors.length];
      switch (sp.kind) {
        case 'snow': {
          final y = (q.y0 * s.height + t * sp.speed * q.spd) % (s.height + 20) - 10;
          final x = q.x0 * s.width + math.sin(t * 0.9 + q.ph) * q.sway;
          c.drawCircle(Offset(x, y), 1.6 + q.size * 1.8, _fill(col.withOpacity(0.55 + 0.4 * q.size.clamp(0.0, 1.0))));
          break;
        }
        case 'flake': {
          final y = (q.y0 * s.height + t * sp.speed * q.spd) % (s.height + 40) - 20;
          final x = q.x0 * s.width + math.sin(t * 0.7 + q.ph) * q.sway;
          _flake(c, Offset(x, y), 6 + q.size * 6, col.withOpacity(0.9), t * 0.5 + q.ph);
          break;
        }
        case 'petal': {
          final y = (q.y0 * s.height + t * sp.speed * q.spd) % (s.height + 30) - 15;
          final x = q.x0 * s.width + math.sin(t * 0.8 + q.ph) * q.sway * 1.4;
          _petal(c, Offset(x, y), 9 + q.size * 7, col.withOpacity(0.88), t * 1.1 + q.ph);
          break;
        }
        case 'heart': {
          final y = (q.y0 * s.height + t * sp.speed * q.spd) % (s.height + 30) - 15;
          final x = q.x0 * s.width + math.sin(t * 0.9 + q.ph) * q.sway;
          _heart(c, Offset(x, y), 9 + q.size * 8, col.withOpacity(0.9));
          break;
        }
        case 'confetti': {
          final y = (q.y0 * s.height + t * sp.speed * q.spd) % (s.height + 20) - 10;
          final x = q.x0 * s.width + math.sin(t * 1.1 + q.ph) * q.sway;
          c.save();
          c.translate(x, y);
          c.rotate(t * 1.8 + q.ph);
          c.scale(1.0, math.cos(t * 3 + q.ph).abs() + 0.15);
          c.drawRect(Rect.fromCenter(center: Offset.zero, width: 4 + q.size * 4, height: 7 + q.size * 4), _fill(col));
          c.restore();
          break;
        }
        case 'leaf': {
          final y = (q.y0 * s.height + t * sp.speed * q.spd) % (s.height + 30) - 15;
          final x = q.x0 * s.width + math.sin(t * 0.8 + q.ph) * q.sway * 1.5;
          _leaf(c, Offset(x, y), 7 + q.size * 5, col, math.sin(t * 1.3 + q.ph) * 1.1);
          break;
        }
        case 'tag': {
          final y = (q.y0 * s.height + t * sp.speed * q.spd) % (s.height + 40) - 20;
          final x = q.x0 * s.width + math.sin(t * 0.9 + q.ph) * q.sway;
          _tag(c, Offset(x, y), 26 + q.size * 12, col, q.ci.isEven ? '-50%' : '%', math.sin(t * 1.5 + q.ph) * 0.5);
          break;
        }
        case 'ember': {
          final y = s.height - ((q.y0 * s.height + t * (-sp.speed) * q.spd) % (s.height + 20)) + 10;
          final x = q.x0 * s.width + math.sin(t * 1.2 + q.ph) * q.sway;
          c.drawCircle(Offset(x, y), 1.4 + q.size, _fill(col.withOpacity(0.35 + 0.4 * math.sin(t * 4 + q.ph).abs())));
          break;
        }
        case 'bubble': {
          final y = s.height - ((q.y0 * s.height + t * (-sp.speed) * q.spd) % (s.height + 20)) + 10;
          final x = q.x0 * s.width + math.sin(t * 1.0 + q.ph) * q.sway;
          final r = 3 + q.size * 5;
          c.drawCircle(Offset(x, y), r, _stroke(col.withOpacity(0.7), 1.3));
          c.drawCircle(Offset(x - r * 0.3, y - r * 0.3), r * 0.2, _fill(Colors.white.withOpacity(0.7)));
          break;
        }
        case 'sparkle': {
          final a = math.pow(math.sin(t * 1.6 + q.ph), 2).toDouble();
          if (a > 0.05) { _star(c, Offset(q.x0 * s.width, q.y0 * s.height), 3 + q.size * 5, col.withOpacity(a), t); }
          break;
        }
        case 'bat': {
          final x = (q.x0 * s.width + t * sp.speed * q.spd) % (s.width + 100) - 50;
          final y = q.y0 * s.height * 0.65 + math.sin(t * 1.5 + q.ph) * 22;
          _bat(c, Offset(x, y), 10 + q.size * 8, math.sin(t * 12 + q.ph));
          break;
        }
        case 'butterfly': {
          final x = (q.x0 * s.width + t * 14 * q.spd) % (s.width + 60) - 30;
          final y = q.y0 * s.height * 0.8 + math.sin(t * 1.3 + q.ph) * 40;
          final fl = math.sin(t * 14 + q.ph).abs();
          for (final sg in [-1.0, 1.0]) {
            c.drawOval(Rect.fromCenter(center: Offset(x + sg * 6 * fl, y - 3), width: 13 * fl + 2, height: 13), _fill(col.withOpacity(0.9)));
            c.drawOval(Rect.fromCenter(center: Offset(x + sg * 4 * fl, y + 6), width: 9 * fl + 2, height: 9), _fill(col.withOpacity(0.7)));
          }
          c.drawLine(Offset(x, y - 7), Offset(x, y + 9), _stroke(const Color(0xFF4E342E), 1.8));
          break;
        }
        case 'rain': {
          final y = (q.y0 * s.height + t * sp.speed * q.spd) % (s.height + 30) - 15;
          final x = (q.x0 * s.width - y * 0.25) % s.width;
          c.drawLine(Offset(x, y), Offset(x - 3, y + 10 + q.size * 8), _stroke(col.withOpacity(0.5), 1.2));
          break;
        }
        case 'wind': {
          final x = (q.x0 * s.width + t * sp.speed * q.spd) % (s.width + 160) - 80;
          final y = q.y0 * s.height;
          c.drawLine(Offset(x, y), Offset(x + 40 + q.size * 30, y + 3), _stroke(col.withOpacity(0.22), 1.4));
          break;
        }
        case 'ballfall': {
          final y = (q.y0 * s.height + t * sp.speed * q.spd) % (s.height + 40) - 20;
          final x = q.x0 * s.width + math.sin(t * 0.7 + q.ph) * q.sway;
          final r = 8 + q.size * 6;
          if (q.ci.isEven) { _ball(c, Offset(x, y), r, t * 2 + q.ph); } else { _basket(c, Offset(x, y), r, t * 2 + q.ph); }
          break;
        }
      }
    }
  }

  // Scènes posées sur la barre de navigation (uniquement quand elle est visible), jamais devant ses boutons.
  void _scene(Canvas c, Size s, double t) {
    final w = s.width;
    final b = s.height - navReserve + 2;
    final bounce = math.sin(t * 4).abs() * 24;
    switch (id) {
      case 'noel':
        _tree(c, Offset(34, b), 62, t);
        _snowman(c, Offset(80, b), 44);
        _house(c, Offset(w - 74, b), 38);
        _gift(c, Offset(w - 32, b), 24, const Color(0xFF1E88E5), const Color(0xFFFFEE58));
        _gift(c, Offset(w - 20, b - 24), 16, const Color(0xFFE53935), Colors.white);
        break;
      case 'hiver':
        _tree(c, Offset(34, b), 58, t);
        _snowman(c, Offset(w - 38, b), 50);
        break;
      case 'halloween':
        _pumpkin(c, Offset(30, b), 38, t);
        _cauldron(c, Offset(82, b), 42, t);
        _potion(c, Offset(w - 84, b), 28, const Color(0xFFAA00FF));
        _potion(c, Offset(w - 60, b), 22, const Color(0xFF76FF03));
        _pumpkin(c, Offset(w - 28, b), 34, t + 1);
        break;
      case 'saint_valentin':
        _balloonHeart(c, Offset(24, b), 18, const Color(0xFFFF4081), t, 0);
        _balloonHeart(c, Offset(52, b), 14, const Color(0xFFE91E63), t, 1.5);
        _balloonHeart(c, Offset(w - 24, b), 18, const Color(0xFFFF1744), t, 3);
        _balloonHeart(c, Offset(w - 52, b), 14, const Color(0xFFFF80AB), t, 4.5);
        break;
      case 'paques':
        _bunny(c, Offset(34, b), 50, t);
        _egg(c, Offset(74, b - 11), 20, const Color(0xFFF48FB1), Colors.white);
        _egg(c, Offset(92, b - 9), 16, const Color(0xFF81D4FA), Colors.white);
        _tulip(c, Offset(w - 70, b), 36, const Color(0xFFE91E63), t, 0);
        _tulip(c, Offset(w - 48, b), 46, const Color(0xFFFFC107), t, 1);
        _tulip(c, Offset(w - 26, b), 40, const Color(0xFFAB47BC), t, 2);
        break;
      case 'printemps':
        for (var i = 0; i < 3; i++) { _tulip(c, Offset(20 + i * 22, b), 32 + i * 6, [const Color(0xFFE91E63), const Color(0xFFFFC107), const Color(0xFFFF7043)][i], t, i.toDouble()); }
        for (var i = 0; i < 3; i++) { _daisy(c, Offset(w - 22 - i * 22, b), 30 + i * 6, t, i + 3.0); }
        break;
      case 'ete':
        _sun(c, Offset(w - 42, 70), 20, t);
        _palm(c, Offset(34, b), 60, t);
        break;
      case 'automne':
        _pumpkin(c, Offset(30, b), 34, t);
        _leaf(c, Offset(66, b - 6), 10, const Color(0xFFD84315), 0.6);
        _leaf(c, Offset(w - 54, b - 6), 10, const Color(0xFFFFA000), -0.5);
        _pumpkin(c, Offset(w - 28, b), 30, t + 2);
        break;
      case 'thanksgiving':
        _pumpkin(c, Offset(30, b), 36, t);
        _pumpkin(c, Offset(64, b), 26, t + 1);
        _leaf(c, Offset(w - 34, b - 8), 12, const Color(0xFFEF6C00), 0.4);
        _leaf(c, Offset(w - 58, b - 6), 10, const Color(0xFFBF360C), -0.6);
        break;
      case 'reveillon':
      case 'nouvel_an':
        _balloon(c, Offset(24, b), 18, const Color(0xFFFFD54F), t, 0);
        _balloon(c, Offset(50, b), 14, const Color(0xFFE040FB), t, 2);
        _balloon(c, Offset(w - 24, b), 18, const Color(0xFF40C4FF), t, 1);
        _balloon(c, Offset(w - 50, b), 14, const Color(0xFFFF80AB), t, 3);
        break;
      case 'drapeau':
        _flag(c, Offset(24, b), 50, t);
        _flag(c, Offset(w - 58, b), 50, t + 1);
        break;
      case 'black_friday':
        _tag(c, Offset(46, b - 20), 62, const Color(0xFFE53935), '-70%', -0.2 + math.sin(t * 2) * 0.05);
        _tag(c, Offset(w - 46, b - 20), 62, const Color(0xFFFFC107), 'SOLDES', 0.2 + math.sin(t * 2 + 1) * 0.05);
        break;
      case 'sport':
        _ball(c, Offset(26, b - 14 - bounce), 13, t * 3);
        _basket(c, Offset(54, b - 14 - math.sin(t * 4 + 1.5).abs() * 24), 13, t * 3);
        _trophy(c, Offset(w - 32, b), 42, t);
        break;
      case 'champion':
        _trophy(c, Offset(38, b), 62, t);
        _medal(c, Offset(w - 34, b - 18), 16, t);
        break;
      case 'mondial':
        _ball(c, Offset(28, b - 16 - bounce), 15, t * 3);
        _ball(c, Offset(60, b - 12 - math.sin(t * 4 + 1).abs() * 18), 11, -t * 3);
        _trophy(c, Offset(w - 34, b), 56, t);
        break;
      case 'championnat':
        _trophy(c, Offset(36, b), 56, t);
        _ball(c, Offset(w - 30, b - 14 - bounce), 14, t * 3);
        break;
      case 'catastrophe':
        _candle(c, Offset(20, b), 38, t, 0);
        _candle(c, Offset(40, b), 28, t, 1.3);
        _candle(c, Offset(60, b), 34, t, 2.1);
        _candle(c, Offset(w - 60, b), 34, t, 3.4);
        _candle(c, Offset(w - 40, b), 28, t, 4.2);
        _candle(c, Offset(w - 20, b), 38, t, 5.0);
        break;
    }
  }
}

// ------------------------------------------------------------------ superposition plein écran
class SeasonalOverlay extends ConsumerStatefulWidget {
  final Widget child;
  const SeasonalOverlay({super.key, required this.child});
  @override
  ConsumerState<SeasonalOverlay> createState() => _SeasonalOverlayState();
}

class _SeasonalOverlayState extends ConsumerState<SeasonalOverlay> {
  final AmbientAudio _audio = createAmbientAudio();
  final math.Random _rnd = math.Random();
  String? _curId;
  Timer? _saveTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) _syncMusic(); });
    _saveTimer = Timer.periodic(const Duration(seconds: 3), (_) => _savePos());
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    _savePos();
    _audio.dispose();
    super.dispose();
  }

  /// Mémorise la piste et la position (sur cet appareil) pour reprendre exactement là où l'écoute s'est arrêtée.
  void _savePos() {
    final id = _curId;
    if (id == null || _audio.url == null) return;
    try {
      final pr = ref.read(prefsProvider);
      pr.setString('music_last_id', id);
      pr.setDouble('music_last_pos', _audio.position);
      sessionSet('music_at', '${DateTime.now().millisecondsSinceEpoch}');
    } catch (_) {}
  }

  List<Map<String, dynamic>> _tracks() => ref.read(activeMusicProvider).valueOrNull ?? const <Map<String, dynamic>>[];

  void _syncMusic() {
    final on = ref.read(musicEnabledProvider);
    final tracks = _tracks();
    if (!on || tracks.isEmpty) { _audio.stop(); _curId = null; return; }
    final cur = tracks.where((t) => s(t['id']) == _curId).toList();
    if (cur.isNotEmpty && _audio.url != null) {
      // la piste en cours est toujours active: aucune coupure, on ajuste seulement le volume
      _audio.setVolume(n(cur.first['volume']).toDouble());
      _audio.retry();
      return;
    }
    final pr = ref.read(prefsProvider);
    final lastId = pr.getString('music_last_id');
    // Nouveau lancement: depuis le début. Reprise seulement au retour d'une action (même onglet, moins de 5 minutes).
    final at = int.tryParse(sessionGet('music_at') ?? '') ?? 0;
    final back = DateTime.now().millisecondsSinceEpoch - at < 5 * 60 * 1000;
    final lastPos = back ? (pr.getDouble('music_last_pos') ?? 0.0) : 0.0;
    final resume = tracks.where((t) => s(t['id']) == lastId).toList();
    if (back && resume.isNotEmpty) { _start(resume.first, startAt: lastPos); return; }
    final i = ref.read(musicModeProvider) == 'random' ? _rnd.nextInt(tracks.length) : 0;
    _start(tracks[i]);
  }

  void _start(Map<String, dynamic> t, {double startAt = 0, bool restart = false}) {
    _curId = s(t['id']);
    _audio.play(musicUrl(s(t['storage_path'])), n(t['volume']).toDouble(), startAt: startAt, restart: restart, onEnded: _next);
  }

  /// Piste suivante: dans l'ordre ou au hasard selon le choix de l'administrateur.
  void _next() {
    final tracks = _tracks();
    if (tracks.isEmpty || !ref.read(musicEnabledProvider)) { _audio.stop(); _curId = null; return; }
    final idx = tracks.indexWhere((t) => s(t['id']) == _curId);
    var ni = 0;
    if (tracks.length > 1) {
      if (ref.read(musicModeProvider) == 'random') {
        ni = _rnd.nextInt(tracks.length);
        if (ni == idx) { ni = (ni + 1) % tracks.length; }
      } else {
        ni = (idx + 1) % tracks.length;
      }
    }
    try { ref.read(prefsProvider).setDouble('music_last_pos', 0.0); } catch (_) {}
    _start(tracks[ni], restart: tracks.length == 1);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AsyncValue<List<Map<String, dynamic>>>>(activeMusicProvider, (prev, next) => _syncMusic());
    ref.listen<bool>(musicEnabledProvider, (prev, next) => _syncMusic());
    final id = ref.watch(seasonalEventProvider)?.id;
    final on = ref.watch(fxEnabledProvider);
    final reduce = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _audio.retry(),
      child: Stack(fit: StackFit.expand, children: [
        widget.child,
        if (id != null && on && !reduce && _bulbColors.containsKey(id)) Positioned.fill(child: IgnorePointer(child: RepaintBoundary(child: _FxLayer(key: ValueKey(id), id: id)))),
      ]),
    );
  }
}

class _FxLayer extends ConsumerStatefulWidget {
  final String id;
  const _FxLayer({super.key, required this.id});
  @override
  ConsumerState<_FxLayer> createState() => _FxLayerState();
}

class _FxLayerState extends ConsumerState<_FxLayer> with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final ValueNotifier<double> _clock = ValueNotifier<double>(0);
  final ValueNotifier<int> _quality = ValueNotifier<int>(0);
  final _Sched _sched = _Sched();
  late final List<_PS> _specList = _specs[widget.id] ?? const <_PS>[];
  late final List<List<_Pt>> _groups = [for (var i = 0; i < _specList.length; i++) _makePoints(_specList[i].n, 100 + i * 17)];
  double _last = 0, _prevTick = 0, _ema = 0.016, _slowFor = 0;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker((d) {
      final sec = d.inMicroseconds / 1000000.0;
      final dt = sec - _prevTick;
      _prevTick = sec;
      // Qualité adaptative: si l'appareil est lent (moins de ~22 images/s pendant 2 s), on allège automatiquement les effets.
      if (dt > 0 && dt < 1.0) {
        _ema = _ema * 0.92 + dt * 0.08;
        if (_ema > 0.045 && _quality.value < 2) {
          _slowFor += dt;
          if (_slowFor > 2.0) { _quality.value = _quality.value + 1; _slowFor = 0; _ema = 0.03; }
        } else {
          _slowFor = 0;
        }
      }
      if (sec - _last >= (_quality.value == 0 ? 0.033 : 0.05)) { _last = sec; _clock.value = sec; }
    })..start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _clock.dispose();
    _quality.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<int>(fxPreviewProvider, (prev, next) { _sched.previewAt = _clock.value; });
    final reserve = ref.watch(navReserveProvider);
    return CustomPaint(size: Size.infinite, willChange: true, painter: _FxPainter(widget.id, _clock, _quality, _groups, _specList, _sched, reserve));
  }
}

// ------------------------------------------------------------------ ornements sur les boutons et les cartes
class _OrnamentPainter extends CustomPainter {
  final String id;
  _OrnamentPainter(this.id);
  @override
  void paint(Canvas c, Size s) {
    final o = Offset(s.width / 2, s.height / 2);
    final r = math.min(s.width, s.height) / 2;
    switch (id) {
      case 'noel':
        c.drawOval(Rect.fromCenter(center: o.translate(-r * 0.35, 0), width: r * 1.1, height: r * 0.55), _fill(const Color(0xFF2E7D32)));
        c.drawOval(Rect.fromCenter(center: o.translate(r * 0.35, 0), width: r * 1.1, height: r * 0.55), _fill(const Color(0xFF388E3C)));
        for (var i = 0; i < 3; i++) { c.drawCircle(o.translate((i - 1) * r * 0.28, r * 0.28), r * 0.2, _fill(const Color(0xFFD32F2F))); }
        break;
      case 'hiver':
        _flake(c, o, r * 0.9, const Color(0xFF81D4FA), 0);
        break;
      case 'halloween':
      case 'thanksgiving':
      case 'automne':
        if (id == 'automne') { _leaf(c, o, r * 0.85, const Color(0xFFE65100), 0.5); } else { _pumpkin(c, Offset(o.dx, o.dy + r * 0.8), r * 1.9, 0); }
        break;
      case 'saint_valentin':
        _heart(c, o, r * 1.6, const Color(0xFFFF4081));
        break;
      case 'paques':
        _egg(c, o, r * 1.8, const Color(0xFFF48FB1), Colors.white);
        break;
      case 'printemps':
        for (var i = 0; i < 5; i++) { _petal(c, o.translate(math.cos(i * 1.2566) * r * 0.42, math.sin(i * 1.2566) * r * 0.42), r * 0.8, const Color(0xFFF48FB1), i * 1.2566 + 1.57); }
        c.drawCircle(o, r * 0.2, _fill(const Color(0xFFFFC107)));
        break;
      case 'ete':
        _sun(c, o, r * 0.45, 0);
        break;
      case 'reveillon':
      case 'nouvel_an':
        _star(c, o, r * 0.95, const Color(0xFFFFD54F));
        break;
      case 'black_friday':
        _tag(c, o, r * 2.0, const Color(0xFFE53935), '%', -0.3);
        break;
      case 'sport':
      case 'mondial':
        _ball(c, o, r * 0.9, 0);
        break;
      case 'champion':
      case 'championnat':
        _trophy(c, Offset(o.dx, o.dy + r * 0.95), r * 1.9, 0);
        break;
      case 'tempete':
        _cloud(c, o.translate(0, -r * 0.15), r * 1.5, const Color(0xFF607D8B));
        _bolt(c, o.translate(0, r * 0.05), r * 0.95, const Color(0xFFFFEE58));
        break;
      case 'catastrophe':
        _candle(c, Offset(o.dx, o.dy + r), r * 1.9, 0, 0);
        break;
      case 'drapeau':
        c.drawRect(Rect.fromCenter(center: o.translate(0, -r * 0.22), width: r * 1.7, height: r * 0.7), _fill(const Color(0xFF00209F)));
        c.drawRect(Rect.fromCenter(center: o.translate(0, r * 0.48), width: r * 1.7, height: r * 0.7), _fill(const Color(0xFFD21034)));
        break;
    }
  }
  @override
  bool shouldRepaint(covariant _OrnamentPainter old) => old.id != id;
}

/// Petite icône vectorielle de l'ambiance (bandeau d'accueil, admin).
class OrnamentIcon extends StatelessWidget {
  final String id;
  final double size;
  const OrnamentIcon(this.id, {super.key, this.size = 30});
  @override
  Widget build(BuildContext context) => SizedBox(width: size, height: size, child: CustomPaint(painter: _OrnamentPainter(id)));
}

class _CapPainter extends CustomPainter {
  @override
  void paint(Canvas c, Size s) {
    final p = _fill(Colors.white.withOpacity(0.95));
    final n = math.max(3, (s.width / 22).floor());
    final st = s.width / n;
    for (var i = 0; i < n; i++) { c.drawCircle(Offset(st * i + st / 2, 7 + (i % 3) * 1.5), 5.5 + (i % 2) * 1.5, p); }
    c.drawRect(Rect.fromLTWH(0, 6, s.width, 5), p);
    for (var i = 1; i < n; i += 2) { c.drawOval(Rect.fromCenter(center: Offset(st * i, 14 + (i % 3) * 2), width: 4, height: 7 + (i % 3) * 2), p); }
  }
  @override
  bool shouldRepaint(covariant CustomPainter old) => false;
}

/// Ajoute, selon l'ambiance, de la neige sur le haut du widget et/ou un petit ornement sur un coin.
/// La structure (Stack + enfant en premier) est toujours la même pour ne jamais perdre l'état de l'enfant.
class SeasonalAdorn extends ConsumerWidget {
  final Widget child;
  final bool badge;
  final bool badgeRight;
  final bool snowCap;
  const SeasonalAdorn({super.key, required this.child, this.badge = false, this.badgeRight = false, this.snowCap = true});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = ref.watch(seasonalEventProvider)?.id;
    final on = ref.watch(fxEnabledProvider);
    return Stack(fit: StackFit.passthrough, clipBehavior: Clip.none, children: [
      child,
      if (on && id != null && snowCap && _snowy.contains(id)) Positioned(left: 10, right: 10, top: -6, height: 18, child: IgnorePointer(child: CustomPaint(painter: _CapPainter()))),
      if (on && id != null && badge && _bulbColors.containsKey(id)) Positioned(top: -10, left: badgeRight ? null : 12, right: badgeRight ? 12 : null, width: 26, height: 26, child: IgnorePointer(child: CustomPaint(painter: _OrnamentPainter(id)))),
    ]);
  }
}
