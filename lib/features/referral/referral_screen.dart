import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api.dart';
import '../../core/i18n.dart';
import '../../core/providers.dart';
import '../../shared/charts.dart';
import '../../shared/ui.dart';

class ReferralScreen extends ConsumerWidget {
  const ReferralScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    final rules = ref.watch(settingsP).valueOrNull?['referral_rules'];
    return KPage(title: L.t('referral'), body: asyncBody(ref.watch(refDashP), (d) {
      final earn = (d['earnings'] as List).cast<Map>();
      final active = n(d['active_direct']).toInt();
      final amb = n(d['ambassador_threshold']).toInt(), elite = n(d['elite_threshold']).toInt();
      final target = d['is_ambassador'] == true ? elite + 1 : amb;
      final link = 'https://katkob.cash/#/register?ref=${d['code']}';
      return RefreshIndicator(onRefresh: () async { ref.invalidate(refDashP); ref.invalidate(commissionsP); }, child: ListView(padding: const EdgeInsets.all(16), children: [
        KCard(gradient: LinearGradient(colors: p.card), child: Column(children: [
          Text('Votre code', style: TextStyle(color: p.cardText.withAlpha(200))), const SizedBox(height: 4),
          Text(s(d['code']), style: TextStyle(color: p.cardText, fontSize: 32, fontWeight: FontWeight.w900, letterSpacing: 3)), const SizedBox(height: 10),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            TextButton.icon(onPressed: () => copy(context, s(d['code'])), icon: Icon(Icons.copy, color: p.cardText, size: 18), label: Text('Code', style: TextStyle(color: p.cardText))),
            TextButton.icon(onPressed: () => copy(context, link), icon: Icon(Icons.link, color: p.cardText, size: 18), label: Text('Lien', style: TextStyle(color: p.cardText))),
          ]),
        ])),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: KCard(child: Column(children: [Text('${d['direct']}', style: TextStyle(color: p.text, fontSize: 24, fontWeight: FontWeight.w800)), Text('Directs', style: TextStyle(color: p.muted, fontSize: 12))]))), const SizedBox(width: 8),
          Expanded(child: KCard(child: Column(children: [Text('${d['level2']}', style: TextStyle(color: p.text, fontSize: 24, fontWeight: FontWeight.w800)), Text('Niveau 2', style: TextStyle(color: p.muted, fontSize: 12))]))), const SizedBox(width: 8),
          Expanded(child: KCard(child: Column(children: [Text('${d['level3']}', style: TextStyle(color: p.text, fontSize: 24, fontWeight: FontWeight.w800)), Text('Niveau 3', style: TextStyle(color: p.muted, fontSize: 12))]))),
        ]),
        const SizedBox(height: 12),
        KCard(child: Row(children: [
          Ring(c01(active / (target == 0 ? 1 : target)), p.primary, p.surface2, size: 88, child: Text('$active', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 22))),
          const SizedBox(width: 14),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(d['is_elite'] == true ? 'Statut Elite' : d['is_ambassador'] == true ? 'Ambassadeur' : 'Membre', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 18)),
            Text('Utilisateurs directs actifs ce mois-ci (au moins une opération confirmée). Ambassadeur: $amb · Elite: plus de $elite.', style: TextStyle(color: p.muted, fontSize: 12)),
          ])),
        ])),
        if (d['is_ambassador'] != true) TextButton(onPressed: () async { final m = await promptDialog(context, 'Candidature ambassadeur', hint: 'Pourquoi souhaitez-vous devenir ambassadeur ?'); if (m != null && m.isNotEmpty && context.mounted) await guard(context, () async { await rpc('apply_ambassador', {'p_motivation': m}); }, ok: 'Candidature envoyée'); }, child: Text('Candidater comme ambassadeur', style: TextStyle(color: p.primary))),
        const Section('Mes gains'),
        if (earn.isEmpty) Text('Aucun gain pour le moment. Les commissions viennent des frais d\'opérations réelles et confirmées de vos filleuls.', style: TextStyle(color: p.muted)),
        for (final cur in ['HTG', 'USD']) ...[
          Builder(builder: (_) {
            num tot(String st) => earn.where((e) => e['currency'] == cur && e['status'] == st).fold<num>(0, (a, e) => a + n(e['total']));
            final disp = tot('disponible');
            if (earn.where((e) => e['currency'] == cur).isEmpty) return const SizedBox.shrink();
            return Padding(padding: const EdgeInsets.only(bottom: 10), child: KCard(child: Column(children: [
              Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text('$cur — disponible', style: TextStyle(color: p.muted)), Text(money(disp, cur), style: TextStyle(color: p.text, fontWeight: FontWeight.w800))]),
              Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text('Déjà versé', style: TextStyle(color: p.muted)), Text(money(tot('versee'), cur), style: TextStyle(color: p.muted))]),
              const SizedBox(height: 8), KButton('Verser dans mon portefeuille', onPressed: disp >= 0.01 ? () => guard(context, () async { await rpc('claim_referral_earnings', {'p_currency': cur}); refreshAll(ref); }, ok: 'Gains versés') : null),
            ])));
          }),
        ],
        const Section('Dernières commissions'),
        asyncBody(ref.watch(commissionsP), (rows) => rows.isEmpty ? Text(L.t('empty'), style: TextStyle(color: p.muted)) : Column(children: [
          for (final c in rows) ListTile(dense: true, contentPadding: EdgeInsets.zero, title: Text('Niveau ${c['level']} · ${money(c['amount'], s(c['currency']))}', style: TextStyle(color: p.text)), subtitle: Text('${c['status']} · taux ${(n(c['rate']) * 100).toStringAsFixed(1)}% · ${shortDate(c['created_at'])}', style: TextStyle(color: p.muted, fontSize: 12))),
        ])),
        const Section('Comment ça marche'),
        Text('Phase de lancement (6 premiers mois): ${(n((rules as Map?)?['launch']?['l1']) * 100).toStringAsFixed(0)}% des frais éligibles pour le parrain direct. '
            'Ensuite: ${(n((rules)?['normal']?['l1']) * 100).toStringAsFixed(0)}% / ${(n((rules)?['normal']?['l2']) * 100).toStringAsFixed(0)}% / ${(n((rules)?['normal']?['l3']) * 100).toStringAsFixed(0)}% sur 3 niveaux (Elite: ${(n((rules)?['normal']?['l1_elite']) * 100).toStringAsFixed(0)}% au niveau 1). '
            'Aucune commission sur le simple recrutement, ni sur une opération échouée, annulée ou remboursée.', style: TextStyle(color: p.muted, fontSize: 12, height: 1.4)),
      ]));
    }));
  }
}
