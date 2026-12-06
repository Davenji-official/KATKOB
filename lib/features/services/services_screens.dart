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

// Recharge, facture, chargement de carte (même flux serveur)
class ServiceOrderScreen extends ConsumerStatefulWidget {
  final String kind;
  const ServiceOrderScreen({super.key, required this.kind});
  @override
  ConsumerState<ServiceOrderScreen> createState() => _SvcState();
}
class _SvcState extends ConsumerState<ServiceOrderScreen> {
  final target = TextEditingController(), amount = TextEditingController();
  String provider = '';
  String cur = 'HTG';
  bool busy = false;
  String? info;
  Map<String, List<String>> get providers => {'airtime': ['Digicel', 'Natcom'], 'bill': ['Électricité (EDH)', 'Internet', 'Eau', 'Autre'], 'card_load': ['Carte KATKOB']};
  String get module => {'airtime': 'airtime', 'bill': 'bills', 'card_load': 'cards'}[widget.kind] ?? 'digital';
  String get title => {'airtime': L.t('airtime'), 'bill': L.t('bills'), 'card_load': 'Charger une carte'}[widget.kind] ?? 'Service';
  @override
  Widget build(BuildContext context) {
    final p = ref.watch(paletteProvider);
    final st = ref.watch(settingsP).valueOrNull;
    final list = providers[widget.kind] ?? [];
    if (provider.isEmpty && list.isNotEmpty) provider = list.first;
    return KPage(title: title, scroll: true, body: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      StateBanner(moduleState(st, module), title),
      Chips(list, provider, (v) => setState(() => provider = v)), const SizedBox(height: 12),
      Chips(const ['HTG', 'USD'], cur, (v) => setState(() => cur = v)), const SizedBox(height: 12),
      KField(target, widget.kind == 'airtime' ? 'Numéro à recharger' : widget.kind == 'bill' ? 'Référence / numéro de compte' : 'Identifiant de la carte (dernier 4 chiffres)', type: TextInputType.text, icon: Icons.tag),
      KField(amount, L.t('amount'), type: const TextInputType.numberWithOptions(decimal: true), icon: Icons.payments_outlined),
      KButton('Commander', loading: busy, onPressed: () async {
        final a = num.tryParse(amount.text);
        if (a == null || a <= 0 || target.text.trim().isEmpty) { context.toast('Renseignez la cible et le montant.'); return; }
        setState(() { busy = true; info = null; });
        try {
          final r = await callFn('service-order', {'kind': widget.kind, 'provider': provider, 'target': target.text.trim(), 'amount': a, 'currency': cur});
          info = r['ok'] == true ? '${r['message']} (réf. ${r['reference']})' : s(r['message']);
          if (r['ok'] == true) { target.clear(); amount.clear(); }
          refreshAll(ref); ref.invalidate(ordersP);
        } catch (e) { info = errMsg(e); }
        if (mounted) setState(() => busy = false);
      }),
      if (info != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(info!, style: TextStyle(color: p.text))),
      const Section('Mes commandes'),
      asyncBody(ref.watch(ordersP), (rows) {
        final mine = rows.where((o) => o['kind'] == widget.kind).toList();
        if (mine.isEmpty) return Text(L.t('empty'), style: TextStyle(color: p.muted));
        return Column(children: [for (final o in mine) ListTile(contentPadding: EdgeInsets.zero, leading: Icon(o['status'] == 'confirmee' ? Icons.check_circle : o['status'] == 'echouee' ? Icons.cancel_outlined : Icons.hourglass_top, color: o['status'] == 'confirmee' ? p.positive : p.muted),
          title: Text('${o['provider']} · ${o['target']} · ${money(o['amount'], s(o['currency']))}', style: TextStyle(color: p.text, fontSize: 13)),
          subtitle: Text('${o['status']} · ${shortDate(o['created_at'])}${s((o['metadata'] as Map?)?['delivery_note']).isEmpty ? '' : '\n${(o['metadata'] as Map)['delivery_note']}'}', style: TextStyle(color: p.muted, fontSize: 11.5)))]);
      }),
      Text('\nTraitement assisté: choisissez l\'opérateur vous-même. Délai de livraison indicatif: quelques minutes à quelques heures.', style: TextStyle(color: p.muted, fontSize: 12)),
    ]));
  }
}

class DigitalScreen extends ConsumerWidget {
  const DigitalScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    final st = ref.watch(settingsP).valueOrNull;
    return KPage(title: 'Produits numériques', scroll: true, body: Column(children: [
      StateBanner(moduleState(st, 'digital'), 'Marketplace'),
      asyncBody(ref.watch(productsP), (rows) => rows.isEmpty ? Padding(padding: const EdgeInsets.all(16), child: Text('Aucun produit disponible. Le catalogue est alimenté par l\'administration après accord avec les vendeurs.', style: TextStyle(color: p.muted))) : Column(children: [
        for (final r in rows) Padding(padding: const EdgeInsets.only(bottom: 10), child: KCard(child: Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(s(r['name']), style: TextStyle(color: p.text, fontWeight: FontWeight.w700)), Text(s(r['vendor']), style: TextStyle(color: p.muted, fontSize: 12))])),
          FilledButton(onPressed: () async {
            await guard(context, () async {
              final res = await callFn('service-order', {'kind': 'digital', 'provider': s(r['vendor']), 'target': s(r['name']), 'amount': n(r['price']), 'currency': r['currency'], 'meta': {'product_id': s(r['id'])}});
              if (res['ok'] != true) throw s(res['message']);
              refreshAll(ref); ref.invalidate(ordersP);
              if (context.mounted) context.toast(s(res['message']));
            });
          }, child: Text(money(r['price'], s(r['currency'])))),
        ]))),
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
