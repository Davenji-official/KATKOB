import 'picked_audio.dart';
export 'picked_audio.dart';

/// Choix d'un fichier audio: disponible uniquement sur le site web (aucun plugin natif, donc aucun risque pour la version Android).
const bool audioPickerSupported = false;
Future<PickedAudio?> pickAudioFile() async => null;
