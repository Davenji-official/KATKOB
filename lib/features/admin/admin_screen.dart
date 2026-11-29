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
    return DefaultTabController(length: 7, child: Scaffold(
      backgroundColor: p.bg,
      appBar: AppBar(backgroundColor: p.bg, foregroundColor: p.text, elevation: 0, title: const Text('Administration', style: TextStyle(fontWeight: FontWeight.w700)),
        bottom: TabBar(isScrollable: true, labelColor: p.primary, unselectedLabelColor: p.muted, indicatorColor: p.primary, tabs: const [Tab(text: 'Tableau'), Tab(text: 'Utilisateurs'), Tab(text: 'KYC'), Tab(text: 'Opérations'), Tab(text: 'Tarifs'), Tab(text: 'Prestataires'), Tab(text: 'Audit')])),
      body: SafeArea(child: !isAdmin ? Center(child: Text('Accès administrateur requis.', style: TextStyle(color: p.muted))) : const TabBarView(children: [_Dash(), _Users(), _Kyc(), _Ops(), _Fees(), _Providers(), _Audit()])),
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
        KButton('Rapprocher les dépôts MonCash', icon: Icons.sync, secondary: true, onPressed: () => guard(context, () async { final r = await callFn('verify-provider-transaction', {'all': true}); if (context.mounted) context.toast(r['ok'] == true ? '${r['checked']} vérifié(s), ${r['confirmed']} confirmé(s)' : s(r['message'])); ref.invalidate(_opsP); })),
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
      Text('Chaque modification crée une nouvelle version et n\'est pas rétroactive. Les valeurs initiales sont des valeurs de départ à faire valider.', style: TextStyle(color: p.muted, fontSize: 12)),
      asyncBody(ref.watch(_feesP), (rows) => Column(children: [
        for (final f in rows) Padding(padding: const EdgeInsets.only(top: 8), child: KCard(child: Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('${f['tx_type']} ${f['currency'] ?? '(toutes devises)'}', style: TextStyle(color: p.text, fontWeight: FontWeight.w700)), Text('${f['percent']}% + ${f['fixed']} · min ${f['min_fee']} · v${f['version']}', style: TextStyle(color: p.muted, fontSize: 12))])),
          TextButton(onPressed: () async {
            final pct = await promptDialog(context, 'Nouveau pourcentage pour ${f['tx_type']}', type: TextInputType.number); if (pct == null || pct.isEmpty || !context.mounted) return;
            final reason = await promptDialog(context, 'Justification'); if (reason == null || reason.isEmpty || !context.mounted) return;
            await guard(context, () async { await rpc('admin_set_fee', {'p_type': f['tx_type'], 'p_currency': f['currency'], 'p_percent': num.parse(pct), 'p_fixed': f['fixed'], 'p_min': f['min_fee'], 'p_max': f['max_fee'], 'p_reason': reason}); ref.invalidate(_feesP); }, ok: 'Nouvelle version enregistrée');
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
