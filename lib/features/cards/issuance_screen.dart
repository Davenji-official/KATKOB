import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api.dart';
import '../../core/providers.dart';
import '../../shared/brand.dart';
import '../../shared/ui.dart';
import 'cards_screen.dart' show newIdem;

const _reasonText = {
  'ACCOUNT_RESTRICTED': 'Votre compte est restreint.',
  'KYC_REQUIRED': 'Votre identité doit être vérifiée et approuvée avant de créer une carte.',
  'CREATION_DISABLED': 'La création de cartes est temporairement désactivée.',
  'CARD_LIMIT_REACHED': 'Vous avez atteint le nombre maximal de cartes.',
  'REQUEST_IN_PROGRESS': 'Une demande de carte est déjà en cours. Elle doit être terminée avant d\'en créer une autre.',
  'NO_PRICING': 'Le tarif de cette carte n\'est pas encore configuré.',
  'INSUFFICIENT_FUNDS': 'Solde USD insuffisant dans votre portefeuille.',
};

class CardIssuanceScreen extends ConsumerStatefulWidget {
  const CardIssuanceScreen({super.key});
  @override
  ConsumerState<CardIssuanceScreen> createState() => _IssState();
}
class _IssState extends ConsumerState<CardIssuanceScreen> {
  String brand = 'visa';
  M? q;
  String? err, result;
  bool busy = false;
  String idem = newIdem();
  @override
  void initState() { super.initState(); WidgetsBinding.instance.addPostFrameCallback((_) => load()); }
  Future<void> load() async {
    setState(() { err = null; });
    try {
      final r = await rpc('issuance_quote', {'p_brand': brand, 'p_kind': 'virtual'});
      if (mounted) setState(() => q = Map<String, dynamic>.from(r as Map));
    } catch (e) { if (mounted) setState(() { err = errMsg(e); q = null; }); }
  }
  Future<void> submit() async {
    final x = q!;
    final ok = await confirmDialog(context, 'Confirmer la création', 'Total prélevé: ${money(x['total'], 'USD')}\nMontant crédité sur la carte: ${money(x['card_credit'], 'USD')}\nSolde du portefeuille après: ${money(x['wallet_after'], 'USD')}');
    if (!ok || !mounted) return;
    setState(() { busy = true; result = null; });
    try {
      final r = await callFn('card-action', {'action': 'issue', 'brand': brand, 'kind': 'virtual', 'idem': idem});
      result = r['ok'] == true ? (r['status'] == 'financee' ? 'Carte créée et financée.' : (s(r['message']).isEmpty ? 'Demande enregistrée.' : s(r['message']))) : s(r['message']);
      if (r['status'] == 'creation_echouee') idem = newIdem();
      refreshAll(ref);
      await load();
    } catch (e) { result = errMsg(e); }
    if (mounted) setState(() => busy = false);
  }
  @override
  Widget build(BuildContext context) {
    final p = ref.watch(paletteProvider);
    final st = ref.watch(settingsP).valueOrNull;
    final prof = ref.watch(profileP).valueOrNull;
    final x = q;
    final reasons = x == null ? <String>[] : (x['reasons'] as List).map((e) => '$e').toList();
    Widget row(String a, String b, {bool bold = false}) => Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text(a, style: TextStyle(color: bold ? p.text : p.muted, fontWeight: bold ? FontWeight.w800 : FontWeight.w400)), Text(b, style: TextStyle(color: p.text, fontWeight: bold ? FontWeight.w800 : FontWeight.w600, fontSize: bold ? 18 : 14))]));
    return KPage(title: 'Nouvelle carte', scroll: true, body: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      StateBanner(moduleState(st, 'cards'), 'Cartes'),
      KatkobCard(label: 'Aperçu', amount: n(x?['card_credit']), currency: 'USD', name: s(prof?['full_name']).toUpperCase(), brand: brand, expiry: '••/••', height: 200),
      const SizedBox(height: 14),
      Chips(const ['visa', 'mastercard'], brand, (v) { setState(() => brand = v); load(); }, labelOf: (v) => v == 'visa' ? 'Visa' : 'Mastercard'),
      const SizedBox(height: 14),
      if (err != null) Text(err!, style: TextStyle(color: p.negative)),
      if (x != null) ...[
        KCard(child: Column(children: [
          row('Votre carte n°', '${x['ordinal']}'),
          row('Frais de création', money(x['revenue'], 'USD')),
          row('Recharge initiale (sur votre carte)', money(x['initial_funding'], 'USD')),
          if (x['funding_included'] == true) Align(alignment: Alignment.centerLeft, child: Text('La recharge initiale est incluse dans le prix de ${money(x['creation_fee'], 'USD')}.', style: TextStyle(color: p.muted, fontSize: 11))),
          const Divider(),
          row('Total à payer', money(x['total'], 'USD'), bold: true),
          row('Solde portefeuille avant', money(x['wallet_balance'], 'USD')),
          row('Solde estimé après', money(x['wallet_after'], 'USD')),
          row('Crédité sur la carte', money(x['card_credit'], 'USD')),
        ])),
        const SizedBox(height: 12),
        for (final r in reasons) Padding(padding: const EdgeInsets.only(bottom: 6), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Icon(Icons.info_outline, color: p.negative, size: 18), const SizedBox(width: 8), Expanded(child: Text(r == 'INSUFFICIENT_FUNDS' ? 'Il manque ${money(x['missing'], 'USD')} dans votre portefeuille USD.' : (_reasonText[r] ?? r), style: TextStyle(color: p.text, fontSize: 13)))])),
        if (reasons.contains('KYC_REQUIRED')) KButton('Vérifier mon identité', secondary: true, icon: Icons.badge_outlined, onPressed: () => context.push('/kyc')),
        if (reasons.contains('INSUFFICIENT_FUNDS')) ...[const SizedBox(height: 8), KButton('Déposer des fonds', secondary: true, icon: Icons.south_west, onPressed: () => context.push('/deposit'))],
        const SizedBox(height: 10),
        KButton('Payer et créer ma carte', loading: busy, onPressed: x['eligible'] == true ? submit : null),
      ],
      if (result != null) Padding(padding: const EdgeInsets.only(top: 14), child: Text(result!, style: TextStyle(color: p.text, fontWeight: FontWeight.w600))),
      const SizedBox(height: 16),
      Text('Les frais de création sont facturés par KATKOB. La recharge initiale reste votre argent: elle est créditée sur la carte uniquement après confirmation de l\'émetteur. Une seule demande à la fois; chaque carte doit être créée avant la suivante.', style: TextStyle(color: p.muted, fontSize: 12, height: 1.4)),
      Section('Mes demandes'),
      asyncBody(ref.watch(issuanceReqP), (rows) => rows.isEmpty ? Text('Aucune demande.', style: TextStyle(color: p.muted)) : Column(children: [
        for (final r in rows) ListTile(dense: true, contentPadding: EdgeInsets.zero, title: Text('${r['reference']} · ${s(r['brand']).toUpperCase()} · ${money(r['total_amount'], 'USD')}', style: TextStyle(color: p.text)), subtitle: Text('${r['status']} · ${shortDate(r['created_at'])}${s(r['error']).isEmpty ? '' : '\n${r['error']}'}', style: TextStyle(color: p.muted, fontSize: 12))),
      ])),
    ]));
  }
}
