import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../shared/seasonal_data.dart';

/// Carte retournable au doigt: elle reste exactement à l'angle où on la lâche. Double toucher: retournement complet.
class FlipCard extends StatefulWidget {
  final Widget front, back;
  const FlipCard({super.key, required this.front, required this.back});
  @override
  State<FlipCard> createState() => _FlipCardState();
}

class _FlipCardState extends State<FlipCard> with SingleTickerProviderStateMixin {
  late final AnimationController angle = AnimationController.unbounded(vsync: this);

  @override
  void dispose() {
    angle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
        onHorizontalDragStart: (_) => angle.stop(),
        onHorizontalDragUpdate: (d) => angle.value += d.delta.dx / (context.size?.width ?? 300) * math.pi,
        onDoubleTap: () => angle.animateTo(((angle.value / math.pi).round() + 1) * math.pi, duration: const Duration(milliseconds: 650), curve: Curves.easeInOut),
        child: AnimatedBuilder(
          animation: angle,
          builder: (_, __) {
            final a = angle.value;
            final backSide = math.cos(a) < 0;
            return Transform(
              alignment: Alignment.center,
              transform: Matrix4.identity()..setEntry(3, 2, 0.0012)..rotateY(a),
              child: Stack(children: [
                // Les deux faces gardent leur état; seule la face visible est dessinée.
                Visibility(visible: !backSide, maintainState: true, maintainSize: true, maintainAnimation: true, child: widget.front),
                if (backSide) Positioned.fill(child: Transform(alignment: Alignment.center, transform: Matrix4.rotationY(math.pi), child: widget.back)),
                // Reflet qui glisse avec l'inclinaison.
                Positioned.fill(child: IgnorePointer(child: DecoratedBox(decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(22),
                  gradient: LinearGradient(begin: Alignment(-1 + 2 * math.sin(a), -1), end: const Alignment(1, 1), colors: [Colors.white.withOpacity(.18 * math.sin(a).abs()), Colors.transparent]),
                )))),
              ]),
            );
          },
        ),
      );
}

BoxDecoration cardSkin(SeasonalEvent? e) {
  const night = Color(0xFF0C0F1D);
  return BoxDecoration(
    borderRadius: BorderRadius.circular(22),
    gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: e == null
        ? const [Color(0xFF232A45), night]
        : [Color.lerp(e.primary, night, .45)!, Color.lerp(e.accent, night, .7)!, night]),
    boxShadow: const [BoxShadow(color: Color(0x55000000), blurRadius: 18, offset: Offset(0, 8))],
    border: Border.all(color: (e?.accent ?? Colors.white).withOpacity(.35)),
  );
}

/// Motif discret: arcs fins, et étoiles de givre pendant les fêtes de fin d'année.
class CardPattern extends CustomPainter {
  final SeasonalEvent? e;
  CardPattern(this.e);
  @override
  void paint(Canvas c, Size s) {
    final p = Paint()..style = PaintingStyle.stroke..strokeWidth = .8..color = Colors.white.withOpacity(.09);
    for (var i = 1; i <= 6; i++) {
      c.drawCircle(Offset(s.width * 1.02, -s.height * .1), i * 34.0, p);
    }
    if (e == null) return;
    final r = math.Random(7);
    final winter = const ['noel', 'reveillon', 'nouvel_an'].contains(e!.id);
    p.color = e!.accent.withOpacity(.4);
    for (var i = 0; i < 14; i++) {
      final o = Offset(r.nextDouble() * s.width, r.nextDouble() * s.height);
      final size = 2 + r.nextDouble() * 4;
      for (var k = 0; k < (winter ? 3 : 2); k++) {
        final d = Offset.fromDirection(k * math.pi / (winter ? 3 : 2), size);
        c.drawLine(o - d, o + d, p);
      }
    }
  }
  @override
  bool shouldRepaint(CardPattern old) => old.e != e;
}

class CardBack extends StatelessWidget {
  final SeasonalEvent? event;
  final String holder, last4, cvv;
  const CardBack({super.key, required this.event, required this.holder, required this.last4, required this.cvv});
  @override
  Widget build(BuildContext context) => Container(
        clipBehavior: Clip.antiAlias,
        decoration: cardSkin(event),
        child: CustomPaint(
          painter: CardPattern(event),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const SizedBox(height: 22),
            Container(height: 42, color: const Color(0xFF050505)),
            const SizedBox(height: 16),
            Padding(padding: const EdgeInsets.symmetric(horizontal: 18), child: Row(children: [
              Expanded(child: Container(height: 34, color: const Color(0xFFF1F1EC), alignment: Alignment.centerLeft, padding: const EdgeInsets.only(left: 10),
                  child: Text(holder, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Color(0xFF222233), fontStyle: FontStyle.italic, fontSize: 13)))),
              Container(height: 34, width: 62, color: Colors.white, alignment: Alignment.center,
                  child: Text(cvv.isEmpty ? '•••' : cvv, style: const TextStyle(color: Colors.black, fontWeight: FontWeight.w700, letterSpacing: 2))),
            ])),
            const Align(alignment: Alignment.centerRight, child: Padding(padding: EdgeInsets.fromLTRB(0, 3, 18, 0), child: Text('CVV', style: TextStyle(color: Colors.white70, fontSize: 10)))),
            const Spacer(),
            Padding(padding: const EdgeInsets.fromLTRB(18, 0, 18, 14), child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Image.asset('assets/images/logo_carte.png', height: 34),
              const SizedBox(width: 10),
              Expanded(child: Text('•••• $last4\nCarte virtuelle prépayée. Aide: support KATKOB.', style: const TextStyle(color: Colors.white70, fontSize: 9))),
              const Text('VISA', style: TextStyle(color: Colors.white, fontSize: 22, fontStyle: FontStyle.italic, fontWeight: FontWeight.w900)),
            ])),
          ]),
        ),
      );
}
