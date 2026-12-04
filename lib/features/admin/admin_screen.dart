import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api.dart';
import '../../core/providers.dart';
import '../../shared/ui.dart';

final _dashP = FutureProvider.autoDispose<M>((ref) async => Map<String, dynamic>.from(await rpc('admin_dashboard') as Map));
final _pendKycP = FutureProvider.autoDispose<Rows>((ref) async => await sb.from('user_kyc').select('*, profiles(full_name,email)').eq('status', 'en_cours').order('submitted_at'));
final _pendBizP = FutureProvider.autoDispose<Rows>((ref) async => await sb.from('businesses').select().eq('status', 'en_verification'));
final _feesP = FutureProvider.autoDispose<Rows>((ref) async => await sb.from('fee_schedules').select().eq('active', true).order('tx_type'));
final _auditP = FutureProvider.autoDispose<Rows>((ref) async => await sb.from('admin_audit_logs').select().order('created_at', ascending: false).limit(40));
final _opsP = FutureProvider.autoDispose<M>((ref) async => Map<String, dynamic>.from(await rpc('admin_pending_ops') as Map));
final _allTicketsP = FutureProvider.autoDispose<Rows>((ref) async => await sb.from('support_tickets').select().neq('status', 'resolu').order('updated_at'));

class AdminScreen extends ConsumerWidget {
  const AdminScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    final roles = ref.watch(rolesP).valueOrNull ?? [];
    final isAdmin = roles.contains('admin');
    return DefaultTabController(length: 8, child: Scaffold(
      backgroundColor: p.bg,
      appBar: AppBar(backgroundColor: p.bg, foregroundColor: p.text, elevation: 0, title: const Text('Administration', style: TextStyle(fontWeight: FontWeight.w700)),
        bottom: TabBar(isScrollable: true, labelColor: p.primary, unselectedLabelColor: p.muted, indicatorColor: p.primary, tabs: const [Tab(text: 'Tableau'), Tab(text: 'Utilisateurs'), Tab(text: 'KYC'), Tab(text: 'Opérations'), Tab(text: 'Tarifs'), Tab(text: 'Cartes & Taux'), Tab(text: 'Prestataires'), Tab(text: 'Audit')])),
      body: SafeArea(child: !isAdmin ? Center(child: Text('Accès administrateur requis.', style: TextStyle(color: p.muted))) : const TabBarView(children: [_Dash(), _Users(), _Kyc(), _Ops(), _Fees(), _CardsAdmin(), _Providers(), _Audit()])),
    ));
  }
}

class _Dash extends ConsumerWidget {
  const _Dash();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    return RefreshIndicator(onRefresh: () async => ref.invalidate(_dashP), child: asyncBody(ref.watch(_dashP), (d) {
      Widget k(String l, dynamic v) => KCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(s(v), style: TextStyle(color: p.text, fontSize: 22, fontWeight: FontWeight.w800)), Text(l, style: TextStyle(color: p.muted, fontSize: 12))]));
      String m(dynamic v) => v is Map && v.isNotEmpty ? v.entries.map((e) => money(e.value, '${e.key}')).join(' · ') : '—';
      return ListView(padding: const EdgeInsets.all(16), children: [
        GridView.count(crossAxisCount: 2, shrinkWrap: true, physics: const NeverScrollableScrollPhysics(), mainAxisSpacing: 10, crossAxisSpacing: 10, childAspectRatio: 1.9, children: [
          k('Inscrits', d['users']), k('Nouveaux (30 j)', d['users_30d']), k('Actifs (30 j)', d['active_30d']), k('KYC en attente', d['kyc_pending']), k('Comptes restreints', d['restricted']),
          k('Entreprises', d['businesses']), k('Entreprises à vérifier', d['businesses_pending']), k('Cartes', d['cards']), k('Tickets ouverts', d['tickets_open']), k('Dépôts en attente', d['pending_deposits']), k('Retraits en attente', d['pending_withdrawals']),
        ]),
        const SizedBox(height: 10), k('Volume 30 j', m(d['volume_30d'])), const SizedBox(height: 8), k('Frais 30 j', m(d['fees_30d'])), const SizedBox(height: 8), k('Commissions 30 j', m(d['commissions_30d'])), const SizedBox(height: 8), k('Cashback 30 j', m(d['cashback_30d'])),
        const SizedBox(height: 12),
        KButton('Lancer le rapprochement du ledger', icon: Icons.fact_check_outlined, onPressed: () => guard(context, () async {
          final r = await rpc('admin_run_reconciliation') as List;
          if (!context.mounted) return;
          await showDialog(context: context, builder: (ctx) => AlertDialog(title: Text(r.isEmpty ? 'Aucune anomalie' : '${r.length} anomalie(s)'), content: SingleChildScrollView(child: Text(r.isEmpty ? 'Le grand livre est équilibré et les soldes concordent avec les écritures.' : r.map((e) => '$e').join('\n'))), actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Fermer'))]));
        })),
      ]);
    }));
  }
}

class _Users extends ConsumerStatefulWidget {
  const _Users();
  @override
  ConsumerState<_Users> createState() => _UsersState();
}
class _UsersState extends ConsumerState<_Users> {
  final q = TextEditingController();
  Rows rows = [];
  Future<void> load() async { await guard(context, () async { final r = await rpc('admin_users', {'p_search': q.text.trim(), 'p_limit': 30}) as List; setState(() => rows = r.map((e) => Map<String, dynamic>.from(e as Map)).toList()); }); }
  @override
  void initState() { super.initState(); WidgetsBinding.instance.addPostFrameCallback((_) => load()); }
  @override
  Widget build(BuildContext context) {
    final p = ref.watch(paletteProvider);
    return ListView(padding: const EdgeInsets.all(16), children: [
      Row(children: [Expanded(child: KField(q, 'Rechercher (nom, e-mail, téléphone)', icon: Icons.search, onChanged: (_) {})), IconButton(onPressed: load, icon: Icon(Icons.search, color: p.primary))]),
      for (final u in rows) Padding(padding: const EdgeInsets.only(bottom: 8), child: KCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${u['full_name']} · ${u['email']}', style: TextStyle(color: p.text, fontWeight: FontWeight.w700)),
        Text('${u['status']} · KYC ${u['kyc_status']} (niv. ${u['kyc_level']}) · ${u['referral_code']}', style: TextStyle(color: p.muted, fontSize: 12)),
        Wrap(spacing: 6, children: [for (final st in ['active', 'restricted', 'suspended']) if (st != u['status']) ActionChip(label: Text(st), onPressed: () async {
          final reason = await promptDialog(context, 'Justification ($st)');
          if (reason == null || reason.isEmpty || !context.mounted) return;
          await guard(context, () async { await rpc('admin_set_user_status', {'p_user': u['id'], 'p_status': st, 'p_reason': reason}); await load(); }, ok: 'Statut mis à jour');
        })]),
      ]))),
    ]);
  }
}

class _Kyc extends ConsumerWidget {
  const _Kyc();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    Future<void> decide(String id, String d, int lvl) async {
      final note = await promptDialog(context, 'Note ($d)');
      if (note == null || !context.mounted) return;
      await guard(context, () async { await rpc('admin_review_kyc', {'p_kyc': id, 'p_decision': d, 'p_note': note, 'p_level': lvl}); ref.invalidate(_pendKycP); }, ok: 'Décision enregistrée');
    }
    return ListView(padding: const EdgeInsets.all(16), children: [
      const Section('KYC à examiner'),
      asyncBody(ref.watch(_pendKycP), (rows) => rows.isEmpty ? Text('Aucun dossier en attente.', style: TextStyle(color: p.muted)) : Column(children: [
        for (final k in rows) FutureBuilder<Rows>(future: sb.from('kyc_documents').select().eq('kyc_id', k['id']), builder: (c, snap) => Padding(padding: const EdgeInsets.only(bottom: 10), child: KCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${(k['profiles'] as Map?)?['full_name'] ?? ''} · ${k['doc_type']}', style: TextStyle(color: p.text, fontWeight: FontWeight.w700)), Text('${k['full_name']} · né(e) ${k['birth_date']} · ${k['address']}', style: TextStyle(color: p.muted, fontSize: 12)),
          Wrap(spacing: 6, children: [for (final d in snap.data ?? []) ActionChip(avatar: const Icon(Icons.image_outlined, size: 16), label: Text(s(d['kind'])), onPressed: () async { final u = await sb.storage.from('kyc').createSignedUrl(s(d['storage_path']), 120); await openUrl(u); })]),
          Row(children: [TextButton(onPressed: () => decide(s(k['id']), 'verifie', 1), child: const Text('Niveau 1')), TextButton(onPressed: () => decide(s(k['id']), 'verifie', 2), child: const Text('Niveau 2')), TextButton(onPressed: () => decide(s(k['id']), 'complement_requis', 0), child: const Text('Complément')), TextButton(onPressed: () => decide(s(k['id']), 'refuse', 0), child: Text('Refuser', style: TextStyle(color: p.negative)))]),
        ])))),
      ])),
      const Section('Entreprises à vérifier'),
      asyncBody(ref.watch(_pendBizP), (rows) => rows.isEmpty ? Text('Aucune entreprise en attente.', style: TextStyle(color: p.muted)) : Column(children: [
        for (final b in rows) KCard(child: Row(children: [Expanded(child: Text('${b['legal_name']} · ${b['legal_id'] ?? ''}', style: TextStyle(color: p.text))),
          TextButton(onPressed: () => guard(context, () async { await rpc('admin_review_business', {'p_biz': b['id'], 'p_status': 'verifie', 'p_note': null}); ref.invalidate(_pendBizP); }), child: const Text('Valider')),
          TextButton(onPressed: () => guard(context, () async { await rpc('admin_review_business', {'p_biz': b['id'], 'p_status': 'refuse', 'p_note': null}); ref.invalidate(_pendBizP); }), child: Text('Refuser', style: TextStyle(color: p.negative)))])),
      ])),
      const Section('Tickets ouverts'),
      asyncBody(ref.watch(_allTicketsP), (rows) => Column(children: [for (final t in rows) ListTile(contentPadding: EdgeInsets.zero, title: Text(s(t['subject']), style: TextStyle(color: p.text)), subtitle: Text('${t['status']} · ${t['priority']}', style: TextStyle(color: p.muted, fontSize: 12)), onTap: () => context.push('/ticket/${t['id']}'))])),
    ]);
  }
}

class _Ops extends ConsumerWidget {
  const _Ops();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    return RefreshIndicator(onRefresh: () async => ref.invalidate(_opsP), child: asyncBody(ref.watch(_opsP), (d) {
      Widget list(String title, String key) {
        final rows = (d[key] as List).cast<Map>();
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Section(title), if (rows.isEmpty) Text('Aucune opération en attente.', style: TextStyle(color: p.muted)), for (final r in rows) ListTile(dense: true, contentPadding: EdgeInsets.zero, title: Text('${r['reference']} · ${money(r['amount'], s(r['currency']))}', style: TextStyle(color: p.text)), subtitle: Text('${r['provider']} · ${r['status']} · ${shortDate(r['created_at'])}', style: TextStyle(color: p.muted, fontSize: 12)))]);
      }
      return ListView(padding: const EdgeInsets.all(16), children: [
        KButton('Rapprocher les dépôts en attente', icon: Icons.sync, secondary: true, onPressed: () => guard(context, () async { final r = await callFn('verify-provider-transaction', {'all': true}); if (context.mounted) context.toast(r['ok'] == true ? '${r['checked']} vérifié(s), ${r['confirmed']} confirmé(s)' : s(r['message'])); ref.invalidate(_opsP); })),
        list('Dépôts', 'deposits'), list('Retraits', 'withdrawals'), list('Services', 'orders'),
        const Section('Remboursement'),
        Text('Un remboursement crée des écritures compensatoires; aucune écriture n\'est modifiée.', style: TextStyle(color: p.muted, fontSize: 12)),
        KButton('Rembourser une transaction (ID)', secondary: true, onPressed: () async {
          final id = await promptDialog(context, 'ID de la transaction (UUID)'); if (id == null || id.isEmpty || !context.mounted) return;
          final reason = await promptDialog(context, 'Justification'); if (reason == null || reason.isEmpty || !context.mounted) return;
          await guard(context, () async { await rpc('admin_refund', {'p_tx': id, 'p_reason': reason}); }, ok: 'Remboursement effectué');
        }),
      ]);
    }));
  }
}

class _Fees extends ConsumerWidget {
  const _Fees();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    return ListView(padding: const EdgeInsets.all(16), children: [
      KCard(child: Row(children: [Expanded(child: Text('Date de lancement: ${longDate(ref.watch(feePhaseP).valueOrNull?['launch_date'])} · fin de la phase de lancement: ${longDate(ref.watch(feePhaseP).valueOrNull?['launch_end'])}', style: TextStyle(color: p.text, fontSize: 12.5))),
        TextButton(onPressed: () async { final d = await promptDialog(context, 'Date de lancement (AAAA-MM-JJ)', hint: '2026-12-15'); if (d == null || d.isEmpty || !context.mounted) return; final reason = await promptDialog(context, 'Justification'); if (reason == null || reason.isEmpty || !context.mounted) return; await guard(context, () async { await rpc('admin_set_launch_date', {'p_date': d, 'p_reason': reason}); ref.invalidate(feePhaseP); }, ok: 'Date enregistrée'); }, child: const Text('Modifier'))])),
      const SizedBox(height: 8),
      Text('Chaque modification crée une nouvelle version et n\'est pas rétroactive. Les valeurs initiales sont des valeurs de départ à faire valider.', style: TextStyle(color: p.muted, fontSize: 12)),
      asyncBody(ref.watch(_feesP), (rows) => Column(children: [
        for (final f in rows) Padding(padding: const EdgeInsets.only(top: 8), child: KCard(child: Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('${f['tx_type']} ${f['currency'] ?? '(toutes devises)'}${f['phase'] == null ? '' : f['phase'] == 'launch' ? ' · phase de lancement' : ' · tarif normal'}', style: TextStyle(color: p.text, fontWeight: FontWeight.w700)), Text('${f['percent']}% + ${f['fixed']} · min ${f['min_fee']} · v${f['version']}', style: TextStyle(color: p.muted, fontSize: 12))])),
          TextButton(onPressed: () async {
            final pct = await promptDialog(context, 'Nouveau pourcentage pour ${f['tx_type']}', type: TextInputType.number); if (pct == null || pct.isEmpty || !context.mounted) return;
            final reason = await promptDialog(context, 'Justification'); if (reason == null || reason.isEmpty || !context.mounted) return;
            await guard(context, () async { await rpc('admin_set_fee', {'p_type': f['tx_type'], 'p_currency': f['currency'], 'p_percent': num.parse(pct), 'p_fixed': f['fixed'], 'p_min': f['min_fee'], 'p_max': f['max_fee'], 'p_reason': reason, 'p_phase': f['phase']}); ref.invalidate(_feesP); }, ok: 'Nouvelle version enregistrée');
          }, child: const Text('Modifier')),
        ]))),
      ])),
    ]);
  }
}

class _Providers extends ConsumerWidget {
  const _Providers();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    final st = ref.watch(settingsP).valueOrNull;
    final ms = (st?['modules_state'] as Map?) ?? {};
    return ListView(padding: const EdgeInsets.all(16), children: [
      Text('Activez un module uniquement quand le contrat, les identifiants et les tests sont validés. L\'application affiche cet état aux utilisateurs.', style: TextStyle(color: p.muted, fontSize: 12)),
      for (final e in ms.entries) Padding(padding: const EdgeInsets.only(top: 8), child: KCard(child: Row(children: [
        Expanded(child: Text('${e.key}', style: TextStyle(color: p.text, fontWeight: FontWeight.w700))),
        for (final v in const ['operationnel', 'configuration_requise', 'indisponible']) Padding(padding: const EdgeInsets.only(left: 4), child: ChoiceChip(label: Text(v == 'operationnel' ? 'ON' : v == 'indisponible' ? 'OFF' : 'CFG', style: const TextStyle(fontSize: 11)), selected: e.value == v, onSelected: (_) => guard(context, () async { await rpc('admin_set_module_state', {'p_module': e.key, 'p_state': v}); ref.invalidate(settingsP); })))
      ]))),
      const Section('Santé des prestataires'),
      FutureBuilder<Rows>(future: sb.from('payment_providers').select(), builder: (c, snap) => Column(children: [for (final r in snap.data ?? []) ListTile(contentPadding: EdgeInsets.zero, title: Text(s(r['label']), style: TextStyle(color: p.text)), subtitle: Text('dernière synchro: ${r['last_sync'] == null ? 'jamais' : shortDate(r['last_sync'])}${r['last_error'] != null ? '\nErreur: ${r['last_error']}' : ''}', style: TextStyle(color: p.muted, fontSize: 12)))])),
    ]);
  }
}

class _Audit extends ConsumerWidget {
  const _Audit();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    return asyncBody(ref.watch(_auditP), (rows) => ListView(padding: const EdgeInsets.all(16), children: [
      for (final r in rows) ListTile(dense: true, contentPadding: EdgeInsets.zero, title: Text('${r['action']} · ${r['target_type'] ?? ''} ${r['target_id'] ?? ''}', style: TextStyle(color: p.text)), subtitle: Text('${r['reason'] ?? ''} · ${shortDate(r['created_at'])}', style: TextStyle(color: p.muted, fontSize: 12))),
    ]));
  }
}

final _cardPricingP = FutureProvider.autoDispose<Rows>((ref) async => await sb.from('card_pricing').select().eq('active', true).order('kind').order('rank'));
final _issuanceAllP = FutureProvider.autoDispose<Rows>((ref) async => await sb.from('card_issuance_requests').select().order('created_at', ascending: false).limit(30));

class _CardsAdmin extends ConsumerWidget {
  const _CardsAdmin();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    final prog = (ref.watch(settingsP).valueOrNull?['card_program'] as Map?) ?? {};
    Future<void> editPricing(Map<String, dynamic> r) async {
      final cf = TextEditingController(text: '${r['creation_fee']}'), fu = TextEditingController(text: '${r['initial_funding']}'), ex = TextEditingController(text: '${r['extra_fee']}'), pc = TextEditingController(text: '${r['provider_cost']}'), rs = TextEditingController();
      bool inc = r['funding_included'] == true;
      await showDialog(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) => AlertDialog(
        title: Text('Tarif ${r['kind']} · ${r['rank']} · ${r['brand'] ?? 'toutes marques'}'),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: cf, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Frais de création (USD)')),
          TextField(controller: fu, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Recharge initiale automatique (USD, 0 = aucune)')),
          SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Recharge incluse dans le prix', style: TextStyle(fontSize: 13)), value: inc, onChanged: (v) => set(() => inc = v)),
          TextField(controller: ex, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Frais supplémentaires (USD)')),
          TextField(controller: pc, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Coût fournisseur (USD, pour la marge)')),
          TextField(controller: rs, decoration: const InputDecoration(labelText: 'Justification (obligatoire)')),
        ])),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')), FilledButton(onPressed: () async {
          Navigator.pop(ctx);
          await guard(context, () async { await rpc('admin_set_card_pricing', {'p_kind': r['kind'], 'p_rank': r['rank'], 'p_brand': r['brand'], 'p_creation_fee': num.parse(cf.text), 'p_initial_funding': num.parse(fu.text), 'p_funding_included': inc, 'p_extra_fee': num.parse(ex.text), 'p_provider_cost': num.parse(pc.text), 'p_reason': rs.text.trim()}); ref.invalidate(_cardPricingP); }, ok: 'Nouvelle version enregistrée');
        }, child: const Text('Enregistrer'))],
      )));
    }
    Future<void> setProg(String k, dynamic v) async {
      final reason = await promptDialog(context, 'Justification');
      if (reason == null || reason.isEmpty || !context.mounted) return;
      await guard(context, () async { await rpc('admin_set_card_program', {'p_value': {...prog, k: v}, 'p_reason': reason}); ref.invalidate(settingsP); }, ok: 'Programme mis à jour');
    }
    Future<void> editFx(String ch, String dir, dynamic cur) async {
      final v = await promptDialog(context, 'Taux $ch ($dir): HTG pour 1 USD', type: const TextInputType.numberWithOptions(decimal: true), hint: '${cur ?? ''}');
      if (v == null || v.isEmpty || !context.mounted) return;
      final reason = await promptDialog(context, 'Justification');
      if (reason == null || reason.isEmpty || !context.mounted) return;
      await guard(context, () async { await rpc('admin_set_fx_rate', {'p_channel': ch, 'p_direction': dir, 'p_rate': num.parse(v), 'p_reason': reason}); ref.invalidate(fxRatesP); }, ok: 'Taux enregistré');
    }
    final fx = ref.watch(fxRatesP).valueOrNull ?? [];
    dynamic rateOf(String ch, String dir) { final m = fx.where((e) => e['channel'] == ch && e['direction'] == dir).toList(); return m.isEmpty ? null : m.first['rate']; }
    return ListView(padding: const EdgeInsets.all(16), children: [
      const Section('Programme cartes'),
      KCard(child: Column(children: [
        SwitchListTile(contentPadding: EdgeInsets.zero, title: Text('Création de cartes activée', style: TextStyle(color: p.text)), value: prog['creation_enabled'] != false, onChanged: (v) => setProg('creation_enabled', v)),
        SwitchListTile(contentPadding: EdgeInsets.zero, title: Text('Recharge initiale automatique', style: TextStyle(color: p.text)), value: prog['initial_funding_enabled'] != false, onChanged: (v) => setProg('initial_funding_enabled', v)),
        ListTile(contentPadding: EdgeInsets.zero, title: Text('Cartes max par utilisateur: ${prog['max_cards_per_user'] ?? 5}', style: TextStyle(color: p.text)), trailing: const Icon(Icons.edit, size: 18), onTap: () async { final v = await promptDialog(context, 'Nombre maximal', type: TextInputType.number); if (v != null && v.isNotEmpty) setProg('max_cards_per_user', int.tryParse(v) ?? 5); }),
      ])),
      const Section('Tarifs de création'),
      asyncBody(ref.watch(_cardPricingP), (rows) => Column(children: [
        for (final r in rows) Padding(padding: const EdgeInsets.only(bottom: 8), child: KCard(onTap: () => editPricing(r), child: Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${r['kind']} · ${r['rank']} · ${r['brand'] ?? 'toutes marques'} (v${r['version']})', style: TextStyle(color: p.text, fontWeight: FontWeight.w700)),
            Text('Création ${money(r['creation_fee'], 'USD')} · Recharge ${money(r['initial_funding'], 'USD')}${r['funding_included'] == true ? ' (incluse)' : ''} · Extra ${money(r['extra_fee'], 'USD')} · Coût ${money(r['provider_cost'], 'USD')}', style: TextStyle(color: p.muted, fontSize: 12)),
            Builder(builder: (_) {
              final tot = r['funding_included'] == true ? n(r['creation_fee']) + n(r['extra_fee']) : n(r['creation_fee']) + n(r['extra_fee']) + n(r['initial_funding']);
              final rev = r['funding_included'] == true ? tot - n(r['initial_funding']) : n(r['creation_fee']) + n(r['extra_fee']);
              return Text('Client paie ${money(tot, 'USD')} · marge brute estimée ${money(rev - n(r['provider_cost']), 'USD')}', style: TextStyle(color: p.primary, fontSize: 12, fontWeight: FontWeight.w700));
            }),
          ])), const Icon(Icons.edit, size: 18),
        ]))),
      ])),
      const Section('Taux de change HTG / USD par canal'),
      Text('1 USD = X HTG. Dépôt: crédit = HTG payés ÷ taux. Retrait: débit = HTG versés ÷ taux.', style: TextStyle(color: p.muted, fontSize: 12)),
      for (final ch in const ['moncash', 'natcash']) Padding(padding: const EdgeInsets.only(top: 8), child: KCard(child: Row(children: [
        Expanded(child: Text(ch, style: TextStyle(color: p.text, fontWeight: FontWeight.w700))),
        TextButton(onPressed: () => editFx(ch, 'deposit', rateOf(ch, 'deposit')), child: Text('Dépôt: ${rateOf(ch, 'deposit') ?? 'non défini'}')),
        TextButton(onPressed: () => editFx(ch, 'withdrawal', rateOf(ch, 'withdrawal')), child: Text('Retrait: ${rateOf(ch, 'withdrawal') ?? 'non défini'}')),
      ]))),
      const Section('Liquidités cartes'),
      KButton('Voir le solde du compte émetteur (USD)', secondary: true, icon: Icons.account_balance_wallet_outlined, onPressed: () => guard(context, () async {
        final r = await callFn('card-action', {'action': 'balance'});
        if (!context.mounted) return;
        await showDialog(context: context, builder: (ctx) => AlertDialog(title: const Text('Liquidités'), content: Text(r['ok'] == true ? 'Solde disponible: ${money(r['balance'], 'USD')}\nIl doit couvrir la recharge initiale de chaque nouvelle carte.' : s(r['message'])), actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Fermer'))]));
      })),
      const Section('Demandes de cartes'),
      asyncBody(ref.watch(_issuanceAllP), (rows) => Column(children: [
        for (final r in rows) ListTile(dense: true, contentPadding: EdgeInsets.zero, title: Text('${r['reference']} · ${r['brand']} · ${money(r['total_amount'], 'USD')}', style: TextStyle(color: p.text)), subtitle: Text('${r['status']} · ${shortDate(r['created_at'])}${s(r['error']).isEmpty ? '' : '\n${r['error']}'}', style: TextStyle(color: p.muted, fontSize: 12)),
          trailing: r['status'] == 'creation_en_cours' ? TextButton(onPressed: () async { final reason = await promptDialog(context, 'Annuler (carte non créée chez l\'émetteur): justification'); if (reason == null || reason.isEmpty || !context.mounted) return; await guard(context, () async { await rpc('admin_fail_issuance', {'p_ref': r['reference'], 'p_reason': reason}); ref.invalidate(_issuanceAllP); }, ok: 'Demande annulée, fonds libérés'); }, child: const Text('Annuler')) : r['status'] == 'financement_echoue' ? TextButton(onPressed: () async { final reason = await promptDialog(context, 'Libérer les fonds réservés: justification'); if (reason == null || reason.isEmpty || !context.mounted) return; await guard(context, () async { await rpc('admin_release_issuance_funding', {'p_ref': r['reference'], 'p_reason': reason}); ref.invalidate(_issuanceAllP); }, ok: 'Fonds libérés'); }, child: const Text('Libérer')) : null),
      ])),
    ]);
  }
}
