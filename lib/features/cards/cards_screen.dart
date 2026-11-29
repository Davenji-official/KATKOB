import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api.dart';
import '../../core/i18n.dart';
import '../../core/providers.dart';
import '../../shared/ui.dart';

class CardsTab extends ConsumerStatefulWidget {
  const CardsTab({super.key});
  @override
  ConsumerState<CardsTab> createState() => _CardsState();
}
class _CardsState extends ConsumerState<CardsTab> {
  int idx = 0;
  bool busy = false;
  String? info;
  Future<void> act(M body) async {
    setState(() { busy = true; info = null; });
    try {
      final r = await callFn('card-action', body);
      info = r['ok'] == true ? 'Fait.' : s(r['message']);
      ref.invalidate(cardsP);
    } catch (e) { info = errMsg(e); }
    if (mounted) setState(() => busy = false);
  }
  @override
  Widget build(BuildContext context) {
    final p = ref.watch(paletteProvider);
    final st = ref.watch(settingsP).valueOrNull;
    return ListView(padding: const EdgeInsets.all(16), children: [
      Text(L.t('cards'), style: TextStyle(color: p.text, fontSize: 28, fontWeight: FontWeight.w800)), const SizedBox(height: 12),
      StateBanner(moduleState(st, 'cards'), 'Cartes Visa / Mastercard'),
      asyncBody(ref.watch(cardsP), (cards) {
        if (cards.isEmpty) {
          return KCard(child: Column(children: [
            Icon(Icons.credit_card_off_outlined, size: 48, color: p.muted), const SizedBox(height: 10),
            Text('Aucune carte pour le moment', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 16)),
            const SizedBox(height: 4), Text('Demandez une carte virtuelle prépayée. Elle est émise par un partenaire agréé après vérification de votre identité.', textAlign: TextAlign.center, style: TextStyle(color: p.muted)),
            const SizedBox(height: 14), KButton('Demander une carte Visa', loading: busy, onPressed: () => act({'action': 'issue', 'brand': 'visa', 'currency': 'USD'})),
            const SizedBox(height: 8), KButton('Demander une Mastercard', secondary: true, onPressed: busy ? null : () => act({'action': 'issue', 'brand': 'mastercard', 'currency': 'USD'})),
          ]));
        }
        final c = cards[idx >= cards.length ? 0 : idx];
        final txs = ref.watch(cardTxP).valueOrNull?.where((t) => t['card_id'] == c['id']).toList() ?? [];
        final now = DateTime.now();
        final month = txs.where((t) { final d = DateTime.tryParse('${t['occurred_at']}')?.toLocal(); return d != null && d.month == now.month && d.year == now.year && t['status'] == 'autorisee'; }).fold<num>(0, (a, t) => a + n(t['amount']));
        final ctl = (c['controls'] as Map?) ?? {};
        final limit = n(c['monthly_limit']);
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(height: 190, child: PageView(controller: PageController(viewportFraction: .9), onPageChanged: (i) => setState(() => idx = i), children: [for (final cd in cards) _CardFace(cd)])),
          const SizedBox(height: 16),
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            _Ctl(Icons.ac_unit, c['status'] == 'suspendue' ? 'Dégeler' : 'Geler', busy ? null : () => act({'action': c['status'] == 'suspendue' ? 'unfreeze' : 'freeze', 'card_id': c['id']})),
            _Ctl(Icons.speed, 'Plafonds', busy ? null : () async { final v = await promptDialog(context, 'Plafond mensuel (${c['currency']})', type: TextInputType.number); if (v != null && v.isNotEmpty) act({'action': 'limits', 'card_id': c['id'], 'monthly': num.tryParse(v)}); }),
            _Ctl(Icons.add_card, 'Charger', () => context.push('/service/card_load')),
            _Ctl(Icons.delete_outline, 'Fermer', busy ? null : () async { if (await confirmDialog(context, 'Fermer la carte', 'Cette action est définitive.')) act({'action': 'close', 'card_id': c['id']}); }),
          ]),
          if (info != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(info!, style: TextStyle(color: p.text))),
          const SizedBox(height: 14),
          KCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Utilisation ce mois-ci', style: TextStyle(color: p.muted)), const SizedBox(height: 6),
            Text('${money(month, s(c['currency']))}${limit > 0 ? ' / ${money(limit, s(c['currency']))}' : ''}', style: TextStyle(color: p.text, fontSize: 20, fontWeight: FontWeight.w800)),
            const SizedBox(height: 8), ClipRRect(borderRadius: BorderRadius.circular(8), child: LinearProgressIndicator(value: limit > 0 ? c01(month / limit) : 0, minHeight: 10, backgroundColor: p.surface2, color: p.primary)),
          ])),
          const SizedBox(height: 12),
          KCard(child: Column(children: [
            for (final e in const [('online', 'Paiements en ligne', Icons.language), ('atm', 'Retraits DAB', Icons.local_atm), ('contactless', 'Sans contact', Icons.contactless_outlined)])
              SwitchListTile(contentPadding: EdgeInsets.zero, secondary: Icon(e.$3, color: p.muted), title: Text(e.$2, style: TextStyle(color: p.text)), value: ctl[e.$1] != false,
                  onChanged: busy ? null : (v) => act({'action': 'controls', 'card_id': c['id'], 'controls': {...ctl, e.$1: v}})),
          ])),
          Section('Transactions de la carte', trailing: TextButton(onPressed: () => context.push('/subscriptions'), child: Text(L.t('subscriptions'), style: TextStyle(color: p.primary)))),
          if (txs.isEmpty) Text(L.t('empty'), style: TextStyle(color: p.muted)),
          for (final t in txs) ListTile(contentPadding: EdgeInsets.zero, leading: CircleAvatar(backgroundColor: p.surface2, child: Icon(Icons.shopping_bag_outlined, color: p.primary, size: 20)), title: Text(s(t['merchant_name']), style: TextStyle(color: p.text)),
              subtitle: Text('${t['status']} · ${shortDate(t['occurred_at'])}', style: TextStyle(color: p.muted, fontSize: 12)),
              trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [Text('-${money(t['amount'], s(t['currency']))}', style: TextStyle(color: p.negative, fontWeight: FontWeight.w700)),
                InkWell(onTap: () async { final r = await promptDialog(context, 'Motif de la contestation'); if (r != null && r.isNotEmpty && context.mounted) await guard(context, () async { await rpc('open_card_dispute', {'p_card_tx': t['id'], 'p_reason': r}); }, ok: 'Contestation ouverte'); }, child: Text('Contester', style: TextStyle(color: p.muted, fontSize: 11)))])),
        ]);
      }),
    ]);
  }
}

class _Ctl extends ConsumerWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  const _Ctl(this.icon, this.label, this.onTap);
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    return InkWell(onTap: onTap, child: SizedBox(width: 74, child: Column(children: [CircleAvatar(radius: 26, backgroundColor: p.primary.withAlpha(onTap == null ? 60 : 255), child: Icon(icon, color: p.onPrimary)), const SizedBox(height: 6), Text(label, style: TextStyle(color: p.text, fontSize: 11))])));
  }
}

// Face de carte « verre » (design 4) — seul le last4 est affiché; jamais de PAN/CVV
class _CardFace extends ConsumerWidget {
  final Map<String, dynamic> c;
  const _CardFace(this.c);
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    final fg = p.cardText;
    final status = s(c['status']);
    return Padding(padding: const EdgeInsets.only(right: 10), child: KCard(
      gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: p.card), radius: 26, pad: const EdgeInsets.all(20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text('KATKOB', style: TextStyle(color: fg, fontWeight: FontWeight.w900, letterSpacing: 2)), Text(s(c['brand']).toUpperCase(), style: TextStyle(color: fg, fontWeight: FontWeight.w900, fontStyle: FontStyle.italic, fontSize: 18))]),
        const Spacer(),
        Text('••••  ••••  ••••  ${s(c['last4']).isEmpty ? '••••' : c['last4']}', style: TextStyle(color: fg, fontSize: 20, letterSpacing: 2, fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Text(s(c['holder_name']).toUpperCase(), style: TextStyle(color: fg.withAlpha(200), fontSize: 11)),
          Text(status == 'active' ? '${s(c['expiry_month']).padLeft(2, '0')}/${s(c['expiry_year'])}' : status, style: TextStyle(color: fg.withAlpha(200), fontSize: 11)),
        ]),
      ]),
    ));
  }
}
