import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/api.dart';
import '../core/providers.dart';

/// Bandeau de la phase de lancement (date de fin et tarifs), affiché sur l'accueil.
class LaunchBanner extends ConsumerWidget {
  const LaunchBanner({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    final i = ref.watch(feePhaseP).valueOrNull;
    if (i == null || i['in_launch'] != true) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.only(top: 14), padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: p.primary.withAlpha(34), borderRadius: BorderRadius.circular(18), border: Border.all(color: p.primary.withAlpha(90))),
      child: Row(children: [
        Icon(Icons.celebration_outlined, color: p.primary), const SizedBox(width: 12),
        Expanded(child: Text('Phase de lancement jusqu\'au ${longDate(i['launch_end'])}: frais de retrait réduits à ${pct(i['withdrawal_launch'])}, puis ${pct(i['withdrawal_normal'])} automatiquement.', style: TextStyle(color: p.text, fontSize: 12.5, height: 1.35))),
      ]),
    );
  }
}

/// Rappel des frais de retrait applicables aujourd'hui et de la date de changement.
class FeePhaseNote extends ConsumerWidget {
  const FeePhaseNote({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    final i = ref.watch(feePhaseP).valueOrNull;
    if (i == null) return const SizedBox.shrink();
    final launch = i['in_launch'] == true;
    return Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(
      launch ? 'Frais de retrait: ${pct(i['withdrawal_launch'])} jusqu\'au ${longDate(i['launch_end'])} (phase de lancement), puis ${pct(i['withdrawal_normal'])}.' : 'Frais de retrait: ${pct(i['withdrawal_normal'])}.',
      style: TextStyle(color: p.muted, fontSize: 12)));
  }
}
