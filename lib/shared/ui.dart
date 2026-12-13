import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import '../core/api.dart';
import '../core/i18n.dart';
import '../core/providers.dart';
import '../core/theme.dart';
import 'seasonal_fx.dart';

extension Ctx on BuildContext {
  void toast(String m) => ScaffoldMessenger.of(this).showSnackBar(SnackBar(content: Text(m), behavior: SnackBarBehavior.floating));
}

/// Web: même onglet (un nouvel onglet ouvert après un appel réseau est bloqué par les navigateurs). Mobile: navigateur externe.
Future<void> openUrl(String u) async => launchUrl(Uri.parse(u), mode: kIsWeb ? LaunchMode.platformDefault : LaunchMode.externalApplication, webOnlyWindowName: '_self');
Future<void> copy(BuildContext c, String t) async { await Clipboard.setData(ClipboardData(text: t)); if (c.mounted) c.toast('Copié'); }

void refreshAll(WidgetRef ref) {
  for (final p in [balancesP, txP, notifsP, goalsP, loyaltyP, profileP, refDashP, commissionsP, depositsP, withdrawalsP, payReqP, splitsP, cashbackP, subsP, cardsP, issuanceReqP, cardTransfersP]) {
    ref.invalidate(p);
  }
}

Widget asyncBody<T>(AsyncValue<T> v, Widget Function(T) b) => v.when(
      data: b,
      loading: () => const Center(child: Padding(padding: EdgeInsets.all(28), child: CircularProgressIndicator())),
      error: (e, _) => Center(child: Padding(padding: const EdgeInsets.all(16), child: Text(errMsg(e), textAlign: TextAlign.center))),
    );

class KCard extends ConsumerWidget {
  final Widget child;
  final EdgeInsets pad;
  final Color? color;
  final VoidCallback? onTap;
  final Gradient? gradient;
  final double radius;
  const KCard({super.key, required this.child, this.pad = const EdgeInsets.all(16), this.color, this.onTap, this.gradient, this.radius = 24});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    return SeasonalAdorn(child: Container(
      decoration: BoxDecoration(color: gradient == null ? (color ?? p.surface) : null, gradient: gradient, borderRadius: BorderRadius.circular(radius)),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(radius),
        child: InkWell(borderRadius: BorderRadius.circular(radius), onTap: onTap, child: Padding(padding: pad, child: child)),
      ),
    ));
  }
}

class KPage extends ConsumerWidget {
  final String title;
  final Widget body;
  final List<Widget>? actions;
  final bool scroll;
  const KPage({super.key, required this.title, required this.body, this.actions, this.scroll = false});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    return Scaffold(
      backgroundColor: p.bg,
      appBar: AppBar(backgroundColor: p.bg, foregroundColor: p.text, elevation: 0, scrolledUnderElevation: 0, title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)), actions: actions),
      body: SafeArea(child: scroll ? SingleChildScrollView(padding: const EdgeInsets.all(16), child: body) : body),
    );
  }
}

class KButton extends ConsumerWidget {
  final String label;
  final VoidCallback? onPressed;
  final bool loading;
  final bool secondary;
  final IconData? icon;
  const KButton(this.label, {super.key, this.onPressed, this.loading = false, this.secondary = false, this.icon});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    final bg = secondary ? p.surface2 : p.primary;
    final fg = secondary ? p.text : p.onPrimary;
    return SeasonalAdorn(badge: true, child: SizedBox(
      width: double.infinity,
      height: 54,
      child: FilledButton(
        style: FilledButton.styleFrom(backgroundColor: bg, foregroundColor: fg, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28))),
        onPressed: loading ? null : onPressed,
        child: loading
            ? SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: fg))
            : Row(mainAxisAlignment: MainAxisAlignment.center, children: [if (icon != null) ...[Icon(icon, size: 20), const SizedBox(width: 8)], Text(label, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16))]),
      ),
    ));
  }
}

class KField extends ConsumerWidget {
  final TextEditingController c;
  final String label;
  final TextInputType? type;
  final bool obscure;
  final IconData? icon;
  final int lines;
  final ValueChanged<String>? onChanged;
  const KField(this.c, this.label, {super.key, this.type, this.obscure = false, this.icon, this.lines = 1, this.onChanged});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        controller: c, keyboardType: type, obscureText: obscure, minLines: lines, maxLines: obscure ? 1 : lines, onChanged: onChanged,
        style: TextStyle(color: p.text),
        decoration: InputDecoration(
          labelText: label, labelStyle: TextStyle(color: p.muted), prefixIcon: icon == null ? null : Icon(icon, color: p.muted),
          filled: true, fillColor: p.surface,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide.none),
          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide(color: p.primary, width: 1.5)),
        ),
      ),
    );
  }
}

class Chips extends ConsumerWidget {
  final List<String> items;
  final String selected;
  final ValueChanged<String> onSelect;
  final String Function(String)? labelOf;
  const Chips(this.items, this.selected, this.onSelect, {super.key, this.labelOf});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(children: [
        for (final i in items)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ChoiceChip(
              label: Text(labelOf?.call(i) ?? i, style: TextStyle(color: i == selected ? p.onPrimary : p.text, fontWeight: FontWeight.w600)),
              selected: i == selected, selectedColor: p.primary, backgroundColor: p.surface2, showCheckmark: false,
              side: BorderSide.none, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
              onSelected: (_) => onSelect(i),
            ),
          ),
      ]),
    );
  }
}

class StateBanner extends ConsumerWidget {
  final String state;
  final String label;
  const StateBanner(this.state, this.label, {super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (state == 'operationnel') return const SizedBox.shrink();
    final p = ref.watch(paletteProvider);
    final cfg = state == 'configuration_requise';
    return Container(
      margin: const EdgeInsets.only(bottom: 12), padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: (cfg ? p.accent : p.negative).withAlpha(40), borderRadius: BorderRadius.circular(16)),
      child: Row(children: [
        Icon(cfg ? Icons.build_circle_outlined : Icons.block, color: cfg ? p.primary : p.negative),
        const SizedBox(width: 10),
        Expanded(child: Text('$label : ${cfg ? L.t('config_required') : L.t('unavailable')}. ${cfg ? 'Aucune opération ne sera simulée tant que le prestataire n\'est pas branché.' : ''}', style: TextStyle(color: p.text, fontSize: 13))),
      ]),
    );
  }
}

class Section extends ConsumerWidget {
  final String title;
  final Widget? trailing;
  const Section(this.title, {super.key, this.trailing});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    return Padding(
      padding: const EdgeInsets.only(top: 18, bottom: 10),
      child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        Text(title, style: TextStyle(color: p.text, fontSize: 18, fontWeight: FontWeight.w800)),
        if (trailing != null) trailing!,
      ]),
    );
  }
}

IconData txIcon(String type) {
  switch (type) {
    case 'transfer': return Icons.swap_horiz;
    case 'deposit': return Icons.south_west;
    case 'withdrawal': return Icons.north_east;
    case 'merchant_payment': return Icons.storefront;
    case 'airtime': return Icons.phone_android;
    case 'bill': return Icons.receipt_long;
    case 'cashback': return Icons.redeem;
    case 'referral_payout': return Icons.groups;
    case 'split_share':
    case 'split_settlement':
    case 'split_refund': return Icons.call_split;
    case 'refund': return Icons.undo;
    case 'card_load':
    case 'card_unload':
    case 'card_creation_fee': return Icons.credit_card;
    case 'business_fund':
    case 'business_withdraw':
    case 'bulk_payment': return Icons.business_center;
    default: return Icons.account_balance_wallet;
  }
}

String txLabel(String type) {
  const m = {
    'transfer': 'Transfert', 'deposit': 'Dépôt', 'withdrawal': 'Retrait', 'merchant_payment': 'Paiement marchand', 'airtime': 'Recharge', 'bill': 'Facture',
    'digital': 'Produit numérique', 'card_load': 'Chargement carte', 'cashback': 'Cashback', 'reward': 'Récompense', 'referral_payout': 'Gains parrainage',
    'split_share': 'Part de partage', 'split_settlement': 'Partage reçu', 'split_refund': 'Remboursement partage', 'refund': 'Remboursement',
    'business_fund': 'Approvisionnement entreprise', 'business_withdraw': 'Retrait entreprise', 'bulk_payment': 'Paiement groupé', 'cashback_reversal': 'Reprise cashback', 'card_creation_fee': 'Création de carte', 'card_unload': 'Retrait de carte vers portefeuille', 'card_spend': 'Dépense carte', 'fx_leg': 'Change',
  };
  return m[type] ?? type;
}

class TxTile extends ConsumerWidget {
  final Map<String, dynamic> t;
  final VoidCallback? onTap;
  const TxTile(this.t, {super.key, this.onTap});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    final credit = t['direction'] == 'credit';
    final who = s(t['other_name']);
    return ListTile(
      onTap: onTap, contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(backgroundColor: p.surface2, child: Icon(txIcon(s(t['type'])), color: p.primary, size: 20)),
      title: Text(who.isNotEmpty ? '${txLabel(s(t['type']))} · $who' : txLabel(s(t['type'])), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.text, fontWeight: FontWeight.w600)),
      subtitle: Text(shortDate(t['created_at']), style: TextStyle(color: p.muted, fontSize: 12)),
      trailing: Text('${credit ? '+' : '-'}${money(t['net_amount'], s(t['currency']))}', style: TextStyle(color: credit ? p.positive : p.negative, fontWeight: FontWeight.w800)),
    );
  }
}

// Clavier numérique (design 2)
class Keypad extends ConsumerWidget {
  final String value;
  final ValueChanged<String> onChanged;
  const Keypad(this.value, this.onChanged, {super.key});
  void _tap(String k) {
    var v = value;
    if (k == '<') { v = v.isEmpty ? '' : v.substring(0, v.length - 1); }
    else if (k == '.') { if (!v.contains('.')) v = v.isEmpty ? '0.' : '$v.'; }
    else {
      if (v.contains('.') && v.split('.')[1].length >= 2) return;
      if (v == '0') v = '';
      if (v.length >= 10) return;
      v = '$v$k';
    }
    onChanged(v);
  }
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    const keys = ['1', '2', '3', '4', '5', '6', '7', '8', '9', '.', '0', '<'];
    return GridView.count(
      crossAxisCount: 3, shrinkWrap: true, physics: const NeverScrollableScrollPhysics(), childAspectRatio: 2.1, mainAxisSpacing: 8, crossAxisSpacing: 8,
      children: [
        for (final k in keys)
          Material(
            color: p.surface2, borderRadius: BorderRadius.circular(18),
            child: InkWell(borderRadius: BorderRadius.circular(18), onTap: () => _tap(k), child: Center(child: k == '<' ? Icon(Icons.backspace_outlined, color: p.text) : Text(k, style: TextStyle(color: p.text, fontSize: 22, fontWeight: FontWeight.w600)))),
          ),
      ],
    );
  }
}

Future<bool> confirmDialog(BuildContext c, String title, String body) async {
  final r = await showDialog<bool>(
    context: c,
    builder: (_) => AlertDialog(title: Text(title), content: Text(body), actions: [
      TextButton(onPressed: () => Navigator.pop(c, false), child: Text(L.t('cancel'))),
      FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(L.t('confirm'))),
    ]),
  );
  return r ?? false;
}

Future<String?> promptDialog(BuildContext c, String title, {String hint = '', TextInputType? type}) async {
  final ctl = TextEditingController();
  return showDialog<String>(
    context: c,
    builder: (_) => AlertDialog(
      title: Text(title),
      content: TextField(controller: ctl, keyboardType: type, decoration: InputDecoration(hintText: hint), autofocus: true),
      actions: [TextButton(onPressed: () => Navigator.pop(c), child: Text(L.t('cancel'))), FilledButton(onPressed: () => Navigator.pop(c, ctl.text.trim()), child: Text(L.t('confirm')))],
    ),
  );
}

// Exécute une action async avec gestion d'erreur uniforme
Future<bool> guard(BuildContext c, Future<void> Function() f, {String? ok}) async {
  try {
    await f();
    if (ok != null && c.mounted) c.toast(ok);
    return true;
  } catch (e) {
    if (c.mounted) c.toast(errMsg(e));
    return false;
  }
}

double c01(num v) => v < 0 ? 0.0 : (v > 1 ? 1.0 : v.toDouble());
