import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api.dart';
import '../../core/providers.dart';
import '../../shared/ui.dart';

/// Services pouvant recevoir une réduction (types de frais).
const couponServices = <String, String>{
  'transfer': 'Envoi d\'argent', 'deposit': 'Dépôt', 'withdrawal': 'Retrait', 'card_fund': 'Recharge de carte',
  'card_withdraw': 'Retrait de carte', 'convert': 'Conversion', 'merchant_payment': 'Paiement marchand',
  'bulk_payment': 'Paiements groupés', 'service_*': 'Services (recharges, factures...)',
};

String couponScope(dynamic appliesTo) {
  if (appliesTo is! List || appliesTo.isEmpty) return 'tous les services';
  return appliesTo.map((a) => couponServices['$a'] ?? '$a').join(', ');
}

// ---------- Code promo: le client active un code et obtient une réduction sur ses frais ----------
class CouponScreen extends ConsumerStatefulWidget {
  const CouponScreen({super.key});
  @override
  ConsumerState<CouponScreen> createState() => _CouponState();
}

class _CouponState extends ConsumerState<CouponScreen> {
  final code = TextEditingController();
  List mine = [];
  bool busy = false;

  @override
  void initState() { super.initState(); load(); }
  @override
  void dispose() { code.dispose(); super.dispose(); }

  Future<void> load() async {
    try {
      final r = await rpc('my_coupons') as List;
      if (mounted) setState(() => mine = r);
    } catch (_) {}
  }

  Future<void> redeem() async {
    final c = code.text.trim();
    if (c.isEmpty) { context.toast('Saisissez un code'); return; }
    setState(() => busy = true);
    final done = await guard(context, () async { await rpc('redeem_coupon', {'p_code': c}); }, ok: 'Code promo activé');
    if (mounted) { setState(() => busy = false); if (done) { code.clear(); await load(); } }
  }

  @override
  Widget build(BuildContext context) {
    final p = ref.watch(paletteProvider);
    return KPage(title: 'Code promo', scroll: true, body: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      KField(code, 'Votre code promo', icon: Icons.local_offer_outlined),
      KButton('Activer le code', loading: busy, onPressed: redeem),
      const SizedBox(height: 16),
      Text('Mes réductions actives', style: TextStyle(color: p.text, fontWeight: FontWeight.w800)),
      const SizedBox(height: 6),
      if (mine.isEmpty) Text('Aucune réduction active pour le moment.', style: TextStyle(color: p.muted)),
      for (final c in mine) Padding(padding: const EdgeInsets.only(top: 8), child: KCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${c['code']} : -${c['percent']} % sur les frais', style: TextStyle(color: p.primary, fontWeight: FontWeight.w800)),
        const SizedBox(height: 2),
        Text('Valable pour ${couponScope(c['applies_to'])} jusqu\'au ${shortDate(c['expires_at'])}', style: TextStyle(color: p.muted, fontSize: 12)),
      ]))),
      const SizedBox(height: 12),
      Text('La réduction s\'applique automatiquement sur les frais des opérations concernées (elle est visible dans le détail avant de confirmer).', style: TextStyle(color: p.muted, fontSize: 12)),
    ]));
  }
}
