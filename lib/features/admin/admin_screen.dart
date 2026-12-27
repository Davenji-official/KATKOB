import 'dart:convert';
import 'package:flutter/material.dart';
import 'admin_gains.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api.dart';
import '../../core/providers.dart';
import '../../shared/brand.dart';
import '../../shared/ui.dart';
import 'admin_kyc.dart';
import 'admin_panel.dart';
import 'admin_promos.dart';

final _dashP = FutureProvider.autoDispose<M>((ref) async => Map<String, dynamic>.from(await rpc('admin_dashboard') as Map));
final _pendKycP = FutureProvider.autoDispose<Rows>((ref) async => await sb.from('user_kyc').select('*, profiles(full_name,email)').eq('status', 'en_cours').order('submitted_at'));
final _pendBizP = FutureProvider.autoDispose<Rows>((ref) async => await sb.from('businesses').select().eq('status', 'en_verification'));
final _feesP = FutureProvider.autoDispose<Rows>((ref) async => await sb.from('fee_schedules').select().eq('active', true).order('tx_type'));
final _auditP = FutureProvider.autoDispose<Rows>((ref) async => await sb.from('admin_audit_logs').select().order('created_at', ascending: false).limit(40));
final _opsP = FutureProvider.autoDispose<M>((ref) async => Map<String, dynamic>.from(await rpc('admin_pending_ops') as Map));
final _allTicketsP = FutureProvider.autoDispose<Rows>((ref) async => await sb.from('support_tickets').select().neq('status', 'resolu').order('updated_at'));

class AdminScreen extends ConsumerStatefulWidget {
  const AdminScreen({super.key});
  @override
  ConsumerState<AdminScreen> createState() => _AdminState();
}
class _AdminState extends ConsumerState<AdminScreen> {
  M? st;
  bool loading = true, busy = false;
  final code = TextEditingController();
  String? err;
  @override
  void initState() { super.initState(); check(); }
  Future<void> check() async {
    try { final r = await rpc('admin_status'); if (mounted) setState(() { st = Map<String, dynamic>.from(r as Map); loading = false; }); }
    catch (e) { if (mounted) setState(() { err = errMsg(e); loading = false; }); }
  }
  Future<void> unlock() async {
    setState(() { busy = true; err = null; });
    try { await rpc('admin_unlock', {'p_code': code.text}); code.clear(); await check(); }
    catch (e) {
      final m = '$e';
      err = m.contains('TOO_MANY') ? 'Trop d\'essais. Réessayez dans 15 minutes.' : m.contains('INVALID_CODE') ? 'Code incorrect.' : m.contains('CODE_NOT_SET') ? 'Le code n\'est pas encore défini (voir le guide).' : 'Accès refusé.';
    }
    if (mounted) setState(() => busy = false);
  }
  Future<void> lock() async { await rpc('admin_lock'); ref.invalidate(overviewP); await check(); }
  @override
  Widget build(BuildContext context) {
    final p = ref.watch(paletteProvider);
    if (loading) return Scaffold(backgroundColor: p.bg, body: const Center(child: CircularProgressIndicator()));
    if (st?['is_admin'] != true) return KPage(title: '', body: Center(child: Text(err ?? 'Accès refusé.', style: TextStyle(color: p.muted))));
    if (st?['unlocked'] != true) {
      return KPage(title: 'Accès sécurisé', body: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 420), child: ListView(shrinkWrap: true, padding: const EdgeInsets.all(24), children: [
        Icon(Icons.shield_outlined, size: 56, color: p.primary), const SizedBox(height: 16),
        Text('Centre de contrôle', textAlign: TextAlign.center, style: TextStyle(color: p.text, fontSize: 22, fontWeight: FontWeight.w800)), const SizedBox(height: 6),
        Text('Saisissez le code administrateur.', textAlign: TextAlign.center, style: TextStyle(color: p.muted)), const SizedBox(height: 18),
        KField(code, 'Code', obscure: true, icon: Icons.key_outlined), KButton('Déverrouiller', loading: busy, onPressed: unlock),
        if (err != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(err!, textAlign: TextAlign.center, style: TextStyle(color: p.negative))),
      ]))));
    }
    return _AdminShell(onLock: lock, onExpired: check);
  }
}

class _AdminShell extends ConsumerStatefulWidget {
  final VoidCallback onLock, onExpired;
  const _AdminShell({required this.onLock, required this.onExpired});
  @override
  ConsumerState<_AdminShell> createState() => _AdminShellState();
}
class _AdminShellState extends ConsumerState<_AdminShell> with LiveRefresh<_AdminShell> {
  int section = 0;
  String filter = 'all';
  static const names = ['Moniteur', 'Finances', 'Utilisateurs', 'Opérations', 'Vérifications', 'Parrainage', 'Tarifs & taux', 'Cartes', 'Contenu & marque', 'Équipe & sécurité', 'Prestataires', 'Journal', 'Produits numériques', 'Promos & ambiance', 'Mes gains'];
  @override
  void initState() { super.initState(); live(const Duration(minutes: 1), () async { try { final r = await rpc('admin_status'); if ((r as Map)['unlocked'] != true) widget.onExpired(); } catch (_) { widget.onExpired(); } }); }
  @override
  Widget build(BuildContext context) {
    final p = ref.watch(paletteProvider);
    final body = switch (section) {
      0 => AdminMonitor(onUsers: (f) => setState(() { filter = f; section = 2; }), onGo: (i) => setState(() => section = i)),
      1 => const AdminFinance(),
      14 => const AdminGains(),
      2 => AdminUsers(key: ValueKey(filter), initialFilter: filter),
      3 => const _Ops(),
      4 => const _Kyc(),
      5 => const AdminReferral(),
      6 => const _Fees(),
      7 => const _CardsAdmin(),
      8 => const AdminContent(),
      9 => AdminTeam(onLock: widget.onLock),
      10 => const _Providers(),
      11 => const _Audit(),
      12 => const AdminProducts(),
      _ => const AdminPromos(),
    };
    return Scaffold(
      backgroundColor: p.bg,
      body: SafeArea(child: Column(children: [
        Padding(padding: const EdgeInsets.fromLTRB(12, 8, 12, 4), child: Row(children: [
          IconButton(onPressed: () => Navigator.of(context).maybePop(), icon: Icon(Icons.arrow_back, color: p.text)),
          const KLogo(height: 26), const SizedBox(width: 10),
          Expanded(child: Text('Centre de contrôle', style: TextStyle(color: p.text, fontSize: 16, fontWeight: FontWeight.w800))),
          IconButton(tooltip: 'Verrouiller', onPressed: widget.onLock, icon: Icon(Icons.lock_outline, color: p.primary)),
        ])),
        Padding(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4), child: Chips([for (var i = 0; i < names.length; i++) '$i'], '$section', (v) => setState(() => section = int.parse(v)), labelOf: (v) => names[int.parse(v)])),
        Expanded(child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 900), child: body))),
      ])),
    );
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
      const AdminKycCenter(),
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
        list('Dépôts', 'deposits'), list('Retraits', 'withdrawals'), const _OrdersQueue(),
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
      KButton('Tester la passerelle de paiement', secondary: true, icon: Icons.health_and_safety_outlined, onPressed: () => guard(context, () async {
        final r = await callFn('gateway-diagnostic', {});
        if (!context.mounted) return;
        final steps = ((r['steps'] as List?) ?? []).cast<Map>();
        await showDialog(context: context, builder: (ctx) => AlertDialog(title: const Text('Diagnostic de la passerelle'), content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (steps.isEmpty) Text(s(r['message'])),
          for (final st in steps) Padding(padding: const EdgeInsets.only(bottom: 10), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Icon(st['ok'] == true ? Icons.check_circle : Icons.cancel, color: st['ok'] == true ? Colors.green : Colors.red, size: 20), const SizedBox(width: 8), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(s(st['step']), style: const TextStyle(fontWeight: FontWeight.w700)), Text(s(st['detail']), style: const TextStyle(fontSize: 12))]))])),
        ])), actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Fermer'))]));
      })),
      const SizedBox(height: 8),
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
    final conv = (ref.watch(settingsP).valueOrNull?['convert_rates'] as Map?) ?? {};
    Future<void> setConv(Map<String, dynamic> change) async {
      final reason = await promptDialog(context, 'Justification');
      if (reason == null || reason.isEmpty || !context.mounted) return;
      await guard(context, () async { await rpc('admin_set_setting', {'p_key': 'convert_rates', 'p_value': {...conv.cast<String, dynamic>(), ...change}, 'p_reason': reason}); ref.invalidate(settingsP); }, ok: 'Conversion mise à jour');
    }
    Future<void> editConvRate(String key, String label) async {
      final v = await promptDialog(context, label, type: const TextInputType.numberWithOptions(decimal: true));
      if (v == null || v.isEmpty || !context.mounted) return;
      final nv = num.tryParse(v.replaceAll(',', '.'));
      if (nv == null || nv <= 0) { context.toast('Taux invalide'); return; }
      await setConv({key: nv});
    }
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
      const Section('Conversion interne HTG / USD (portefeuille ⇄ portefeuille)'),
      Text('Le client saisit un montant en USD. Vente: il donne des USD et reçoit des HTG au taux « USD → HTG ». Achat: il reçoit des USD et paie des HTG au taux « HTG → USD ». La commission se règle dans Frais (type « convert »).', style: TextStyle(color: p.muted, fontSize: 12)),
      KCard(child: Column(children: [
        SwitchListTile(contentPadding: EdgeInsets.zero, title: Text('Conversion activée', style: TextStyle(color: p.text)), value: conv['enabled'] != false, onChanged: (v) => setConv({'enabled': v})),
        ListTile(contentPadding: EdgeInsets.zero, title: Text('USD → HTG: 1 USD donné = ${conv['usd_to_htg'] ?? 130} HTG reçus', style: TextStyle(color: p.text)), trailing: const Icon(Icons.edit, size: 18), onTap: () => editConvRate('usd_to_htg', 'HTG reçus pour 1 USD donné')),
        ListTile(contentPadding: EdgeInsets.zero, title: Text('HTG → USD: 1 USD reçu = ${conv['htg_to_usd'] ?? 145} HTG payés', style: TextStyle(color: p.text)), trailing: const Icon(Icons.edit, size: 18), onTap: () => editConvRate('htg_to_usd', 'HTG payés pour 1 USD reçu')),
      ])),
      const Section('Test de la connexion ZiiroPay'),
      Text('Vérifie les secrets, le mode (test ou production), la connexion à ZiiroPay, le solde principal et le webhook. Aucune dépense.', style: TextStyle(color: p.muted, fontSize: 12)),
      const SizedBox(height: 6),
      KButton('Tester la connexion ZiiroPay', icon: Icons.network_check, onPressed: () => guard(context, () async {
        final r = await callFn('card-action', {'action': 'diagnose'});
        if (!context.mounted) return;
        final checks = (r['checks'] as List?) ?? [];
        final text = StringBuffer();
        if (r['ok'] != true) { text.writeln(s(r['message'])); }
        for (final c in checks) { text.writeln('${c['ok'] == true ? '[OK]' : '[ERREUR]'} ${c['name']}\n     ${c['detail']}'); }
        text.writeln('\nDernières demandes de carte:\n${const JsonEncoder.withIndent('  ').convert(r['recent_requests'] ?? [])}');
        text.writeln('\nDerniers événements ZiiroPay:\n${const JsonEncoder.withIndent('  ').convert(r['recent_events'] ?? [])}');
        await showDialog(context: context, builder: (ctx) => AlertDialog(title: const Text('Diagnostic ZiiroPay'), content: SingleChildScrollView(child: SelectableText(text.toString(), style: const TextStyle(fontSize: 12))), actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Fermer'))]));
      })),
      const SizedBox(height: 8),
      KButton('Relier une carte à une demande (secours)', secondary: true, icon: Icons.link, onPressed: () async {
        final ref0 = await promptDialog(context, 'Référence de la demande de carte (ex. CI-XXXX)');
        if (ref0 == null || ref0.isEmpty || !context.mounted) return;
        final cid = await promptDialog(context, 'Identifiant de la carte chez ZiiroPay (card_id)');
        if (cid == null || cid.isEmpty || !context.mounted) return;
        await guard(context, () async {
          final r = await callFn('card-action', {'action': 'link_card', 'reference': ref0.trim(), 'provider_card_id': cid.trim()});
          if (r['ok'] != true) throw Exception(s(r['message']));
        }, ok: 'Carte reliée');
      }),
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

final _ordersQueueP = FutureProvider.autoDispose<Rows>((ref) async => await sb.from('service_orders').select('*, profiles(full_name,email)').inFilter('status', ['en_attente', 'en_traitement']).order('created_at'));

// Commandes (recharges, factures, produits numériques) traitées par l'équipe
class _OrdersQueue extends ConsumerWidget {
  const _OrdersQueue();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    Future<void> handle(Map o, bool ok) async {
      final note = await promptDialog(context, ok ? 'Note de livraison (code, référence… visible par le client)' : 'Motif du refus');
      if (note == null || !context.mounted) return;
      await guard(context, () async { await rpc('admin_fulfill_service_order', {'p_ref': o['reference'], 'p_success': ok, 'p_note': note}); ref.invalidate(_ordersQueueP); }, ok: ok ? 'Commande livrée' : 'Commande refusée, fonds libérés');
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Section('Commandes bloquées ou à traiter (exceptions)'),
      asyncBody(ref.watch(_ordersQueueP), (rows) => rows.isEmpty ? Text('Aucune commande en attente.', style: TextStyle(color: p.muted)) : Column(children: [
        for (final o in rows) Padding(padding: const EdgeInsets.only(bottom: 8), child: KCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${o['kind']} · ${o['provider']} · ${money(o['amount'], s(o['currency']))}', style: TextStyle(color: p.text, fontWeight: FontWeight.w800)),
          Text('Cible: ${o['target']}', style: TextStyle(color: p.primary, fontWeight: FontWeight.w600)),
          Text('${(o['profiles'] as Map?)?['full_name'] ?? ''} · ${(o['profiles'] as Map?)?['email'] ?? ''} · ${shortDate(o['created_at'])}', style: TextStyle(color: p.muted, fontSize: 11.5)),
          const SizedBox(height: 6),
          Row(children: [Expanded(child: FilledButton(onPressed: () => handle(o, true), child: const Text('Marquer livré'))), const SizedBox(width: 8), OutlinedButton(onPressed: () => handle(o, false), child: const Text('Refuser'))]),
        ]))),
      ])),
    ]);
  }
}
