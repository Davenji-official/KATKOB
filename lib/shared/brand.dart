import 'seasonal_fx.dart';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/api.dart';
import '../core/providers.dart';
import '../core/theme.dart';

// ---------- Logo officiel KATKOB (PNG transparent, lisible sur tous les styles) ----------
class KLogo extends ConsumerWidget {
  final double height;
  const KLogo({super.key, this.height = 40});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final url = ((ref.watch(brandingP).valueOrNull?['branding'] as Map?)?['logo_url'] ?? '').toString();
    final asset = Image.asset('assets/images/logo.png', height: height, fit: BoxFit.contain, filterQuality: FilterQuality.high);
    if (url.isEmpty) return asset;
    return Image.network(url, height: height, fit: BoxFit.contain, errorBuilder: (_, __, ___) => asset);
  }
}

// ---------- Avatar avec photo de profil ----------
class KAvatar extends ConsumerWidget {
  final String? url;
  final String name;
  final double radius;
  const KAvatar({super.key, this.url, required this.name, this.radius = 24});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    final hasUrl = url != null && url!.isNotEmpty;
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(shape: BoxShape.circle, gradient: LinearGradient(colors: [p.primary, p.accent])),
      child: CircleAvatar(
        radius: radius, backgroundColor: p.surface2,
        backgroundImage: hasUrl ? NetworkImage(url!) : null,
        onBackgroundImageError: hasUrl ? (_, __) {} : null,
        child: hasUrl ? null : Text(name.trim().isEmpty ? 'K' : name.trim()[0].toUpperCase(), style: TextStyle(color: p.primary, fontWeight: FontWeight.w800, fontSize: radius * .85)),
      ),
    );
  }
}

// ---------- Message d'accueil selon l'heure et l'absence ----------
class Greeting {
  final String title, subtitle;
  const Greeting(this.title, this.subtitle);
}

Greeting greetingFor(DateTime now, String name, int absenceDays, String lang) {
  final h = now.hour;
  final nm = name.trim();
  String w(String base) => nm.isEmpty ? base : '$base, $nm';
  const fr = {
    'night': ['Encore debout', 'Reposez-vous bien : vos fonds restent protégés.'], 'early': ['Très tôt aujourd\'hui', 'Belle journée en perspective.'],
    'morning': ['Bonjour', 'Excellente matinée !'], 'noon': ['Bon midi', 'Bon appétit !'], 'after': ['Bon après-midi', 'Votre argent travaille avec vous.'],
    'eve': ['Bonsoir', 'Faisons le point sur votre journée.'], 'late': ['Bonne soirée', 'Il se fait tard : pensez à vous reposer.'],
    'a3': ['Content de vous revoir', 'Voici où en sont vos finances.'], 'a7': ['Bon retour', 'Vous nous avez manqué ({d} jours).'], 'a30': ['Ça fait longtemps', 'Heureux de vous retrouver après {d} jours.'],
  };
  const ht = {
    'night': ['Ou toujou reveye', 'Repoze byen : lajan w an sekirite.'], 'early': ['Byen bonè jodi a', 'Bèl jounen ap tann ou.'],
    'morning': ['Bonjou', 'Bon maten !'], 'noon': ['Bon midi', 'Bon apeti !'], 'after': ['Bon apremidi', 'Lajan w ap travay pou ou.'],
    'eve': ['Bonswa', 'Ann gade jan jounen w pase.'], 'late': ['Bon swa', 'Li ta deja : pran repo.'],
    'a3': ['Kontan wè w ankò', 'Men kote finans ou yo ye.'], 'a7': ['Byen retounen', 'Ou te manke nou ({d} jou).'], 'a30': ['Sa fè lontan', 'Kontan jwenn ou apre {d} jou.'],
  };
  const en = {
    'night': ['Still up', 'Rest well — your funds stay protected.'], 'early': ['Early start today', 'A great day ahead.'],
    'morning': ['Good morning', 'Have a wonderful morning!'], 'noon': ['Good noon', 'Enjoy your meal!'], 'after': ['Good afternoon', 'Your money works with you.'],
    'eve': ['Good evening', 'Let\'s review your day.'], 'late': ['Good evening', 'It\'s getting late — get some rest.'],
    'a3': ['Great to see you again', 'Here is where your finances stand.'], 'a7': ['Welcome back', 'We missed you ({d} days).'], 'a30': ['It\'s been a while', 'Glad to see you after {d} days.'],
  };
  final m = lang == 'ht' ? ht : lang == 'en' ? en : fr;
  String key;
  if (absenceDays >= 30) { key = 'a30'; }
  else if (absenceDays >= 7) { key = 'a7'; }
  else if (absenceDays >= 3) { key = 'a3'; }
  else if (h < 4) { key = 'night'; }
  else if (h < 6) { key = 'early'; }
  else if (h < 12) { key = 'morning'; }
  else if (h < 14) { key = 'noon'; }
  else if (h < 18) { key = 'after'; }
  else if (h < 22) { key = 'eve'; }
  else { key = 'late'; }
  final v = m[key]!;
  return Greeting(w(v[0]), v[1].replaceAll('{d}', '$absenceDays'));
}

// ---------- Nouveau design de carte (verre sombre + forme dégradée), adapté à chaque style ----------
class CardLook {
  final List<Color> front;
  final Color frontText, back, backText;
  const CardLook(this.front, this.frontText, this.back, this.backText);
}

CardLook cardLook(KPalette p) {
  final lum = p.card.first.computeLuminance();
  final dark = lum < 0.1;
  final front = dark ? [p.primary, Color.lerp(p.primary, Colors.white, .35)!, Color.lerp(p.primary, p.accent, .35)!] : [p.card.first, p.card.length > 2 ? p.card[2] : p.card.last, p.card.length > 1 ? p.card[1] : p.card.last];
  final frontText = dark ? p.onPrimary : p.cardText;
  final back = p.dark ? Color.lerp(p.surface2, Colors.black, .35)! : const Color(0xFF23252B);
  return CardLook(front, frontText, back, Colors.white);
}

Path _roundedPoly(List<Offset> pts, double r) {
  final path = Path();
  final n = pts.length;
  for (var i = 0; i < n; i++) {
    final p0 = pts[(i - 1 + n) % n], p1 = pts[i], p2 = pts[(i + 1) % n];
    final v1 = p0 - p1, v2 = p2 - p1;
    final l1 = v1.distance, l2 = v2.distance;
    final rr = math.min(r, math.min(l1, l2) / 2);
    final a = p1 + (v1 / l1) * rr;
    final b = p1 + (v2 / l2) * rr;
    if (i == 0) { path.moveTo(a.dx, a.dy); } else { path.lineTo(a.dx, a.dy); }
    path.quadraticBezierTo(p1.dx, p1.dy, b.dx, b.dy);
  }
  path.close();
  return path;
}

class _FrontPainter extends CustomPainter {
  final List<Color> colors;
  final Color glow;
  _FrontPainter(this.colors, this.glow);
  @override
  void paint(Canvas c, Size s) {
    final path = _roundedPoly([Offset.zero, Offset(s.width, 0), Offset(s.width * .78, s.height), Offset(0, s.height)], 30);
    c.drawPath(path.shift(const Offset(0, 8)), Paint()..color = glow.withAlpha(110)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 22));
    c.drawPath(path, Paint()..shader = LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: colors).createShader(Offset.zero & s));
    c.drawPath(path, Paint()..style = PaintingStyle.stroke..strokeWidth = 1.2..color = Colors.white.withAlpha(90));
  }
  @override
  bool shouldRepaint(covariant _FrontPainter o) => o.colors != colors;
}

class BrandMark extends StatelessWidget {
  final String brand;
  final Color color;
  const BrandMark(this.brand, this.color, {super.key});
  @override
  Widget build(BuildContext context) {
    if (brand == 'mastercard') {
      return SizedBox(width: 46, height: 28, child: Stack(children: [
        Positioned(left: 0, child: CircleAvatar(radius: 14, backgroundColor: const Color(0xFFEB001B).withAlpha(230))),
        Positioned(right: 0, child: CircleAvatar(radius: 14, backgroundColor: const Color(0xFFF79E1B).withAlpha(220))),
      ]));
    }
    return Text('VISA', style: TextStyle(color: color, fontSize: 28, fontWeight: FontWeight.w900, fontStyle: FontStyle.italic, letterSpacing: -1));
  }
}

class KatkobCard extends ConsumerWidget {
  final String label, name, brand, expiry, currency;
  final num amount;
  final String? status;
  final double height;
  final List<Widget> footer;
  final Widget? mark;
  const KatkobCard({super.key, this.mark, required this.label, required this.amount, required this.currency, required this.name, this.brand = 'visa', this.expiry = '', this.status, this.height = 210, this.footer = const []});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    final look = cardLook(p);
    final whole = amount.truncate();
    final cents = ((amount - whole) * 100).round().toString().padLeft(2, '0');
    final grouped = whole.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (m) => ',');
    final sym = currency == 'USD' ? r'$' : 'G ';
    return SeasonalAdorn(badge: true, badgeRight: true, child: SizedBox(
      height: height,
      child: LayoutBuilder(builder: (ctx, bc) {
        final w = bc.maxWidth;
        return Stack(children: [
          // carte arrière en verre sombre
          Positioned(left: w * .05, right: 0, top: height * .13, bottom: 0, child: Container(
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(30), color: look.back, border: Border.all(color: Colors.white.withAlpha(28)),
              gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [look.back.withAlpha(255), Color.lerp(look.back, Colors.white, .06)!])),
            padding: const EdgeInsets.fromLTRB(0, 14, 18, 14),
            child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
              Column(mainAxisAlignment: MainAxisAlignment.spaceBetween, crossAxisAlignment: CrossAxisAlignment.end, children: [
                const KLogo(height: 24),
                Text(expiry.isEmpty ? (status ?? '') : expiry, style: TextStyle(color: look.backText.withAlpha(170), fontSize: 15, letterSpacing: 1)),
                mark ?? BrandMark(brand, look.backText),
              ]),
            ]),
          )),
          // forme avant dégradée
          Positioned(left: 0, top: 0, bottom: height * .08, width: w * .66, child: CustomPaint(
            painter: _FrontPainter(look.front, look.front.first),
            child: Padding(padding: const EdgeInsets.fromLTRB(20, 18, 18, 16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: RichText(text: TextSpan(children: [
                TextSpan(text: sym, style: TextStyle(color: look.frontText, fontSize: 22, fontWeight: FontWeight.w700)),
                TextSpan(text: grouped, style: TextStyle(color: look.frontText, fontSize: 36, fontWeight: FontWeight.w800, letterSpacing: -1)),
                TextSpan(text: '.$cents', style: TextStyle(color: look.frontText.withAlpha(130), fontSize: 22, fontWeight: FontWeight.w700)),
              ]))),
              Text(label, style: TextStyle(color: look.frontText.withAlpha(170), fontSize: 12)),
              const Spacer(),
              ...footer,
              Text(name.isEmpty ? 'KATKOB' : name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: look.frontText, fontSize: 15, fontWeight: FontWeight.w600)),
            ])),
          )),
        ]);
      }),
    ));
  }
}
