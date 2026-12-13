import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';
import 'package:web/web.dart' as web;
import 'picked_audio.dart';
export 'picked_audio.dart';

const bool audioPickerSupported = true;

/// Ouvre le sélecteur de fichiers du navigateur (audio uniquement). À appeler directement depuis un appui sur un bouton.
Future<PickedAudio?> pickAudioFile() {
  final done = Completer<PickedAudio?>();
  final input = web.document.createElement('input') as web.HTMLInputElement;
  input.type = 'file';
  input.accept = 'audio/*';
  input.addEventListener('change', ((web.Event e) { _read(input, done); }).toJS);
  input.addEventListener('cancel', ((web.Event e) { if (!done.isCompleted) { done.complete(null); } }).toJS);
  input.click();
  return done.future;
}

Future<void> _read(web.HTMLInputElement input, Completer<PickedAudio?> done) async {
  try {
    final files = input.files;
    if (files == null || files.length == 0) { done.complete(null); return; }
    final f = files.item(0);
    if (f == null) { done.complete(null); return; }
    final buf = await f.arrayBuffer().toDart;
    final Uint8List bytes = buf.toDart.asUint8List();
    done.complete(PickedAudio(f.name, f.type, bytes));
  } catch (_) {
    if (!done.isCompleted) { done.complete(null); }
  }
}
