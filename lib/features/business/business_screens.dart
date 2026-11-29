import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api.dart';
import '../../core/i18n.dart';
import '../../core/providers.dart';
import '../../shared/ui.dart';

class BusinessListScreen extends ConsumerWidget {
  const BusinessListScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    return KPage(
      title: L.t('business'),
      actions: [IconButton(icon: const Icon(Icons.add), onPressed: () => _create(context, ref))],
      body: asyncBody(ref.watch(businessesP), (rows) => rows.isEmpty
          ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.business_center_outlined, size: 56, color: p.muted), const SizedBox(height: 10),
              Text('Aucun compte entreprise', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 16)), const SizedBox(height: 14),
              KButton('Créer un compte entreprise', onPressed: () => _create(context, ref)),
            ])))
          : ListView(padding: const EdgeInsets.all(16), children: [
              for (final b in rows) Padding(padding: const EdgeInsets.only(bottom: 10), child: KCard(onTap: () => context.push('/business/${b['id']}'), child: Row(children: [
                CircleAvatar(backgroundColor: p.surface2, child: Icon(Icons.apartment, color: p.primary)), const SizedBox(width: 12),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(s(b['legal_name']), style: TextStyle(color: p.text, fontWeight: FontWeight.w700)), Text('Statut: ${b['status']}', style: TextStyle(color: p.muted, fontSize: 12))])),
                Icon(Icons.chevron_right, color: p.muted),
              ]))),
            ])),
    );
  }

  Future<void> _create(BuildContext context, WidgetRef ref) async {
    final name = TextEditingController(), legal = TextEditingController(), addr = TextEditingController();
    await showDialog(context: context, builder: (ctx) => AlertDialog(
      title: const Text('Nouvelle entreprise'),
      content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: name, decoration: const InputDecoration(labelText: 'Raison sociale')),
        TextField(controller: legal, decoration: const InputDecoration(labelText: 'Identifiant légal (NIF…)')),
        TextField(controller: addr, decoration: const InputDecoration(labelText: 'Adresse')),
      ])),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')), FilledButton(onPressed: () async {
        Navigator.pop(ctx);
        await guard(context, () async { await rpc('create_business', {'p_name': name.text.trim(), 'p_country': 'HT', 'p_address': addr.text.trim(), 'p_legal_id': legal.text.trim()}); ref.invalidate(businessesP); }, ok: 'Entreprise créée: en attente de vérification');
      }, child: const Text('Créer'))],
    ));
  }
}

final _bizBalP = FutureProvider.autoDispose.family<Rows, String>((ref, id) async => await sb.from('ledger_accounts').select().eq('business_id', id));
final _bizMembersP = FutureProvider.autoDispose.family<Rows, String>((ref, id) async => await sb.from('business_members').select('*, profiles(full_name,email)').eq('business_id', id));
final _bizBatchesP = FutureProvider.autoDispose.family<Rows, String>((ref, id) async => await sb.from('bulk_payment_batches').select('*, bulk_payment_items(*)').eq('business_id', id).order('created_at', ascending: false));
final _bizInvP = FutureProvider.autoDispose.family<Rows, String>((ref, id) async => await sb.from('business_invoices').select().eq('business_id', id).order('created_at', ascending: false));
final _bizKeysP = FutureProvider.autoDispose.family<Rows, String>((ref, id) async => await sb.from('api_keys_metadata').select().eq('business_id', id).order('created_at', ascending: false));

class BusinessDetailScreen extends ConsumerWidget {
  final String id;
  const BusinessDetailScreen({super.key, required this.id});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    final biz = (ref.watch(businessesP).valueOrNull ?? []).where((b) => b['id'] == id).toList();
    final b = biz.isEmpty ? <String, dynamic>{} : biz.first;
    return DefaultTabController(length: 5, child: Scaffold(
      backgroundColor: p.bg,
      appBar: AppBar(backgroundColor: p.bg, foregroundColor: p.text, elevation: 0, title: Text(s(b['legal_name']).isEmpty ? L.t('business') : s(b['legal_name']), style: const TextStyle(fontWeight: FontWeight.w700)),
        bottom: TabBar(isScrollable: true, labelColor: p.primary, unselectedLabelColor: p.muted, indicatorColor: p.primary, tabs: const [Tab(text: 'Aperçu'), Tab(text: 'Facturation'), Tab(text: 'Lots'), Tab(text: 'Membres'), Tab(text: 'API')])),
      body: SafeArea(child: TabBarView(children: [_Overview(id, s(b['status'])), _Invoices(id), _Batches(id), _Members(id), _Keys(id)])),
    ));
  }
}

class _Overview extends ConsumerWidget {
  final String id, status;
  const _Overview(this.id, this.status);
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    return ListView(padding: const EdgeInsets.all(16), children: [
      if (status != 'verifie') StateBanner('configuration_requise', 'Entreprise ($status) — vérification requise pour facturer et payer en lot'),
      asyncBody(ref.watch(_bizBalP(id)), (rows) => Column(children: [
        for (final a in rows) Padding(padding: const EdgeInsets.only(bottom: 10), child: KCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Portefeuille ${a['currency']}', style: TextStyle(color: p.muted)), Text(money(n(a['balance']) - n(a['reserved']), s(a['currency'])), style: TextStyle(color: p.text, fontSize: 28, fontWeight: FontWeight.w800)),
          Row(children: [
            TextButton(onPressed: () => _move(context, ref, 'business_fund', s(a['currency']), 'Approvisionner depuis mon portefeuille'), child: const Text('Approvisionner')),
            TextButton(onPressed: () => _move(context, ref, 'business_withdraw', s(a['currency']), 'Retirer vers mon portefeuille'), child: const Text('Retirer')),
          ]),
        ]))),
      ])),
    ]);
  }
  Future<void> _move(BuildContext context, WidgetRef ref, String fn, String cur, String title) async {
    final v = await promptDialog(context, '$title ($cur)', type: TextInputType.number);
    if (v == null || v.isEmpty || !context.mounted) return;
    await guard(context, () async { await rpc(fn, {'p_biz': id, 'p_amount': num.parse(v), 'p_currency': cur}); ref.invalidate(_bizBalP(id)); refreshAll(ref); }, ok: L.t('success'));
  }
}

class _Invoices extends ConsumerWidget {
  final String id;
  const _Invoices(this.id);
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    return ListView(padding: const EdgeInsets.all(16), children: [
      KButton('Nouvelle facture / demande de paiement', icon: Icons.add, onPressed: () async {
        final cust = TextEditingController(), amt = TextEditingController(), note = TextEditingController();
        String cur = 'HTG';
        await showDialog(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) => AlertDialog(
          title: const Text('Nouvelle facture'),
          content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: cust, decoration: const InputDecoration(labelText: 'Client')),
            TextField(controller: amt, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Montant')),
            TextField(controller: note, decoration: const InputDecoration(labelText: 'Description')),
            Row(children: [for (final c in ['HTG', 'USD']) Padding(padding: const EdgeInsets.only(right: 8, top: 8), child: ChoiceChip(label: Text(c), selected: cur == c, onSelected: (_) => set(() => cur = c)))]),
          ])),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')), FilledButton(onPressed: () async {
            Navigator.pop(ctx);
            await guard(context, () async { await rpc('create_business_payment_request', {'p_biz': id, 'p_amount': num.parse(amt.text), 'p_currency': cur, 'p_note': note.text.trim(), 'p_customer': cust.text.trim()}); ref.invalidate(_bizInvP(id)); }, ok: 'Facture créée');
          }, child: const Text('Créer'))],
        )));
      }),
      const SizedBox(height: 12),
      asyncBody(ref.watch(_bizInvP(id)), (rows) => rows.isEmpty ? Text(L.t('empty'), style: TextStyle(color: p.muted)) : Column(children: [
        for (final r in rows) ListTile(contentPadding: EdgeInsets.zero, title: Text('${r['number']} · ${money(r['amount'], s(r['currency']))}', style: TextStyle(color: p.text)), subtitle: Text('${r['customer'] ?? ''} · ${r['status']}', style: TextStyle(color: p.muted, fontSize: 12))),
      ])),
    ]);
  }
}

class _Batches extends ConsumerWidget {
  final String id;
  const _Batches(this.id);
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    return ListView(padding: const EdgeInsets.all(16), children: [
      KButton('Nouveau paiement groupé (CSV)', icon: Icons.upload_file, onPressed: () async {
        final title = TextEditingController(text: 'Paiements'), csv = TextEditingController();
        String cur = 'HTG';
        await showDialog(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) => AlertDialog(
          title: const Text('Paiement groupé'),
          content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: title, decoration: const InputDecoration(labelText: 'Titre')),
            Row(children: [for (final c in ['HTG', 'USD']) Padding(padding: const EdgeInsets.only(right: 8, top: 8), child: ChoiceChip(label: Text(c), selected: cur == c, onSelected: (_) => set(() => cur = c)))]),
            TextField(controller: csv, minLines: 6, maxLines: 10, decoration: const InputDecoration(labelText: 'Une ligne par bénéficiaire', hintText: 'email_ou_telephone,montant,motif')),
          ])),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')), FilledButton(onPressed: () async {
            Navigator.pop(ctx);
            final items = <Map<String, dynamic>>[];
            for (final line in csv.text.split('\n')) {
              final c = line.split(',');
              if (c.length < 2 || c[0].trim().isEmpty) continue;
              items.add({'recipient': c[0].trim(), 'amount': num.tryParse(c[1].trim()) ?? 0, 'note': c.length > 2 ? c.sublist(2).join(',').trim() : null});
            }
            await guard(context, () async { await rpc('create_bulk_batch', {'p_biz': id, 'p_currency': cur, 'p_title': title.text.trim(), 'p_items': items}); ref.invalidate(_bizBatchesP(id)); }, ok: 'Lot créé: en attente d\'approbation');
          }, child: const Text('Importer'))],
        )));
      }),
      const SizedBox(height: 12),
      asyncBody(ref.watch(_bizBatchesP(id)), (rows) => Column(children: [
        for (final b in rows) Padding(padding: const EdgeInsets.only(bottom: 10), child: KCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [Expanded(child: Text(s(b['title']), style: TextStyle(color: p.text, fontWeight: FontWeight.w800))), Text(s(b['status']), style: TextStyle(color: p.muted))]),
          Text('${money(b['total'], s(b['currency']))} · ${(b['bulk_payment_items'] as List).length} ligne(s) · ${(b['bulk_payment_items'] as List).where((i) => i['status'] == 'invalide' || i['status'] == 'echoue').length} en erreur', style: TextStyle(color: p.muted, fontSize: 12)),
          Row(children: [
            if (b['status'] == 'en_approbation') TextButton(onPressed: () => guard(context, () async { await rpc('approve_bulk_batch', {'p_batch': b['id']}); ref.invalidate(_bizBatchesP(id)); }, ok: 'Lot approuvé'), child: const Text('Approuver')),
            if (b['status'] == 'approuve' || b['status'] == 'partiel') TextButton(onPressed: () => guard(context, () async { final r = await rpc('process_bulk_batch', {'p_batch': b['id']}); ref.invalidate(_bizBatchesP(id)); ref.invalidate(_bizBalP(id)); if (context.mounted) context.toast('Traité: ${r['paid']} payé(s), ${r['failed']} échec(s)'); }), child: const Text('Exécuter')),
          ]),
        ]))),
      ])),
    ]);
  }
}

class _Members extends ConsumerWidget {
  final String id;
  const _Members(this.id);
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    const roles = ['admin', 'accountant', 'manager', 'employee', 'viewer'];
    return ListView(padding: const EdgeInsets.all(16), children: [
      KButton('Inviter un membre', icon: Icons.person_add_alt, onPressed: () async {
        final email = TextEditingController();
        String role = 'viewer';
        await showDialog(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) => AlertDialog(
          title: const Text('Inviter'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [TextField(controller: email, decoration: const InputDecoration(labelText: 'E-mail du compte KATKOB')), Wrap(spacing: 6, children: [for (final r in roles) ChoiceChip(label: Text(r), selected: role == r, onSelected: (_) => set(() => role = r))])]),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')), FilledButton(onPressed: () async {
            Navigator.pop(ctx);
            await guard(context, () async { await rpc('invite_business_member', {'p_biz': id, 'p_email': email.text.trim(), 'p_role': role}); ref.invalidate(_bizMembersP(id)); }, ok: 'Membre ajouté');
          }, child: const Text('Inviter'))],
        )));
      }),
      const SizedBox(height: 12),
      asyncBody(ref.watch(_bizMembersP(id)), (rows) => Column(children: [
        for (final m in rows) ListTile(contentPadding: EdgeInsets.zero, leading: CircleAvatar(backgroundColor: p.surface2, child: Icon(Icons.person, color: p.primary)), title: Text(s((m['profiles'] as Map?)?['full_name']), style: TextStyle(color: p.text)), subtitle: Text('${(m['profiles'] as Map?)?['email'] ?? ''}', style: TextStyle(color: p.muted, fontSize: 12)), trailing: Text(s(m['role']), style: TextStyle(color: p.primary, fontWeight: FontWeight.w700))),
      ])),
    ]);
  }
}

class _Keys extends ConsumerWidget {
  final String id;
  const _Keys(this.id);
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    return ListView(padding: const EdgeInsets.all(16), children: [
      Text('Créez des paiements depuis votre serveur: POST {SUPABASE_URL}/functions/v1/business-api/payments avec l\'en-tête x-api-key. La clé n\'est affichée qu\'une seule fois; ne la mettez jamais dans une application ou un dépôt public.', style: TextStyle(color: p.muted, fontSize: 12)),
      const SizedBox(height: 10),
      KButton('Créer une clé API', icon: Icons.vpn_key_outlined, onPressed: () async {
        final name = await promptDialog(context, 'Nom de la clé');
        if (name == null || name.isEmpty || !context.mounted) return;
        await guard(context, () async {
          final k = await rpc('create_business_api_key', {'p_biz': id, 'p_name': name}) as String;
          ref.invalidate(_bizKeysP(id));
          if (!context.mounted) return;
          await showDialog(context: context, builder: (ctx) => AlertDialog(title: const Text('Copiez votre clé maintenant'), content: SelectableText(k), actions: [TextButton(onPressed: () { copy(ctx, k); }, child: const Text('Copier')), FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Fermer'))]));
        });
      }),
      const SizedBox(height: 12),
      asyncBody(ref.watch(_bizKeysP(id)), (rows) => Column(children: [
        for (final k in rows) ListTile(contentPadding: EdgeInsets.zero, title: Text('${k['name']} · ${k['key_prefix']}…', style: TextStyle(color: p.text)), subtitle: Text(k['revoked'] == true ? 'révoquée' : 'active · dernier usage ${k['last_used_at'] == null ? 'jamais' : shortDate(k['last_used_at'])}', style: TextStyle(color: p.muted, fontSize: 12)),
          trailing: k['revoked'] == true ? null : TextButton(onPressed: () => guard(context, () async { await rpc('revoke_business_api_key', {'p_key': k['id']}); ref.invalidate(_bizKeysP(id)); }), child: Text('Révoquer', style: TextStyle(color: p.negative)))),
      ])),
    ]);
  }
}
