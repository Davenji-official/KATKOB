import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'core/config.dart';
import 'core/providers.dart';
import 'core/router.dart';
import 'core/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!Env.ok) {
    runApp(const MaterialApp(home: Scaffold(body: Center(child: Padding(padding: EdgeInsets.all(24), child: Text('KATKOB: SUPABASE_URL et SUPABASE_ANON_KEY ne sont pas définies dans le build (voir docs/GUIDE.md).', textAlign: TextAlign.center))))));
    return;
  }
  final prefs = await SharedPreferences.getInstance();
  await Supabase.initialize(url: Env.url, anonKey: Env.anon);
  runApp(ProviderScope(overrides: [prefsProvider.overrideWithValue(prefs)], child: const KatkobApp()));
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
    );
  }
}
