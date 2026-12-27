import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api.dart';
import '../../core/i18n.dart';
import '../../core/providers.dart';
import '../../shared/brand.dart';
import '../../shared/ui.dart';
import 'issued_card.dart';

String newIdem() => DateTime.now().microsecondsSinceEpoch.toString();

class CardsTab extends ConsumerStatefulWidget {
  const CardsTab({super.key});
  @override
  ConsumerState<CardsTab> createState() => _CardsState();
}
class _CardsState extends ConsumerState<CardsTab> {
  int idx = 0;
  bool busy = false;
  String? info;
  final Map<String, Map<String, dynamic>> shown = {};   // détails sensibles affichés temporairement (jamais stockés)
  final Map<String, Timer> hideTimers = {};
  @override
  void dispose() { for (final t in hideTimers.values) { t.cancel(); } super.dispose(); }
  void hide(String id) { hideTimers.remove(id)?.cancel(); if (mounted) setState(() => shown.remove(id)); }
  Future<void> act(M body) async {
    setState(() { busy = true; info = null; });
    try {
      final r = await callFn('card-action', body);
      info = r['ok'] == true ? (s(r['message']).isEmpty ? 'Fait.' : s(r['message'])) : s(r['message']);
      refreshAll(ref);
    } catch (e) { info = errMsg(e); }
    if (mounted) setState(() => busy = false);
  }
  Future<void> money_(String action, M card) async {
    final isFund = action == 'fund';
    final cur = s(card['currency']);
    final v = await promptDialog(context, isFund ? 'Recharger la carte depuis le portefeuille ($cur)' : 'Retirer de la carte vers le portefeuille ($cur)', type: const TextInputType.numberWithOptions(decimal: true));
    if (v == null || v.isEmpty || !mounted) return;
    final a = num.tryParse(v);
    if (a == null || a <= 0) { context.toast('Montant invalide'); return; }
    final ok = await confirmDialog(context, isFund ? 'Confirmer la recharge' : 'Confirmer le retrait', isFund ? 'Débiter ${money(a, cur)} (plus frais éventuels) du portefeuille pour recharger la carte.' : 'Retirer ${money(a, cur)} de la carte. Le portefeuille ne sera crédité qu\'après confirmation de l\'émetteur.');
    if (!ok || !mounted) return;
    await act({'action': action, 'card_id': card['id'], 'amount': a, 'idem': newIdem()});
  }
  Future<void> reveal(M card) async {
    final id = s(card['id']);
    if (shown.containsKey(id)) { hide(id); return; }
    if (!await confirmDialog(context, 'Afficher les détails', 'Le numéro, la date d\'expiration et le CVV s\'afficheront sur la carte pendant 45 secondes. Assurez-vous que personne ne regarde votre écran.') || !mounted) return;
    setState(() { busy = true; info = null; });
    try {
      final r = await callFn('card-action', {'action': 'reveal', 'card_id': card['id']});
      if (r['ok'] != true) { info = s(r['message']); }
      else if (mounted) {
        shown[id] = {'number': s(r['number']), 'cvv': s(r['cvv']), 'expiry': s(r['expiry']), 'holder': s(r['holder'])};
        hideTimers[id]?.cancel();
        hideTimers[id] = Timer(const Duration(seconds: 45), () => hide(id));
      }
    } catch (e) { info = errMsg(e); }
    if (mounted) setState(() => busy = false);
  }
  @override
  Widget build(BuildContext context) {
    final p = ref.watch(paletteProvider);
    final st = ref.watch(settingsP).valueOrNull;
    final prof = ref.watch(profileP).valueOrNull;
    final reqs = ref.watch(issuanceReqP).valueOrNull ?? [];
    final pending = reqs.where((r) => ['paiement_reserve', 'creation_en_cours', 'creee', 'financement_en_cours', 'financement_echoue'].contains(r['status'])).toList();
    return ListView(padding: const EdgeInsets.all(16), children: [
      Row(children: [Expanded(child: Text(L.t('cards'), style: TextStyle(color: p.text, fontSize: 28, fontWeight: FontWeight.w800))), IconButton(tooltip: 'Nouvelle carte', onPressed: () => context.push('/card/new'), icon: Icon(Icons.add_card, color: p.primary))]),
      const SizedBox(height: 12),
      StateBanner(moduleState(st, 'cards'), 'Carte virtuelle Visa'),
      if (pending.isNotEmpty) _PendingBanner(pending.first, busy: busy, onAct: (a) => act({'action': a, 'reference': pending.first['reference']})),
      asyncBody(ref.watch(cardsP), (cards) {
        if (cards.isEmpty) {
          return KCard(child: Column(children: [
            const KLogo(height: 56), const SizedBox(height: 12),
            Text('Aucune carte pour le moment', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 16)),
            const SizedBox(height: 4), Text('Créez votre première carte virtuelle prépayée. Elle est émise par un partenaire agréé, après approbation de votre identité.', textAlign: TextAlign.center, style: TextStyle(color: p.muted)),
            const SizedBox(height: 14), KButton('Créer ma première carte', icon: Icons.add_card, onPressed: () => context.push('/card/new')),
          ]));
        }
        final c = cards[idx >= cards.length ? 0 : idx];
        final cur = s(c['currency']);
        final txs = ref.watch(cardTxP).valueOrNull?.where((t) => t['card_id'] == c['id']).toList() ?? [];
        final now = DateTime.now();
        final month = txs.where((t) { final d = DateTime.tryParse('${t['occurred_at']}')?.toLocal(); return d != null && d.month == now.month && d.year == now.year && t['status'] == 'autorisee'; }).fold<num>(0, (a, t) => a + n(t['amount']));
        final holder = s(prof?['full_name']).toUpperCase();
        final pages = PageController(viewportFraction: .96, initialPage: idx < cards.length ? idx : 0);
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (cards.length > 1) Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            IconButton(icon: const Icon(Icons.chevron_left), onPressed: () => pages.previousPage(duration: const Duration(milliseconds: 300), curve: Curves.easeOut)),
            const Text('Changer de carte'),
            IconButton(icon: const Icon(Icons.chevron_right), onPressed: () => pages.nextPage(duration: const Duration(milliseconds: 300), curve: Curves.easeOut)),
          ]),
          SizedBox(height: 232, child: PageView(controller: pages, onPageChanged: (i) => setState(() => idx = i), children: [
            for (final cd in cards) Padding(padding: const EdgeInsets.only(right: 8), child: IssuedVisaCard(
              holder: s(cd['holder_name']).isEmpty ? holder : s(cd['holder_name']).toUpperCase(),
              last4: s(cd['last4']), expiryMonth: s(cd['expiry_month']), expiryYear: s(cd['expiry_year']),
              status: s(cd['status']), currency: s(cd['currency']), balance: n(cd['balance_confirmed']),
              confirmed: cd['balance_synced_at'] != null, details: shown[s(cd['id'])],
              onToggle: busy ? null : () => reveal(cd),
            )),
          ])),
          if (cards.length > 1) Padding(padding: const EdgeInsets.only(top: 6), child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [for (var i = 0; i < cards.length; i++) Container(margin: const EdgeInsets.all(3), width: i == idx ? 18 : 6, height: 6, decoration: BoxDecoration(color: i == idx ? p.primary : p.surface2, borderRadius: BorderRadius.circular(6)))])),
          const SizedBox(height: 14),
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            _Ctl(Icons.add_card, 'Recharger', c['status'] == 'active' && !busy ? () => money_('fund', c) : null),
            _Ctl(Icons.account_balance_wallet_outlined, 'Retirer', !busy ? () => money_('withdraw', c) : null),
            _Ctl(Icons.ac_unit, c['status'] == 'suspendue' ? 'Dégeler' : 'Geler', busy ? null : () => act({'action': c['status'] == 'suspendue' ? 'unfreeze' : 'freeze', 'card_id': c['id']})),
            _Ctl(Icons.visibility_outlined, 'Détails', busy ? null : () => reveal(c)),
          ]),
          if (info != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(info!, style: TextStyle(color: p.text))),
          const SizedBox(height: 14),
          KCard(child: Row(children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('Dépensé ce mois-ci', style: TextStyle(color: p.muted)), const SizedBox(height: 4), Text(money(month, cur), style: TextStyle(color: p.text, fontSize: 20, fontWeight: FontWeight.w800))])),
            TextButton.icon(onPressed: busy ? null : () async { await act({'action': 'sync', 'card_id': c['id']}); await act({'action': 'history', 'card_id': c['id']}); ref.invalidate(cardTxP); }, icon: const Icon(Icons.sync, size: 18), label: const Text('Actualiser')),
          ])),
          const SizedBox(height: 8),
          Text('Plafonds et contrôles par canal: non disponibles pour ce type de carte. Utilisez « Geler » pour bloquer temporairement la carte.', style: TextStyle(color: p.muted, fontSize: 11)),
          Section('Mouvements Wallet ↔ Carte'),
          asyncBody(ref.watch(cardTransfersP), (rows) => rows.isEmpty ? Text(L.t('empty'), style: TextStyle(color: p.muted)) : Column(children: [
            for (final t in rows.where((t) => t['card_id'] == c['id']).take(8)) ListTile(dense: true, contentPadding: EdgeInsets.zero,
              leading: Icon(t['direction'] == 'fund' ? Icons.south_east : Icons.north_west, color: p.primary), title: Text('${t['direction'] == 'fund' ? 'Recharge' : 'Retrait vers portefeuille'} · ${money(t['amount'], s(t['currency']))}', style: TextStyle(color: p.text)),
              subtitle: Text('${t['status']} · ${shortDate(t['created_at'])}', style: TextStyle(color: p.muted, fontSize: 12))),
          ])),
          Section('Transactions de la carte', trailing: TextButton(onPressed: () => context.push('/subscriptions'), child: Text(L.t('subscriptions'), style: TextStyle(color: p.primary)))),
          if (txs.isEmpty) Text(L.t('empty'), style: TextStyle(color: p.muted)),
          for (final t in txs) ListTile(contentPadding: EdgeInsets.zero, leading: CircleAvatar(backgroundColor: p.surface2, child: Icon(Icons.shopping_bag_outlined, color: p.primary, size: 20)), title: Text(s(t['merchant_name']), style: TextStyle(color: p.text)),
              subtitle: Text('${t['status']} · ${shortDate(t['occurred_at'])}', style: TextStyle(color: p.muted, fontSize: 12)),
              trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [Text('-${money(t['amount'], s(t['currency']))}', style: TextStyle(color: p.negative, fontWeight: FontWeight.w700)),
                InkWell(onTap: () async { final r = await promptDialog(context, 'Motif de la contestation'); if (r != null && r.isNotEmpty && context.mounted) await guard(context, () async { await rpc('open_card_dispute', {'p_card_tx': t['id'], 'p_reason': r}); }, ok: 'Contestation ouverte'); }, child: Text('Contester', style: TextStyle(color: p.muted, fontSize: 11)))])),
          const SizedBox(height: 10),
          TextButton(onPressed: busy ? null : () async { if (await confirmDialog(context, 'Fermer la carte', 'Cette action est définitive. Le solde de la carte doit être nul.')) act({'action': 'close', 'card_id': c['id']}); }, child: Text('Fermer cette carte', style: TextStyle(color: p.negative))),
        ]);
      }),
    ]);
  }
}

class _PendingBanner extends ConsumerWidget {
  final Map<String, dynamic> r;
  final bool busy;
  final void Function(String) onAct;
  const _PendingBanner(this.r, {required this.busy, required this.onAct});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    final st = s(r['status']);
    final txt = {
      'paiement_reserve': 'Votre paiement est réservé. La création de la carte démarre.',
      'creation_en_cours': 'Création de la carte en cours chez l\'émetteur…',
      'creee': 'Carte créée. Le financement initial n\'est pas encore confirmé.',
      'financement_en_cours': 'Financement initial en cours de confirmation…',
      'financement_echoue': 'Carte créée, mais le financement initial a échoué. Les fonds restent réservés: vous pouvez réessayer.',
    }[st] ?? st;
    final funding = st == 'creee' || st == 'financement_echoue' || st == 'financement_en_cours';
    return Container(
      margin: const EdgeInsets.only(bottom: 12), padding: const EdgeInsets.all(14), decoration: BoxDecoration(color: p.accent.withAlpha(40), borderRadius: BorderRadius.circular(18)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [Icon(Icons.hourglass_top, color: p.primary), const SizedBox(width: 10), Expanded(child: Text('Demande ${r['reference']}: $txt', style: TextStyle(color: p.text, fontSize: 13)))]),
        const SizedBox(height: 8),
        Align(alignment: Alignment.centerRight, child: FilledButton(onPressed: busy ? null : () => onAct(funding ? 'retry_funding' : 'resume'), child: Text(funding ? 'Réessayer le financement' : 'Reprendre / vérifier'))),
      ]),
    );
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

// Détails sensibles: affichés temporairement, jamais stockés
class _RevealDialog extends StatefulWidget {
  final String number, cvv, expiry, holder;
  const _RevealDialog({required this.number, required this.cvv, required this.expiry, required this.holder});
  @override
  State<_RevealDialog> createState() => _RevealState();
}
class _RevealState extends State<_RevealDialog> {
  Timer? t;
  @override
  void initState() { super.initState(); t = Timer(const Duration(seconds: 45), () { if (mounted) Navigator.of(context).pop(); }); }
  @override
  void dispose() { t?.cancel(); super.dispose(); }
  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Détails de la carte'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          SelectableText(widget.number, style: const TextStyle(fontSize: 20, letterSpacing: 1.5, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8), Text('Titulaire: ${widget.holder}'), Text('Expiration: ${widget.expiry}'), Text('CVV: ${widget.cvv}'),
          const SizedBox(height: 10), const Text('Fermeture automatique dans 45 s.', style: TextStyle(fontSize: 11)),
        ]),
        actions: [TextButton(onPressed: () => Clipboard.setData(ClipboardData(text: widget.number.replaceAll(' ', ''))), child: const Text('Copier le numéro')), FilledButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Fermer'))],
      );
}
