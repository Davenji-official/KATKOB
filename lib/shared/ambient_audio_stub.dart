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
