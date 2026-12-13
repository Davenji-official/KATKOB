import 'dart:typed_data';

/// Fichier audio choisi par l'administrateur sur son appareil.
class PickedAudio {
  final String name;
  final String mime;
  final Uint8List bytes;
  const PickedAudio(this.name, this.mime, this.bytes);
}
