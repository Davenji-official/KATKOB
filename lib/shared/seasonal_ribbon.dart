import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/providers.dart';
import 'seasonal_fx.dart';

/// Bandeau d'ambiance en haut de l'accueil (invisible si aucune ambiance n'est active).
/// Icône dessinée (aucune police d'emojis à télécharger) + interrupteur pour couper les animations.
class SeasonalRibbon extends ConsumerWidget {
  const SeasonalRibbon({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final e = ref.watch(seasonalEventProvider);
    if (e == null) return const SizedBox.shrink();
    final on = ref.watch(fxEnabledProvider);
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
      decoration: BoxDecoration(color: e.primary, borderRadius: BorderRadius.circular(16), border: Border.all(color: e.accent, width: 2)),
      child: Row(children: [
        OrnamentIcon(e.id, size: 34),
        const SizedBox(width: 10),
        Expanded(child: Text(e.greeting, style: TextStyle(color: e.onPrimary, fontWeight: FontWeight.w700))),
        IconButton(
          tooltip: on ? 'Couper les animations' : 'Activer les animations',
          visualDensity: VisualDensity.compact,
          icon: Icon(on ? Icons.auto_awesome : Icons.auto_awesome_outlined, color: e.onPrimary),
          onPressed: () {
            ref.read(fxEnabledProvider.notifier).state = !on;
            ref.read(prefsProvider).setBool('fx_enabled', !on);
          },
        ),
      ]),
    );
  }
}
