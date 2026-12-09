import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api.dart';
import '../../core/i18n.dart';
import '../../core/providers.dart';
import '../../shared/ui.dart';

class ServicesScreen extends ConsumerWidget {
  const ServicesScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    final st = ref.watch(settingsP).valueOrNull;
    final items = <(IconData, String, String, String)>[
      (Icons.phone_android, L.t('airtime'), '/service/airtime', 'airtime'),
      (Icons.receipt_long, L.t('bills'), '/service/bill', 'bills'),
      (Icons.shopping_bag_outlined, 'Produits numériques', '/digital', 'digital'),
      (Icons.autorenew, L.t('subscriptions'), '/subscriptions', 'wallet'),
      (Icons.call_split, L.t('split'), '/split', 'payments'),
    ];
    return KPage(title: L.t('services'), scroll: true, body: GridView.count(
      crossAxisCount: 2, shrinkWrap: true, physics: const NeverScrollableScrollPhysics(), mainAxisSpacing: 12, crossAxisSpacing: 12, childAspectRatio: 1.3,
      children: [for (final it in items) KCard(onTap: () => context.push(it.$3), child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        Icon(it.$1, color: p.primary, size: 30),
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(it.$2, style: TextStyle(color: p.text, fontWeight: FontWeight.w700)), Text(moduleState(st, it.$4) == 'operationnel' ? L.t('operational') : L.t('config_required'), style: TextStyle(color: moduleState(st, it.$4) == 'operationnel' ? p.positive : p.muted, fontSize: 11))]),
      ]))],
    ));
  }
}

// Recharge (automatique) et Factures (indisponibles tant qu'aucun fournisseur autorisé n'est branché)
class ServiceOrderScreen extends ConsumerStatefulWidget {
  final String kind;
  const ServiceOrderScreen({super.key, required this.kind});
  @override
  ConsumerState<ServiceOrderScreen> createState() => _SvcState();
}
class _SvcState extends ConsumerState<ServiceOrderScreen> {
  final target = TextEditingController(), amount = TextEditingController();
  bool busy = false;
  String? info;
  bool get isAirtime => widget.kind == 'airtime';
  String get module => isAirtime ? 'airtime' : 'bills';
  @override
  Widget build(BuildContext context) {
    final p = ref.watch(paletteProvider);
    final st = ref.watch(settingsP).valueOrNull;
    final ready = isAirtime && moduleState(st, 'airtime') == 'operationnel';
    return KPage(title: isAirtime ? L.t('airtime') : L.t('bills'), scroll: true, body: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (!isAirtime) KCard(child: Row(children: [Icon(Icons.info_outline, color: p.primary), const SizedBox(width: 10), Expanded(child: Text('Le paiement de factures (EDH, Internet, eau) n\'est pas encore disponible: il sera ouvert dès qu\'un fournisseur autorisé sera branché.', style: TextStyle(color: p.text)))]))
      else ...[
        StateBanner(moduleState(st, 'airtime'), 'Recharges'),
        Text('Digicel et Natcom: l\'opérateur est détecté automatiquement à partir du numéro. Paiement depuis votre portefeuille HTG.', style: TextStyle(color: p.muted, fontSize: 12)),
        const SizedBox(height: 12),
        KField(target, 'Numéro à recharger (509XXXXXXXX)', type: TextInputType.phone, icon: Icons.phone_android),
        KField(amount, 'Montant (HTG)', type: const TextInputType.numberWithOptions(decimal: true), icon: Icons.payments_outlined),
        KButton('Recharger maintenant', loading: busy, onPressed: !ready ? null : () async {
          final a = num.tryParse(amount.text);
          if (a == null || a <= 0 || target.text.trim().isEmpty) { context.toast('Renseignez le numéro et le montant.'); return; }
          setState(() { busy = true; info = null; });
          try {
            final r = await callFn('service-order', {'kind': 'airtime', 'target': target.text.trim(), 'amount': a, 'currency': 'HTG'});
            info = s(r['message']).isEmpty ? (r['ok'] == true ? L.t('success') : 'Échec') : s(r['message']);
            if (r['ok'] == true) { target.clear(); amount.clear(); }
            refreshAll(ref); ref.invalidate(ordersP);
          } catch (e) { info = errMsg(e); }
          if (mounted) setState(() => busy = false);
        }),
        if (info != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(info!, style: TextStyle(color: p.text))),
        const Section('Mes recharges'),
        asyncBody(ref.watch(ordersP), (rows) {
          final mine = rows.where((o) => o['kind'] == 'airtime').toList();
          if (mine.isEmpty) return Text(L.t('empty'), style: TextStyle(color: p.muted));
          return Column(children: [for (final o in mine) ListTile(contentPadding: EdgeInsets.zero, leading: Icon(o['status'] == 'confirmee' ? Icons.check_circle : o['status'] == 'echouee' ? Icons.cancel_outlined : Icons.hourglass_top, color: o['status'] == 'confirmee' ? p.positive : p.muted),
            title: Text('${o['target']} · ${money(o['amount'], s(o['currency']))}', style: TextStyle(color: p.text, fontSize: 13)), subtitle: Text('${o['status'] == 'confirmee' ? 'Livrée' : o['status'] == 'echouee' ? 'Échouée (fonds libérés)' : 'En cours'} · ${shortDate(o['created_at'])}', style: TextStyle(color: p.muted, fontSize: 11.5)))]);
        }),
      ],
    ]));
  }
}

final _catalogP = FutureProvider.autoDispose<List>((ref) async => (await rpc('digital_catalog')) as List);
final _purchasesP = FutureProvider.autoDispose<List>((ref) async => (await rpc('my_digital_purchases')) as List);

// Produits numériques: livraison instantanée depuis le stock
class DigitalScreen extends ConsumerWidget {
  const DigitalScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    Future<void> showDelivery(Map d) async {
      String? url;
      if (d['kind'] == 'file' && s(d['file_path']).isNotEmpty) { try { url = await sb.storage.from('digital').createSignedUrl(s(d['file_path']), 300); } catch (_) {} }
      if (!context.mounted) return;
      await showDialog(context: context, builder: (ctx) => AlertDialog(title: Text(s(d['name'])), content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (s(d['secret']).isNotEmpty) SelectableText(s(d['secret']), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        if (url != null) TextButton.icon(onPressed: () => openUrl(url!), icon: const Icon(Icons.download), label: const Text('Télécharger le fichier (lien valable 5 min)')),
      ]), actions: [if (s(d['secret']).isNotEmpty) TextButton(onPressed: () => copy(ctx, s(d['secret'])), child: const Text('Copier')), FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Fermer'))]));
    }
    return KPage(title: 'Produits numériques', scroll: true, body: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      asyncBody(ref.watch(_catalogP), (rows) => rows.isEmpty ? Padding(padding: const EdgeInsets.all(16), child: Text('Aucun produit disponible pour le moment.', style: TextStyle(color: p.muted))) : Column(children: [
        for (final r in rows.cast<Map>()) Padding(padding: const EdgeInsets.only(bottom: 10), child: KCard(child: Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(s(r['name']), style: TextStyle(color: p.text, fontWeight: FontWeight.w700)), Text('${s(r['vendor'])}${s(r['description']).isEmpty ? '' : ' · ${r['description']}'}', style: TextStyle(color: p.muted, fontSize: 12)), Text(n(r['stock']) > 0 ? 'En stock' : 'Épuisé', style: TextStyle(color: n(r['stock']) > 0 ? p.positive : p.negative, fontSize: 11, fontWeight: FontWeight.w700))])),
          FilledButton(onPressed: n(r['stock']) <= 0 ? null : () async {
            if (!await confirmDialog(context, 'Confirmer l\'achat', '${r['name']} · ${money(r['price'], s(r['currency']))}\nLivraison immédiate, payée depuis votre portefeuille.') || !context.mounted) return;
            await guard(context, () async {
              final d = Map<String, dynamic>.from(await rpc('purchase_digital_product', {'p_product': r['id'], 'p_idem': DateTime.now().microsecondsSinceEpoch.toString()}) as Map);
              refreshAll(ref); ref.invalidate(_catalogP); ref.invalidate(_purchasesP);
              await showDelivery(d);
            });
          }, child: Text(money(r['price'], s(r['currency'])))),
        ]))),
      ])),
      const Section('Mes achats'),
      asyncBody(ref.watch(_purchasesP), (rows) => rows.isEmpty ? Text(L.t('empty'), style: TextStyle(color: p.muted)) : Column(children: [
        for (final d in rows.cast<Map>()) ListTile(contentPadding: EdgeInsets.zero, leading: Icon(d['kind'] == 'file' ? Icons.insert_drive_file_outlined : Icons.key_outlined, color: p.primary), title: Text(s(d['name']), style: TextStyle(color: p.text)),
          subtitle: Text('${money(d['price'], s(d['currency']))} · ${shortDate(d['at'])}', style: TextStyle(color: p.muted, fontSize: 11.5)), trailing: TextButton(onPressed: () => showDelivery(d), child: const Text('Afficher'))),
      ])),
    ]));
  }
}

// ---------- Abonnements ----------
class SubscriptionsScreen extends ConsumerWidget {
  const SubscriptionsScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    return KPage(
      title: L.t('subscriptions'),
      actions: [IconButton(tooltip: 'Analyser mes paiements carte', icon: const Icon(Icons.manage_search), onPressed: () => guard(context, () async { final c = await rpc('detect_recurring'); ref.invalidate(subsP); ref.invalidate(subAlertsP); if (context.mounted) context.toast('$c abonnement(s) détecté(s)'); }))],
      body: asyncBody(ref.watch(subsP), (rows) {
        num monthly = 0;
        for (final r in rows.where((e) => e['status'] == 'actif')) {
          final a = n(r['amount']);
          monthly += switch (r['frequency']) { 'hebdomadaire' => a * 52 / 12, 'trimestriel' => a / 3, 'annuel' => a / 12, _ => a };
        }
        return ListView(padding: const EdgeInsets.all(16), children: [
          KCard(child: Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
            Column(children: [Text('Par mois (≈)', style: TextStyle(color: p.muted, fontSize: 12)), Text(money(monthly, rows.isEmpty ? 'USD' : s(rows.first['currency'])), style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 18))]),
            Column(children: [Text('Par an (≈)', style: TextStyle(color: p.muted, fontSize: 12)), Text(money(monthly * 12, rows.isEmpty ? 'USD' : s(rows.first['currency'])), style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 18))]),
          ])),
          const SizedBox(height: 10),
          Text('Les abonnements sont détectés à partir des paiements par carte fournis par l\'émetteur. Bloquer une carte n\'annule pas un abonnement chez le commerçant.', style: TextStyle(color: p.muted, fontSize: 12)),
          if (rows.isEmpty) Padding(padding: const EdgeInsets.all(24), child: Text(L.t('empty'), textAlign: TextAlign.center, style: TextStyle(color: p.muted))),
          for (final r in rows) Padding(padding: const EdgeInsets.only(top: 10), child: KCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [Expanded(child: Text(s(r['merchant_name']), style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 16))), Text(money(r['amount'], s(r['currency'])), style: TextStyle(color: p.text, fontWeight: FontWeight.w800))]),
            Text('${r['frequency']} · prochaine échéance: ${s(r['next_due']).isEmpty ? '—' : r['next_due']} · ${r['status']}', style: TextStyle(color: p.muted, fontSize: 12)),
            const SizedBox(height: 8),
            Row(children: [
              TextButton(onPressed: () async { final d = await promptDialog(context, 'Alerter combien de jours avant ?', type: TextInputType.number); if (d != null && d.isNotEmpty && context.mounted) await guard(context, () async { await rpc('update_subscription_alerts', {'p_sub': r['id'], 'p_days': int.parse(d), 'p_cap': r['price_cap']}); ref.invalidate(subsP); }, ok: 'Alerte mise à jour'); }, child: Text('Alerte: ${r['alert_days']} j')),
              const Spacer(),
              if (r['status'] == 'actif') TextButton(onPressed: () async { if (await confirmDialog(context, 'Demander l\'annulation', 'KATKOB ne peut pas annuler chez le commerçant. Un ticket d\'assistance sera ouvert.') && context.mounted) await guard(context, () async { await rpc('request_merchant_cancellation', {'p_sub': r['id']}); ref.invalidate(subsP); }, ok: 'Ticket ouvert'); }, child: Text('Annuler…', style: TextStyle(color: p.negative))),
            ]),
          ]))),
          const Section('Alertes'),
          asyncBody(ref.watch(subAlertsP), (a) => a.isEmpty ? Text(L.t('empty'), style: TextStyle(color: p.muted)) : Column(children: [for (final x in a) ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.notifications_active_outlined, color: p.primary), title: Text(s(x['message']), style: TextStyle(color: p.text)), subtitle: Text('${x['kind']} · ${shortDate(x['created_at'])}', style: TextStyle(color: p.muted, fontSize: 12)))])),
        ]);
      }),
    );
  }
}
