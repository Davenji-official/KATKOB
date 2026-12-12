import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/providers.dart';

/// Bandeau d'ambiance en haut de l'accueil (invisible si aucune ambiance n'est active).
class SeasonalRibbon extends ConsumerWidget {
  const SeasonalRibbon({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final e = ref.watch(seasonalEventProvider);
    if (e == null) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(color: e.primary, borderRadius: BorderRadius.circular(16), border: Border.all(color: e.accent, width: 2)),
      child: Row(children: [
        Text(e.emoji, style: const TextStyle(fontSize: 26)),
        const SizedBox(width: 10),
        Expanded(child: Text(e.greeting, style: TextStyle(color: e.onPrimary, fontWeight: FontWeight.w700))),
      ]),
    );
  }
}
