import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/api.dart';
import '../core/config.dart';
import '../core/providers.dart';

// Lecteur selon la plateforme: web = lecture réelle, autres = aucune action.
export 'ambient_audio_stub.dart' if (dart.library.js_interop) 'ambient_audio_web.dart';

/// Le client peut couper la musique (réglage mémorisé sur l'appareil).
final musicEnabledProvider = StateProvider<bool>((ref) => ref.read(prefsProvider).getBool('music_enabled') ?? true);

/// Musiques actives de l'ambiance en cours (ajoutées par l'administrateur).
final activeMusicProvider = FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) async {
  final id = ref.watch(seasonalEventProvider)?.id;
  if (id == null) return <Map<String, dynamic>>[];
  return await sb.from('ambiance_music').select().eq('active', true).eq('event_id', id).order('created_at');
});

/// Adresse publique d'un fichier du stockage « ambiance-audio ».
String musicUrl(String path) => '${Env.url}/storage/v1/object/public/ambiance-audio/${path.split('/').map(Uri.encodeComponent).join('/')}';

/// Mode de lecture réglé par l'administrateur pour l'ambiance en cours: 'order' (défaut) ou 'random'.
final musicModeProvider = Provider<String>((ref) {
  final id = ref.watch(seasonalEventProvider)?.id;
  final cfg = ref.watch(settingsP).valueOrNull?['music_playback'];
  if (id != null && cfg is Map && '${cfg[id]}' == 'random') return 'random';
  return 'order';
});
