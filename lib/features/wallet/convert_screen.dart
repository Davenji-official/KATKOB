import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api.dart';
import '../../core/providers.dart';
import '../../shared/ui.dart';

// ---------- Conversion HTG <-> USD entre mes deux portefeuilles ----------
// Le client saisit TOUJOURS un montant en USD. Taux et commission sont fixés par l'administration.
//  - Vendre des USD  : je donne X USD, je reçois des HTG.
//  - Acheter des USD : je reçois X USD, je paie des HTG (le taux me dit combien).
class ConvertScreen extends ConsumerStatefulWidget {
  const ConvertScreen({super.key});
  @override
  ConsumerState<ConvertScreen> createState() => _ConvertState();
}

class _ConvertState extends ConsumerState<ConvertScreen> {
  final amount = TextEditingController();
  bool buy = false; // false: USD -> HTG (je vends des USD) ; true: HTG -> USD (j'achète des USD)
  Map<String, dynamic>? q;
  String? err;
  bool busy = false;
  Timer? deb;
  late final String idem = DateTime.now().microsecondsSinceEpoch.toString();

  String get from => buy ? 'HTG' : 'USD';
  num? get usd {
    final v = num.tryParse(amount.text.trim().replaceAll(',', '.'));
    if (v == null || v <= 0) return null;
    return num.parse(v.toStringAsFixed(2));
  }

  @override
  void dispose() { deb?.cancel(); amount.dispose(); super.dispose(); }

  void requote() {
    deb?.cancel();
    final u = usd;
    if (u == null) { setState(() { q = null; err = null; }); return; }
    deb = Timer(const Duration(milliseconds: 300), () async {
      try {
        Map<String, dynamic> r;
        if (!buy) {
          r = Map<String, dynamic>.from(await rpc('convert_quote', {'p_from': 'USD', 'p_amount': u}) as Map);
        } else {
          // J'entre les USD voulus: on lit d'abord le taux, puis on calcule les HTG à payer.
          final probe = Map<String, dynamic>.from(await rpc('convert_quote', {'p_from': 'HTG', 'p_amount': 100}) as Map);
          final rate = n(probe['rate']);
          final htg = num.parse((u * rate).toStringAsFixed(2));
          r = Map<String, dynamic>.from(await rpc('convert_quote', {'p_from': 'HTG', 'p_amount': htg}) as Map);
        }
        if (mounted) setState(() { q = r; err = null; });
      } catch (e) {
        if (mounted) setState(() { q = null; err = errMsg(e); });
      }
    });
  }

  Future<void> submit() async {
    final r = q;
    if (r == null) { context.toast('Entrez un montant en USD'); return; }
    final f = s(r['from']), t = s(r['to']);
    final ok = await confirmDialog(context, 'Confirmer la conversion',
        'Vous payez ${money(r['total_debit'], f)} (dont frais ${money(r['fee'], f)})\nVous recevez ${money(r['amount_to'], t)}\nTaux: 1 USD = ${r['rate']} HTG');
    if (!ok || !mounted) return;
    setState(() => busy = true);
    final done = await guard(context, () async {
      await rpc('convert_currency', {'p_from': f, 'p_amount': r['amount_from'], 'p_idem': idem});
    }, ok: 'Conversion effectuée');
    if (mounted) { setState(() => busy = false); if (done) { refreshAll(ref); context.pop(); } }
  }

  @override
  Widget build(BuildContext context) {
    final p = ref.watch(paletteProvider);
    final bal = ref.watch(balancesP).valueOrNull ?? [];
    String avail(String cur) {
      for (final b in bal) { if (b['currency'] == cur) return money(b['available'], cur); }
      return money(0, cur);
    }
    Widget row(String a, String b, {bool bold = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Text(a, style: TextStyle(color: bold ? p.text : p.muted, fontWeight: bold ? FontWeight.w800 : FontWeight.w400)),
          Text(b, style: TextStyle(color: p.text, fontWeight: bold ? FontWeight.w800 : FontWeight.w600)),
        ]));
    final r = q;
    return KPage(title: 'Convertir', scroll: true, body: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Chips(const ['sell', 'buy'], buy ? 'buy' : 'sell', (v) { setState(() { buy = v == 'buy'; q = null; err = null; }); requote(); },
          labelOf: (v) => v == 'sell' ? 'Vendre des USD → HTG' : 'Acheter des USD (payer en HTG)'),
      const SizedBox(height: 12),
      KCard(child: Column(children: [
        row('Solde USD', avail('USD')),
        row('Solde HTG', avail('HTG')),
      ])),
      const SizedBox(height: 12),
      KField(amount, buy ? 'Montant en USD que je veux recevoir' : 'Montant en USD que je veux convertir',
          type: const TextInputType.numberWithOptions(decimal: true), icon: Icons.attach_money, onChanged: (_) => requote()),
      if (err != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(err!, style: TextStyle(color: p.negative))),
      if (r != null) KCard(child: Column(children: [
        row(buy ? 'Vous payez (HTG)' : 'Vous donnez (USD)', money(r['amount_from'], s(r['from']))),
        row('Commission', money(r['fee'], s(r['from']))),
        row('Total débité', money(r['total_debit'], s(r['from'])), bold: true),
        const Divider(),
        row('Vous recevez', money(r['amount_to'], s(r['to'])), bold: true),
        row('Taux appliqué', '1 USD = ${r['rate']} HTG'),
      ])),
      const SizedBox(height: 12),
      KButton('Convertir', loading: busy, onPressed: r == null ? null : submit),
      const SizedBox(height: 8),
      Text('Les gourdes restent dans votre portefeuille HTG et les dollars dans votre portefeuille USD. Le taux et la commission sont fixés par KATKOB et peuvent changer.', style: TextStyle(color: p.muted, fontSize: 12)),
    ]));
  }
}
