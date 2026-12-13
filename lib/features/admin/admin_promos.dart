import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api.dart';
import '../../core/providers.dart';
import '../../shared/seasonal_data.dart';
import '../../shared/seasonal_fx.dart';
import '../../shared/ui.dart';
import '../wallet/coupon_screen.dart' show couponServices, couponScope;

final _couponsP = FutureProvider.autoDispose<List>((ref) async => (await rpc('admin_list_coupons')) as List);

// ---------- Admin: ambiance de saison + codes promo ----------
class AdminPromos extends ConsumerWidget {
  const AdminPromos({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    final raw = ref.watch(settingsP).valueOrNull?['seasonal_theme'];
    final cfg = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
    final mode = s(cfg['mode']).isEmpty ? 'off' : s(cfg['mode']);
    final cur = s(cfg['event']).isEmpty ? 'noel' : s(cfg['event']);
    final active = ref.watch(seasonalEventProvider);

    Future<void> saveTheme(String m, String ev) async {
      final why = await promptDialog(context, 'Justification');
      if (why == null || why.isEmpty || !context.mounted) return;
      await guard(context, () async {
        await rpc('admin_set_setting', {'p_key': 'seasonal_theme', 'p_value': {'mode': m, 'event': ev}, 'p_reason': why});
        ref.invalidate(settingsP);
      }, ok: 'Ambiance enregistrée');
    }

    Future<void> upsert(Map<String, dynamic> c, {bool? active, String? why}) async {
      final reason = why ?? await promptDialog(context, 'Justification');
      if (reason == null || reason.isEmpty || !context.mounted) return;
      await guard(context, () async {
        await rpc('admin_upsert_coupon', {
          'p_code': c['code'], 'p_description': c['description'], 'p_percent': c['percent'],
          'p_applies_to': c['applies_to'], 'p_valid_days': c['valid_days'], 'p_ends_at': c['ends_at'],
          'p_max_activations': c['max_activations'], 'p_per_user': c['per_user_limit'], 'p_active': active ?? c['active'], 'p_reason': reason,
        });
        ref.invalidate(_couponsP);
      }, ok: 'Code promo enregistré');
    }

    Future<void> create() async {
      final code = await promptDialog(context, 'Code (3 à 20 caractères: lettres, chiffres, - ou _)', hint: 'NOEL2026');
      if (code == null || code.isEmpty || !context.mounted) return;
      final pct = await promptDialog(context, 'Réduction en % sur les frais (1 à 100)', type: const TextInputType.numberWithOptions(decimal: true));
      final pv = num.tryParse((pct ?? '').replaceAll(',', '.'));
      if (pv == null || pv <= 0 || pv > 100 || !context.mounted) { if (context.mounted) context.toast('Pourcentage invalide'); return; }
      final svc = await promptDialog(context, 'Services concernés: « tous » ou liste séparée par des virgules (${couponServices.keys.join(', ')})', hint: 'tous');
      if (svc == null || !context.mounted) return;
      final list = svc.trim().isEmpty || svc.trim().toLowerCase() == 'tous' ? null : svc.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
      final days = await promptDialog(context, 'Durée de la réduction après activation (jours)', hint: '30', type: TextInputType.number);
      if (days == null || !context.mounted) return;
      final maxA = await promptDialog(context, 'Nombre maximum d\'activations (vide = illimité)', type: TextInputType.number);
      if (maxA == null || !context.mounted) return;
      final why = await promptDialog(context, 'Justification');
      if (why == null || why.isEmpty || !context.mounted) return;
      await upsert({
        'code': code, 'description': null, 'percent': pv, 'applies_to': list, 'valid_days': int.tryParse(days) ?? 30,
        'ends_at': null, 'max_activations': int.tryParse(maxA), 'per_user_limit': 1, 'active': true,
      }, why: why);
    }

    return ListView(padding: const EdgeInsets.all(16), children: [
      const Section('Ambiance de saison'),
      Text('Change les couleurs principales de l\'application et affiche un bandeau de fête sur l\'accueil. « Auto » suit le calendrier (Noël, Réveillon, Nouvel an, Saint-Valentin, Fête du drapeau, Halloween, Thanksgiving, Black Friday, puis les saisons).', style: TextStyle(color: p.muted, fontSize: 12)),
      const SizedBox(height: 8),
      Chips(const ['off', 'auto', 'manual'], mode, (v) => saveTheme(v, cur), labelOf: (v) => v == 'off' ? 'Désactivée' : v == 'auto' ? 'Automatique' : 'Manuelle'),
      if (mode == 'manual') ...[
        const SizedBox(height: 8),
        Chips([for (final e in seasonalEvents) e.id], cur, (v) => saveTheme('manual', v), labelOf: (v) => seasonalById(v)?.label ?? v),
      ],
      const SizedBox(height: 6),
      Text(active == null ? 'Ambiance active en ce moment: aucune.' : 'Ambiance active en ce moment: ${active.label}', style: TextStyle(color: p.text, fontWeight: FontWeight.w700)),
      const SizedBox(height: 6),
      Text('Effets: guirlandes lumineuses sur les bords, décor suspendu, particules animées, scènes dans les coins et un passage spécial toutes les 5 minutes (Père Noël et ses rennes, sorcière, cupidon, lapin de Pâques) ou des feux d\'artifice. Les boutons et cartes reçoivent un ornement (neige, citrouille, cœur...). Chaque client peut couper les animations avec l\'icône étincelle du bandeau.', style: TextStyle(color: p.muted, fontSize: 12)),
      const SizedBox(height: 6),
      KButton('Voir le passage spécial maintenant', secondary: true, icon: Icons.play_arrow, onPressed: () => ref.read(fxPreviewProvider.notifier).state++),
      const SizedBox(height: 16),
      const Section('Codes promo'),
      Text('Le client saisit le code (« + » puis Code promo). Il obtient ensuite une réduction en % sur les FRAIS, pour les services choisis, pendant la durée indiquée. Touchez un code pour l\'activer ou le désactiver.', style: TextStyle(color: p.muted, fontSize: 12)),
      const SizedBox(height: 8),
      KButton('Nouveau code promo', icon: Icons.add, onPressed: create),
      asyncBody(ref.watch(_couponsP), (rows) => Column(children: [
        if (rows.isEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text('Aucun code promo.', style: TextStyle(color: p.muted))),
        for (final r in rows) Padding(padding: const EdgeInsets.only(top: 8), child: KCard(
          onTap: () async {
            final c = Map<String, dynamic>.from(r as Map);
            final on = c['active'] == true;
            if (!await confirmDialog(context, on ? 'Désactiver ${c['code']} ?' : 'Activer ${c['code']} ?', on ? 'Les clients ne pourront plus l\'utiliser (les réductions déjà activées restent valables).' : 'Le code redeviendra utilisable.') || !context.mounted) return;
            await upsert(c, active: !on);
          },
          child: Row(children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${r['code']}  ·  -${r['percent']} %  ·  ${r['active'] == true ? 'actif' : 'désactivé'}', style: TextStyle(color: r['active'] == true ? p.text : p.muted, fontWeight: FontWeight.w800)),
              Text('${couponScope(r['applies_to'])} · ${r['valid_days']} jours · ${r['activations']}${r['max_activations'] == null ? '' : '/${r['max_activations']}'} activations', style: TextStyle(color: p.muted, fontSize: 12)),
            ])),
            Icon(r['active'] == true ? Icons.toggle_on : Icons.toggle_off, color: r['active'] == true ? p.positive : p.muted, size: 32),
          ]),
        )),
      ])),
    ]);
  }
}
