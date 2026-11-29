import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api.dart';
import '../../core/i18n.dart';
import '../../core/providers.dart';
import '../../shared/charts.dart';
import '../../shared/ui.dart';

class RewardsScreen extends ConsumerWidget {
  const RewardsScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        backgroundColor: p.bg,
        appBar: AppBar(
          backgroundColor: p.bg, foregroundColor: p.text, elevation: 0, title: Text(L.t('rewards'), style: const TextStyle(fontWeight: FontWeight.w700)),
          bottom: TabBar(labelColor: p.primary, unselectedLabelColor: p.muted, indicatorColor: p.primary, tabs: [const Tab(text: 'Cashback'), const Tab(text: 'Fidélité'), Tab(text: L.t('savings'))]),
        ),
        body: const SafeArea(child: TabBarView(children: [_CashbackTab(), _LoyaltyTab(), _SavingsTab()])),
      ),
    );
  }
}

class _CashbackTab extends ConsumerWidget {
  const _CashbackTab();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    return ListView(padding: const EdgeInsets.all(16), children: [
      const Section('Campagnes actives'),
      asyncBody(ref.watch(campaignsP), (rows) => rows.isEmpty ? Text('Aucune campagne pour le moment.', style: TextStyle(color: p.muted)) : Column(children: [
        for (final c in rows) Padding(padding: const EdgeInsets.only(bottom: 10), child: KCard(child: Row(children: [
          CircleAvatar(backgroundColor: p.surface2, child: Icon(Icons.redeem, color: p.primary)), const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(s(c['name']), style: TextStyle(color: p.text, fontWeight: FontWeight.w700)), Text('${c['percent']}% sur les paiements marchands${c['ends_at'] != null ? ' · jusqu\'au ${s(c['ends_at']).substring(0, 10)}' : ''}', style: TextStyle(color: p.muted, fontSize: 12))])),
        ]))),
      ])),
      const Section('Mon cashback'),
      asyncBody(ref.watch(cashbackP), (rows) => rows.isEmpty ? Text(L.t('empty'), style: TextStyle(color: p.muted)) : Column(children: [
        for (final r in rows) ListTile(contentPadding: EdgeInsets.zero, title: Text('+${money(r['amount'], s(r['currency']))}', style: TextStyle(color: p.positive, fontWeight: FontWeight.w700)), subtitle: Text('${r['status']} · ${shortDate(r['created_at'])}', style: TextStyle(color: p.muted, fontSize: 12))),
      ])),
    ]);
  }
}

class _LoyaltyTab extends ConsumerWidget {
  const _LoyaltyTab();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    final la = ref.watch(loyaltyP).valueOrNull;
    final ums = ref.watch(userMissionsP).valueOrNull ?? [];
    final now = DateTime.now();
    String key(String kind) => kind == 'daily' ? '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}' : '${now.year}-${now.month.toString().padLeft(2, '0')}';
    return ListView(padding: const EdgeInsets.all(16), children: [
      KCard(gradient: LinearGradient(colors: p.card), child: Row(children: [
        Icon(Icons.workspace_premium, size: 44, color: p.cardText), const SizedBox(width: 14),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('Niveau ${la?['level'] ?? 'Bronze'}', style: TextStyle(color: p.cardText, fontWeight: FontWeight.w800, fontSize: 18)), Text('${la?['points_available'] ?? 0} points disponibles · ${la?['points_total'] ?? 0} cumulés', style: TextStyle(color: p.cardText.withAlpha(200), fontSize: 12))])),
      ])),
      const Section('Missions'),
      asyncBody(ref.watch(missionsP), (ms) => Column(children: [
        for (final m in ms) Builder(builder: (_) {
          final um = ums.where((u) => u['mission_id'] == m['id'] && u['period_key'] == key(s(m['kind']))).toList();
          final prog = um.isEmpty ? 0 : n(um.first['progress']).toInt();
          final done = um.isNotEmpty && um.first['completed'] == true;
          final claimed = um.isNotEmpty && um.first['claimed'] == true;
          final target = n(m['target_count']).toInt();
          return Padding(padding: const EdgeInsets.only(bottom: 10), child: KCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [Expanded(child: Text(s(m['title']), style: TextStyle(color: p.text, fontWeight: FontWeight.w700))), Text('+${m['reward_points']} pts', style: TextStyle(color: p.primary, fontWeight: FontWeight.w800))]),
            Text('${m['description'] ?? ''} (${m['kind'] == 'daily' ? 'quotidienne' : 'mensuelle'})', style: TextStyle(color: p.muted, fontSize: 12)),
            const SizedBox(height: 8), ClipRRect(borderRadius: BorderRadius.circular(6), child: LinearProgressIndicator(value: c01(prog / (target == 0 ? 1 : target)), minHeight: 8, backgroundColor: p.surface2, color: p.primary)),
            if (done && !claimed) Align(alignment: Alignment.centerRight, child: TextButton(onPressed: () => guard(context, () async { await rpc('claim_mission', {'p_mission': m['id']}); refreshAll(ref); ref.invalidate(userMissionsP); }, ok: 'Points ajoutés'), child: const Text('Réclamer'))),
            if (claimed) Align(alignment: Alignment.centerRight, child: Text('Réclamée', style: TextStyle(color: p.muted, fontSize: 12))),
          ])));
        }),
      ])),
      const Section('Récompenses'),
      asyncBody(ref.watch(rewardsP), (rs) => rs.isEmpty ? Text('Aucune récompense disponible.', style: TextStyle(color: p.muted)) : Column(children: [
        for (final r in rs) ListTile(contentPadding: EdgeInsets.zero, leading: CircleAvatar(backgroundColor: p.surface2, child: Icon(Icons.card_giftcard, color: p.primary)), title: Text(s(r['name']), style: TextStyle(color: p.text)), subtitle: Text('${r['cost_points']} points', style: TextStyle(color: p.muted)),
          trailing: FilledButton(onPressed: () => guard(context, () async { await rpc('redeem_reward', {'p_reward': r['id']}); refreshAll(ref); }, ok: 'Récompense obtenue'), child: const Text('Échanger'))),
      ])),
      const Section('Classement'),
      asyncBody(ref.watch(boardP), (b) => b.isEmpty ? Text(L.t('empty'), style: TextStyle(color: p.muted)) : Column(children: [
        for (final x in b) ListTile(dense: true, contentPadding: EdgeInsets.zero, leading: Text('#${x['rank']}', style: TextStyle(color: x['is_me'] == true ? p.primary : p.muted, fontWeight: FontWeight.w800)), title: Text('${x['display']}${x['is_me'] == true ? ' (vous)' : ''}', style: TextStyle(color: p.text)), trailing: Text('${x['points']} pts · ${x['level']}', style: TextStyle(color: p.muted))),
      ])),
    ]);
  }
}

class _SavingsTab extends ConsumerWidget {
  const _SavingsTab();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    return ListView(padding: const EdgeInsets.all(16), children: [
      Text('L\'épargne est un compartiment de votre portefeuille: ce n\'est pas un dépôt bancaire rémunéré. Les fonds épargnés ne sont pas dépensables tant que vous ne les retirez pas de l\'objectif.', style: TextStyle(color: p.muted, fontSize: 12)),
      const SizedBox(height: 12),
      KButton('Nouvel objectif', icon: Icons.add, onPressed: () => _createGoal(context, ref)),
      asyncBody(ref.watch(goalsP), (rows) => Column(children: [
        for (final g in rows) Padding(padding: const EdgeInsets.only(top: 12), child: KCard(child: Row(children: [
          Ring(n(g['target_amount']) == 0 ? 0 : (n(g['saved']) / n(g['target_amount'])).toDouble(), p.primary, p.surface2, size: 84, child: Text('${(n(g['target_amount']) == 0 ? 0 : n(g['saved']) / n(g['target_amount']) * 100).round()}%', style: TextStyle(color: p.text, fontWeight: FontWeight.w800))),
          const SizedBox(width: 14),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(s(g['name']), style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 16)),
            Text('${money(g['saved'], s(g['currency']))} / ${money(g['target_amount'], s(g['currency']))} · ${g['status']}', style: TextStyle(color: p.muted, fontSize: 12)),
            if (n(g['auto_percent']) > 0 || n(g['auto_fixed']) > 0) Text('Auto: ${g['auto_percent']}% + ${g['auto_fixed']} par entrée d\'argent', style: TextStyle(color: p.muted, fontSize: 11)),
            Row(children: [
              TextButton(onPressed: () async { final v = await promptDialog(context, 'Montant à épargner', type: TextInputType.number); if (v != null && v.isNotEmpty && context.mounted) await guard(context, () async { await rpc('deposit_to_goal', {'p_goal': g['id'], 'p_amount': num.parse(v)}); refreshAll(ref); }, ok: 'Épargné'); }, child: const Text('Ajouter')),
              TextButton(onPressed: () async { final v = await promptDialog(context, 'Montant à retirer', type: TextInputType.number); if (v != null && v.isNotEmpty && context.mounted) await guard(context, () async { await rpc('withdraw_from_goal', {'p_goal': g['id'], 'p_amount': num.parse(v)}); refreshAll(ref); }, ok: 'Retiré vers le portefeuille'); }, child: const Text('Retirer')),
            ]),
          ])),
        ]))),
      ])),
    ]);
  }

  Future<void> _createGoal(BuildContext context, WidgetRef ref) async {
    final name = TextEditingController(), target = TextEditingController(), pct = TextEditingController(text: '0'), fixed = TextEditingController(text: '0');
    String cur = 'HTG';
    await showDialog(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) => AlertDialog(
      title: const Text('Nouvel objectif'),
      content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: name, decoration: const InputDecoration(labelText: 'Nom')),
        TextField(controller: target, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Montant cible')),
        Row(children: [for (final c in ['HTG', 'USD']) Padding(padding: const EdgeInsets.only(right: 8, top: 8), child: ChoiceChip(label: Text(c), selected: cur == c, onSelected: (_) => set(() => cur = c)))]),
        TextField(controller: pct, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: '% automatique par entrée d\'argent')),
        TextField(controller: fixed, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Montant fixe automatique')),
      ])),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')), FilledButton(onPressed: () async {
        Navigator.pop(ctx);
        await guard(context, () async { await rpc('create_savings_goal', {'p_name': name.text.trim(), 'p_target': num.parse(target.text), 'p_currency': cur, 'p_percent': num.tryParse(pct.text) ?? 0, 'p_fixed': num.tryParse(fixed.text) ?? 0, 'p_date': null}); ref.invalidate(goalsP); }, ok: 'Objectif créé');
      }, child: const Text('Créer'))],
    )));
  }
}
