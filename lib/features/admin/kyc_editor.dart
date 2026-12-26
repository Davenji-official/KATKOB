import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';

/// Recadrage, rotation, redressement et lumière. Renvoie le PNG modifié, ou null.
class KycEditor extends StatefulWidget {
  final ui.Image image;
  const KycEditor(this.image, {super.key});
  @override
  State<KycEditor> createState() => _KycEditorState();
}

class _KycEditorState extends State<KycEditor> {
  int turns = 0;
  double tilt = 0, light = 0, contrast = 1;
  double left = 0, right = 0, top = 0, bottom = 0;
  bool saving = false;

  Size get full => turns.isOdd
      ? Size(widget.image.height.toDouble(), widget.image.width.toDouble())
      : Size(widget.image.width.toDouble(), widget.image.height.toDouble());
  Rect get crop => Rect.fromLTRB(full.width * left, full.height * top, full.width * (1 - right), full.height * (1 - bottom));

  void paintImage(Canvas c) {
    final o = 128 * (1 - contrast) + light;
    c.save();
    c.clipRect(Offset.zero & full);
    c.translate(full.width / 2, full.height / 2);
    c.rotate(turns * math.pi / 2 + tilt * math.pi / 180);
    c.drawImage(widget.image, Offset(-widget.image.width / 2, -widget.image.height / 2), Paint()
      ..filterQuality = FilterQuality.high
      ..colorFilter = ColorFilter.matrix([contrast, 0, 0, 0, o, 0, contrast, 0, 0, o, 0, 0, contrast, 0, o, 0, 0, 0, 1, 0]));
    c.restore();
  }

  Future<void> save() async {
    setState(() => saving = true);
    final rec = ui.PictureRecorder();
    final c = Canvas(rec);
    c.translate(-crop.left, -crop.top);
    paintImage(c);
    final out = await rec.endRecording().toImage(crop.width.round(), crop.height.round());
    final data = await out.toByteData(format: ui.ImageByteFormat.png);
    if (mounted) Navigator.pop(context, data?.buffer.asUint8List());
  }

  Widget slider(String label, double v, double min, double max, void Function(double) set) => Row(children: [
        SizedBox(width: 90, child: Text(label, style: const TextStyle(fontSize: 12))),
        Expanded(child: Slider(value: v, min: min, max: max, onChanged: (x) => setState(() => set(x)))),
      ]);

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Modifier la pièce'), actions: [
          IconButton(tooltip: 'Tourner', icon: const Icon(Icons.rotate_90_degrees_cw), onPressed: () => setState(() => turns = (turns + 1) % 4)),
          IconButton(tooltip: 'Réinitialiser', icon: const Icon(Icons.restart_alt), onPressed: () => setState(() { turns = 0; tilt = light = left = right = top = bottom = 0; contrast = 1; })),
          TextButton(onPressed: saving ? null : save, child: const Text('Enregistrer')),
        ]),
        body: Column(children: [
          Expanded(child: Padding(
            padding: const EdgeInsets.all(12),
            child: Center(child: FittedBox(child: SizedBox(width: full.width, height: full.height, child: CustomPaint(painter: _Preview(this))))),
          )),
          SizedBox(height: 260, child: ListView(padding: const EdgeInsets.symmetric(horizontal: 12), children: [
            slider('Gauche', left, 0, .45, (x) => left = x),
            slider('Droite', right, 0, .45, (x) => right = x),
            slider('Haut', top, 0, .45, (x) => top = x),
            slider('Bas', bottom, 0, .45, (x) => bottom = x),
            slider('Redresser', tilt, -15, 15, (x) => tilt = x),
            slider('Lumière', light, -60, 60, (x) => light = x),
            slider('Contraste', contrast, .7, 1.6, (x) => contrast = x),
          ])),
        ]),
      );
}

class _Preview extends CustomPainter {
  final _KycEditorState s;
  _Preview(this.s);
  @override
  void paint(Canvas canvas, Size size) {
    s.paintImage(canvas);
    final shade = Path()..fillType = PathFillType.evenOdd..addRect(Offset.zero & size)..addRect(s.crop);
    canvas.drawPath(shade, Paint()..color = const Color(0x99000000));
    canvas.drawRect(s.crop, Paint()..style = PaintingStyle.stroke..strokeWidth = size.width / 200..color = Colors.white);
  }
  @override
  bool shouldRepaint(_Preview old) => true;
}
