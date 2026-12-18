import 'dart:async';
import 'dart:js_interop';
import 'dart:math' as math;
import 'package:web/web.dart' as web;

/// Lecture d'une musique dans le navigateur (élément audio HTML) avec:
///  - fondu d'entrée et fondu de sortie (plus aucune coupure brusque),
///  - enchaînement des pistes géré par l'appelant via [onEnded],
///  - pause automatique quand la page n'est plus visible (changement d'application, écran éteint) et reprise au retour,
///  - reprise à une position donnée.
/// Les navigateurs interdisent le son avant le premier toucher: [retry] est rappelé à chaque toucher.
class AmbientAudio {
  web.HTMLAudioElement? _a;
  String? _url;
  bool _want = false;
  bool _suspended = false;
  bool _ending = false;
  double _vol = 0.5;
  void Function()? _onEnded;
  Timer? _timer;
  DateTime? _resumeAt;
  JSFunction? _visCb;

  AmbientAudio() {
    _visCb = ((web.Event e) { _onVisibility(); }).toJS;
    web.document.addEventListener('visibilitychange', _visCb!);
  }

  bool get supported => true;
  String? get url => _url;
  double get position => _a?.currentTime ?? 0;

  void _onVisibility() {
    if (web.document.hidden) { pause(); } else { resume(); }
  }

  void play(String url, double volume, {double startAt = 0, bool restart = false, void Function()? onEnded}) {
    _want = true;
    _vol = volume.clamp(0.0, 1.0).toDouble();
    _onEnded = onEnded;
    final a0 = _a;
    if (a0 != null && _url == url) {
      if (restart) { a0.currentTime = 0; _ending = false; }
      _try();
      return;
    }
    _teardown();
    final a = web.document.createElement('audio') as web.HTMLAudioElement;
    a.preload = 'auto';
    a.loop = false;
    a.volume = 0;
    a.src = url;
    if (startAt > 0) { a.currentTime = startAt; }
    _a = a;
    _url = url;
    _ending = false;
    _timer = Timer.periodic(const Duration(milliseconds: 120), (_) => _step());
    _try();
  }

  void setVolume(double volume) { _vol = volume.clamp(0.0, 1.0).toDouble(); }

  Future<void> _try() async {
    final a = _a;
    if (a == null || !_want || _suspended) return;
    try {
      await a.play().toDart;
    } catch (_) {
      // son bloqué par le navigateur tant qu'il n'y a pas eu de toucher: retry() réessaiera
    }
  }

  /// Calcule le volume à chaque instant (fondus) et détecte la fin de la piste.
  void _step() {
    final a = _a;
    if (a == null || !_want || _suspended) return;
    final d = a.duration;
    final t = a.currentTime;
    var env = 1.0;
    if (d.isFinite && d > 0) {
      final remain = d - t;
      if (t < 1.5) { env = math.min(env, t / 1.5); }
      if (remain < 2.5) { env = math.min(env, math.max(remain, 0.0) / 2.5); }
      if (a.ended || remain < 0.12) { _finish(); return; }
    } else if (t < 1.5) {
      env = t / 1.5;
    }
    final ra = _resumeAt;
    if (ra != null) {
      final k = DateTime.now().difference(ra).inMilliseconds / 1000.0;
      if (k < 1.0) { env = math.min(env, k); } else { _resumeAt = null; }
    }
    a.volume = (_vol * env).clamp(0.0, 1.0).toDouble();
  }

  void _finish() {
    if (_ending) return;
    _ending = true;
    final cb = _onEnded;
    if (cb != null) {
      cb();
    } else {
      final a = _a;
      if (a != null) { a.currentTime = 0; _ending = false; _try(); }
    }
  }

  void retry() {
    final a = _a;
    if (_want && !_suspended && a != null && a.paused) { _try(); }
  }

  void pause() {
    _suspended = true;
    _a?.pause();
  }

  void resume() {
    if (!_suspended) return;
    _suspended = false;
    _resumeAt = DateTime.now();
    if (_want) { _try(); }
  }

  void _teardown() {
    _timer?.cancel();
    _timer = null;
    final a = _a;
    if (a != null) {
      a.pause();
      a.removeAttribute('src');
      a.load();
    }
    _a = null;
    _url = null;
  }

  void stop() {
    _want = false;
    _teardown();
  }

  void dispose() {
    stop();
    final cb = _visCb;
    if (cb != null) { web.document.removeEventListener('visibilitychange', cb); }
    _visCb = null;
  }
}

AmbientAudio createAmbientAudio() => AmbientAudio();

/// Mémoire de session du navigateur: survit à un rechargement ou à un aller-retour dans la plateforme,
/// mais disparaît quand l'utilisateur ferme complètement l'onglet ou le navigateur.
String? sessionGet(String key) {
  try { return web.window.sessionStorage.getItem(key); } catch (_) { return null; }
}

void sessionSet(String key, String value) {
  try { web.window.sessionStorage.setItem(key, value); } catch (_) {}
}

void sessionRemove(String key) {
  try { web.window.sessionStorage.removeItem(key); } catch (_) {}
}
