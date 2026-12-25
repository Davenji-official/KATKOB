import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api.dart';
import '../../core/i18n.dart';
import '../../core/providers.dart';
import '../../shared/brand.dart';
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
      final base = kIsWeb ? Uri.base : Uri.parse('https://davenji-official.github.io/KATKOB/');
      final link = base.replace(queryParameters: {'ref': '${d['code']}'}, fragment: '/register').toString();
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
        const Section('Mon réseau'),
        const _Network(),
        const Section('Comment ça marche'),
        Builder(builder: (_) {
          final ph = ref.watch(feePhaseP).valueOrNull;
          final launch = ph == null || ph['in_launch'] == true;
          String r(String a, String b) => '${(n((rules as Map?)?[a]?[b]) * 100).toStringAsFixed(0)}%';
          final normal = 'Taux: ${r('normal', 'l1')} (niveau 1; ${r('normal', 'l1_elite')} pour un Elite), ${r('normal', 'l2')} (niveau 2), ${r('normal', 'l3')} (niveau 3). ';
          final txt = launch
              ? 'Phase de lancement jusqu\'au ${longDate(ph?['launch_end'])}: ${r('launch', 'l1')} des frais éligibles pour le parrain direct (niveau 1 seulement). Ensuite, automatiquement: $normal'
              : normal;
          return Text('$txt Aucune commission sur le simple recrutement, ni sur une opération échouée, annulée ou remboursée.', style: TextStyle(color: p.muted, fontSize: 12, height: 1.4));
        }),
      ]));
    }));
  }
}

// Filleuls par niveau (seuls les niveaux qui rapportent une commission sont visibles)
class _Network extends ConsumerStatefulWidget {
  const _Network();
  @override
  ConsumerState<_Network> createState() => _NetworkState();
}
class _NetworkState extends ConsumerState<_Network> {
  int level = 1;
  @override
  Widget build(BuildContext context) {
    final p = ref.watch(paletteProvider);
    return asyncBody(ref.watch(networkP), (d) {
      final maxL = n(d['max_level']).toInt();
      final all = (d['members'] as List).cast<Map>();
      final lvl = level > maxL ? 1 : level;
      final list = all.where((m) => n(m['level']).toInt() == lvl).toList();
      final active = list.where((m) => m['active'] == true).length;
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Chips([for (var i = 1; i <= maxL; i++) '$i'], '$lvl', (v) => setState(() => level = int.parse(v)), labelOf: (v) => 'Niveau $v'),
        if (maxL == 1) Padding(padding: const EdgeInsets.only(top: 8), child: Text('Pendant la phase de lancement, seul le niveau 1 rapporte une commission. Les niveaux 2 et 3 s\'ouvrent ensuite.', style: TextStyle(color: p.muted, fontSize: 12))),
        const SizedBox(height: 10),
        Text('${list.length} membre(s) · $active actif(s) ce mois-ci', style: TextStyle(color: p.muted, fontSize: 12)),
        if (list.isEmpty) Padding(padding: const EdgeInsets.all(16), child: Text(L.t('empty'), style: TextStyle(color: p.muted))),
        for (final m in list) Padding(padding: const EdgeInsets.only(top: 8), child: KCard(pad: const EdgeInsets.all(12), child: Row(children: [
          KAvatar(url: m['avatar_url'] as String?, name: s(m['name']), radius: 24), const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(s(m['name']), style: TextStyle(color: p.text, fontWeight: FontWeight.w700)),
            Text('Inscrit le ${longDate(m['joined_at'])}', style: TextStyle(color: p.muted, fontSize: 11)),
            if ((m['earned'] as Map).isNotEmpty) Text('Gains générés: ${(m['earned'] as Map).entries.map((e) => money(e.value, '${e.key}')).join(' · ')}', style: TextStyle(color: p.primary, fontSize: 11.5, fontWeight: FontWeight.w600)),
          ])),
          Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5), decoration: BoxDecoration(color: (m['active'] == true ? p.positive : p.muted).withAlpha(40), borderRadius: BorderRadius.circular(14)),
            child: Text(m['active'] == true ? 'Actif' : 'Inactif', style: TextStyle(color: m['active'] == true ? p.positive : p.muted, fontSize: 11, fontWeight: FontWeight.w700))),
        ]))),
      ]);
    });
  }
}
