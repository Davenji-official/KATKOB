import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'core/config.dart';
import 'core/providers.dart';
import 'core/router.dart';
import 'core/theme.dart';
import 'shared/seasonal_fx.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!Env.ok) {
    runApp(const MaterialApp(home: Scaffold(body: Center(child: Padding(padding: EdgeInsets.all(24), child: Text('KATKOB: SUPABASE_URL et SUPABASE_ANON_KEY ne sont pas définies dans le build (voir docs/GUIDE.md).', textAlign: TextAlign.center))))));
    return;
  }
  runApp(const _Boot());   // premier écran immédiat; l'initialisation (préférences, session) se fait derrière
}

class _Boot extends StatefulWidget {
  const _Boot();
  @override
  State<_Boot> createState() => _BootState();
}

class _BootState extends State<_Boot> {
  late final Future<SharedPreferences> _init = _start();
  Future<SharedPreferences> _start() async {
    final prefs = await SharedPreferences.getInstance();
    await Supabase.initialize(url: Env.url, anonKey: Env.anon);
    return prefs;
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<SharedPreferences>(
      future: _init,
      builder: (context, snap) {
        if (snap.hasData) return ProviderScope(overrides: [prefsProvider.overrideWithValue(snap.data!)], child: const KatkobApp());
        final bad = snap.hasError;
        return MaterialApp(
          debugShowCheckedModeBanner: false,
          home: Scaffold(
            backgroundColor: const Color(0xFF070B18),
            body: Center(child: Padding(padding: const EdgeInsets.all(24), child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Text('KATKOB', style: TextStyle(color: Colors.white, fontSize: 34, fontWeight: FontWeight.w800, letterSpacing: 3)),
              const SizedBox(height: 22),
              if (!bad) const SizedBox(width: 34, height: 34, child: CircularProgressIndicator(strokeWidth: 4, color: Color(0xFF2563EB))),
              if (bad) const Text('Connexion impossible. Vérifiez votre réseau puis rechargez la page.', textAlign: TextAlign.center, style: TextStyle(color: Colors.white70)),
            ]))),
          ),
        );
      },
    );
  }
}

class KatkobApp extends ConsumerWidget {
  const KatkobApp({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final style = ref.watch(styleProvider);
    final lang = ref.watch(langProvider);
    final p = ref.watch(paletteProvider);
    ref.listen(brandingP, (_, next) => next.whenData((b) => ref.read(styleProvider.notifier).applyDefault((b['branding'] as Map?)?['default_style'] as String?)));
    return MaterialApp.router(
      key: ValueKey('$style-$lang'),
      title: 'KATKOB',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(p),
      routerConfig: ref.watch(routerProvider),
      builder: (context, child) => SeasonalOverlay(child: child ?? const SizedBox.shrink()),
    );
  }
}
