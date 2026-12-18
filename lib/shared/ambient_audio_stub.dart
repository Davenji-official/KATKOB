/// Lecture audio indisponible sur cette plateforme (application Android/iOS): aucune action.
class AmbientAudio {
  bool get supported => false;
  String? get url => null;
  double get position => 0;
  void play(String url, double volume, {double startAt = 0, bool restart = false, void Function()? onEnded}) {}
  void setVolume(double volume) {}
  void retry() {}
  void pause() {}
  void resume() {}
  void stop() {}
  void dispose() {}
}

AmbientAudio createAmbientAudio() => AmbientAudio();

// Mémoire de session (en mémoire seulement: effacée à la fermeture de l'application).
final Map<String, String> _session = {};
String? sessionGet(String key) => _session[key];
void sessionSet(String key, String value) { _session[key] = value; }
void sessionRemove(String key) { _session.remove(key); }
