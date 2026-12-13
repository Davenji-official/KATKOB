/// Lecture audio indisponible sur cette plateforme (application Android/iOS): aucune action.
class AmbientAudio {
  bool get supported => false;
  void play(String url, double volume) {}
  void retry() {}
  void stop() {}
}

AmbientAudio createAmbientAudio() => AmbientAudio();
