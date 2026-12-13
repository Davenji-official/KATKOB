import 'dart:js_interop';
import 'package:web/web.dart' as web;

/// Lecture en boucle d'une musique dans le navigateur (élément audio HTML).
/// Les navigateurs interdisent le son automatique avant le premier toucher: [retry] est rappelé à chaque toucher.
class AmbientAudio {
  web.HTMLAudioElement? _a;
  String? _url;
  bool _want = false;

  bool get supported => true;

  void play(String url, double volume) {
    _want = true;
    if (_a == null || _url != url) {
      stop();
      _want = true;
      final a = web.document.createElement('audio') as web.HTMLAudioElement;
      a.src = url;
      a.loop = true;
      a.preload = 'auto';
      _a = a;
      _url = url;
    }
    _a!.volume = volume.clamp(0.0, 1.0).toDouble();
    _try();
  }

  Future<void> _try() async {
    final a = _a;
    if (a == null || !_want) return;
    try {
      await a.play().toDart;
    } catch (_) {
      // son bloqué par le navigateur tant qu'il n'y a pas eu de toucher: retry() réessaiera
    }
  }

  void retry() {
    final a = _a;
    if (_want && a != null && a.paused) { _try(); }
  }

  void stop() {
    _want = false;
    final a = _a;
    if (a != null) {
      a.pause();
      a.removeAttribute('src');
      a.load();
    }
    _a = null;
    _url = null;
  }
}

AmbientAudio createAmbientAudio() => AmbientAudio();
