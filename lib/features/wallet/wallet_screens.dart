import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api.dart';
import '../../core/i18n.dart';
import '../../core/providers.dart';
import '../../shared/brand.dart';
import '../../shared/phase.dart';
import '../../shared/ui.dart';

// ---------- Historique (design 1: mois en pastilles) ----------
class OperationsScreen extends ConsumerStatefulWidget {
  const OperationsScreen({super.key});
  @override
  ConsumerState<OperationsScreen> createState() => _OpsState();
}
class _OpsState extends ConsumerState<OperationsScreen> {
  String month = 'Tout';
  String type = 'Tous';
  static const mois = ['Jan', 'Fév', 'Mar', 'Avr', 'Mai', 'Juin', 'Juil', 'Août', 'Sep', 'Oct', 'Nov', 'Déc'];
  @override
  Widget build(BuildContext context) {
    final p = ref.watch(paletteProvider);
    return KPage(
      title: L.t('history'),
      actions: [TextButton(onPressed: () async { await rpc('clear_my_history'); ref.invalidate(clearedP); }, child: const Text('Effacer'))],
      body: asyncBody(ref.watch(txP), (all) {
        final rows = visibleHistory(ref, all);
        final list = rows.where((t) {
          final d = DateTime.tryParse('${t['created_at']}')?.toLocal();
          final okM = month == 'Tout' || (d != null && mois[d.month - 1] == month);
          final okT = type == 'Tous' || (type == 'Entrées' && t['direction'] == 'credit') || (type == 'Sorties' && t['direction'] == 'debit');
          return okM && okT;
        }).toList();
        return Column(children: [
          Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), child: Chips(['Tout', ...mois], month, (v) => setState(() => month = v))),
          Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), child: Chips(const ['Tous', 'Entrées', 'Sorties'], type, (v) => setState(() => type = v))),
          Expanded(child: list.isEmpty ? Center(child: Text(L.t('empty'), style: TextStyle(color: p.muted))) : ListView(padding: const EdgeInsets.symmetric(horizontal: 16), children: [for (final t in list) TxTile(t, onTap: () => context.push('/receipt', extra: t))])),
        ]);
      }),
    );
  }
}

// ---------- Reçu ----------
class ReceiptScreen extends ConsumerWidget {
  final Map<String, dynamic> tx;
  const ReceiptScreen({super.key, required this.tx});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    final credit = tx['direction'] == 'credit';
    Widget row(String a, String b) => Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text(a, style: TextStyle(color: p.muted)), Flexible(child: Text(b, textAlign: TextAlign.end, style: TextStyle(color: p.text, fontWeight: FontWeight.w600)))]));
    return KPage(title: 'Reçu', scroll: true, body: Column(children: [
      KCard(child: Column(children: [
        const KLogo(height: 34), const SizedBox(height: 10),
        CircleAvatar(radius: 32, backgroundColor: p.surface2, child: Icon(txIcon(s(tx['type'])), color: p.primary, size: 30)),
        const SizedBox(height: 12), Text(txLabel(s(tx['type'])), style: TextStyle(color: p.text, fontSize: 18, fontWeight: FontWeight.w700)),
        Text('${credit ? '+' : '-'}${money(tx['net_amount'], s(tx['currency']))}', style: TextStyle(color: credit ? p.positive : p.negative, fontSize: 32, fontWeight: FontWeight.w800)),
        const Divider(height: 28),
        row('Statut', s(tx['status'])), row('Date', shortDate(tx['created_at'])), if (s(tx['other_name']).isNotEmpty) row(credit ? 'De' : 'À', s(tx['other_name'])),
        row('Montant', money(tx['amount'], s(tx['currency']))), row(L.t('fees'), money(tx['fee'], s(tx['currency']))), if (s(tx['note']).isNotEmpty) row('Motif', s(tx['note'])),
        row('Référence', s(tx['reference'])),
      ])),
      const SizedBox(height: 12), KButton('Copier la référence', secondary: true, icon: Icons.copy, onPressed: () => copy(context, s(tx['reference']))),
    ]));
  }
}

// ---------- Envoyer (clavier design 2) ----------
class SendScreen extends ConsumerStatefulWidget {
  final String? prefill;
  const SendScreen({super.key, this.prefill});
  @override
  ConsumerState<SendScreen> createState() => _SendState();
}
class _SendState extends ConsumerState<SendScreen> {
  final rec = TextEditingController(), note = TextEditingController();
  String amount = '';
  String cur = 'HTG';
  String? name;
  String? recipientId;
  List<Map<String, dynamic>> sugg = [];
  Timer? deb;
  num fee = 0;
  bool busy = false;
  late final String idem = DateTime.now().microsecondsSinceEpoch.toString();
  String get recKey => recipientId ?? rec.text.trim().replaceFirst(RegExp(r'^@'), '');
  @override
  void dispose() { deb?.cancel(); rec.dispose(); note.dispose(); super.dispose(); }
  void onType(String v) {
    setState(() { name = null; recipientId = null; });
    deb?.cancel();
    final q = v.trim().replaceFirst(RegExp(r'^@'), '');
    if (q.length < 2 || q.contains('@') || RegExp(r'^[0-9+ ]+$').hasMatch(q)) { if (sugg.isNotEmpty) setState(() => sugg = []); return; }
    deb = Timer(const Duration(milliseconds: 300), () async {
      try {
        final r = await rpc('search_users', {'p_q': q}) as List;
        if (!mounted) return;
        setState(() => sugg = r.map((e) => Map<String, dynamic>.from(e as Map)).toList());
      } catch (_) {}
    });
  }
  void pickUser(Map<String, dynamic> u) {
    setState(() {
      recipientId = s(u['id']); name = s(u['name']); sugg = [];
      rec.text = s(u['username']).isEmpty ? s(u['name']) : '@${s(u['username'])}';
    });
  }
  @override
  void initState() {
    super.initState();
    cur = ref.read(currencyProvider);
    if (widget.prefill != null) { rec.text = widget.prefill!; WidgetsBinding.instance.addPostFrameCallback((_) => resolve()); }
  }
  Future<void> resolve() async {
    if (rec.text.trim().isEmpty || recipientId != null) return;
    await guard(context, () async {
      final r = Map<String, dynamic>.from(await rpc('resolve_recipient', {'p_identifier': recKey}) as Map);
      setState(() => name = r['found'] == true ? s(r['name']) : null);
      if (r['found'] != true && mounted) context.toast('Bénéficiaire introuvable');
    });
  }
  Future<void> quote() async {
    final a = num.tryParse(amount);
    if (a == null || a <= 0) { setState(() => fee = 0); return; }
    try { final f = await rpc('quote_fee', {'p_type': 'transfer', 'p_amount': a, 'p_currency': cur}); if (mounted) setState(() => fee = n(f)); } catch (_) {}
  }
  Future<void> send() async {
    final a = num.tryParse(amount);
    if (a == null || a <= 0) { context.toast('Entrez un montant'); return; }
    if (name == null) { await resolve(); if (name == null) return; }
    final ok = await confirmDialog(context, 'Confirmer le transfert', 'Envoyer ${money(a, cur)} à $name\nFrais: ${money(fee, cur)}\nTotal débité: ${money(a + fee, cur)}');
    if (!ok || !mounted) return;
    setState(() => busy = true);
    final done = await guard(context, () async { await rpc('transfer_funds', {'p_recipient': recKey, 'p_amount': a, 'p_currency': cur, 'p_note': note.text.trim().isEmpty ? null : note.text.trim(), 'p_idem': idem}); }, ok: L.t('success'));
    if (mounted) { setState(() => busy = false); if (done) { refreshAll(ref); context.pop(); } }
  }
  @override
  Widget build(BuildContext context) {
    final p = ref.watch(paletteProvider);
    return KPage(title: L.t('send'), scroll: true, body: Column(children: [
      KField(rec, 'Nom, @utilisateur, e-mail ou téléphone', icon: Icons.person_search, onChanged: onType),
      if (sugg.isNotEmpty) Container(margin: const EdgeInsets.only(bottom: 8), decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(14)), child: Column(children: [
        for (final u in sugg) ListTile(dense: true, leading: KAvatar(url: u['avatar'] as String?, name: s(u['name']), radius: 16),
          title: Text(s(u['name']), style: TextStyle(color: p.text, fontWeight: FontWeight.w600)),
          subtitle: s(u['username']).isEmpty ? null : Text('@${s(u['username'])}', style: TextStyle(color: p.muted, fontSize: 12)),
          onTap: () => pickUser(u)),
      ])),
      Row(children: [
        Expanded(child: name != null ? Row(children: [Icon(Icons.verified, color: p.positive, size: 18), const SizedBox(width: 6), Flexible(child: Text(name!, style: TextStyle(color: p.text, fontWeight: FontWeight.w700)))]) : const SizedBox()),
        TextButton(onPressed: resolve, child: Text('Vérifier le bénéficiaire', style: TextStyle(color: p.primary))),
      ]),
      Chips(const ['HTG', 'USD'], cur, (v) { setState(() => cur = v); quote(); }),
      const SizedBox(height: 14),
      KCard(pad: const EdgeInsets.symmetric(vertical: 22), child: Center(child: Column(children: [
        Text(amount.isEmpty ? '0' : amount, style: TextStyle(color: p.text, fontSize: 46, fontWeight: FontWeight.w800)),
        Text('${L.t('fees')}: ${money(fee, cur)}', style: TextStyle(color: p.muted)),
      ]))),
      const SizedBox(height: 10),
      Chips(const ['50', '100', '500', '1000', '5000'], '', (v) { setState(() => amount = v); quote(); }),
      const SizedBox(height: 10),
      Keypad(amount, (v) { setState(() => amount = v); quote(); }),
      const SizedBox(height: 12), KField(note, L.t('note'), icon: Icons.edit_note),
      KButton('${L.t('send')} ${amount.isEmpty ? '' : money(amount, cur)}', loading: busy, onPressed: send),
    ]));
  }
}

// ---------- Dépôt / Retrait Mobile Money (taux de change par canal) ----------
class MoneyMoveScreen extends ConsumerStatefulWidget {
  final bool deposit;
  const MoneyMoveScreen({super.key, required this.deposit});
  @override
  ConsumerState<MoneyMoveScreen> createState() => _MoveState();
}
class _MoveState extends ConsumerState<MoneyMoveScreen> {
  String provider = 'moncash';
  String wallet = 'HTG';           // portefeuille crédité (dépôt) ou débité (retrait)
  final amount = TextEditingController(), phone = TextEditingController();
  M? quote;
  String? quoteErr;
  bool busy = false;
  bool ussd = false;
  String? lastRef, info, payUrl;
  Timer? poll;
  int ticks = 0;
  static const names = {'moncash': 'MonCash', 'natcash': 'NatCash', 'kashpaw': 'Kashpaw', 'all': 'Autres'};
  // Confirmation AUTOMATIQUE: l'application contrôle les dépôts en attente toutes les 5 s (jusqu'à 20 min) sans aucune action de l'utilisateur.
  void startPolling() {
    poll?.cancel(); ticks = 0;
    poll = Timer.periodic(const Duration(seconds: 5), (t) async {
      if (!mounted || ++ticks > 240) { t.cancel(); return; }
      final rows = (ref.read(depositsP).valueOrNull ?? []).where((r) => ['initiee', 'en_attente', 'en_traitement'].contains(r['status'])).take(3).toList();
      if (lastRef != null && !rows.any((r) => r['reference'] == lastRef)) rows.add({'reference': lastRef});
      var changed = false;
      for (final r in rows) {
        try {
          final x = await callFn('verify-provider-transaction', {'reference': r['reference']});
          if (x['status'] == 'confirmee') changed = true;
          final m = s(x['message']);
          if (m.isNotEmpty && !m.startsWith('Paiement non encore') && mounted) setState(() => info = 'Contrôle du paiement: $m');
        } catch (_) {}
      }
      ref.invalidate(depositsP);
      if (changed && mounted) { refreshAll(ref); setState(() { info = 'Paiement confirmé: votre portefeuille a été crédité.'; payUrl = null; }); }
      if (rows.isEmpty) t.cancel();
    });
  }
  @override
  void initState() { super.initState(); if (widget.deposit) WidgetsBinding.instance.addPostFrameCallback((_) => startPolling()); }
  @override
  void dispose() { poll?.cancel(); super.dispose(); }
  Future<void> doQuote() async {
    final a = num.tryParse(amount.text.trim().replaceAll(',', '.'));
    if (a == null || a <= 0) { setState(() { quote = null; quoteErr = null; }); return; }
    try {
      final dir = widget.deposit ? 'deposit' : 'withdrawal';
      // Portefeuille USD: le client saisit des USD, on calcule les gourdes à payer (dépôt) ou à recevoir (retrait).
      final r = wallet == 'USD'
          ? await rpc('quote_conversion_target', {'p_channel': (provider == 'natcash' ? 'natcash' : 'moncash'), 'p_direction': dir, 'p_wallet_amount': a, 'p_wallet_cur': 'USD'})
          : await rpc('quote_conversion', {'p_channel': (provider == 'natcash' ? 'natcash' : 'moncash'), 'p_direction': dir, 'p_amount': a, 'p_paid_cur': 'HTG', 'p_wallet_cur': wallet});
      if (mounted) setState(() { quote = Map<String, dynamic>.from(r as Map); quoteErr = null; });
    } catch (e) { if (mounted) setState(() { quote = null; quoteErr = errMsg(e); }); }
  }
  Future<void> submit() async {
    final a = num.tryParse(amount.text.trim().replaceAll(',', '.'));
    if (a == null || a <= 0) { context.toast('Montant invalide'); return; }
    if (wallet == 'USD' && quote == null) { context.toast('Attendez le calcul du montant en gourdes'); return; }
    final paid = wallet == 'USD' ? n(quote!['paid_amount']) : a;
    setState(() { busy = true; info = null; });
    try {
      final r = await callFn(widget.deposit ? 'request-deposit' : 'request-withdrawal', widget.deposit
          ? {'provider': provider, 'amount': paid, 'currency': 'HTG', 'phone': phone.text.trim(), 'target_currency': wallet, 'ussd': ussd && provider == 'moncash'}
          : {'provider': provider, 'amount': paid, 'currency': 'HTG', 'phone': phone.text.trim(), 'source_currency': wallet});
      if (r['ok'] == true) {
        lastRef = s(r['reference']);
        info = widget.deposit ? 'Demande créée. Terminez le paiement: votre solde sera crédité automatiquement dès sa confirmation.' : (s(r['message']).isEmpty ? 'Retrait confirmé.' : s(r['message']));
        payUrl = s(r['payment_url']).isEmpty ? null : s(r['payment_url']);
        if (widget.deposit) startPolling();
        if (widget.deposit && r['ussd'] == true) info = 'Une invite de paiement a été envoyée sur votre téléphone (${phone.text.trim()}). Validez-la avec votre code: le solde sera crédité automatiquement.';
        if (widget.deposit && s(r['payment_url']).isNotEmpty) await openUrl(s(r['payment_url']));
        if (s(r['message']).isNotEmpty) info = s(r['message']);
        refreshAll(ref);
      } else {
        info = s(r['message']);
      }
    } catch (e) { info = errMsg(e); }
    if (mounted) setState(() => busy = false);
  }
  Future<void> verify() async {
    if (lastRef == null) return;
    setState(() => busy = true);
    try {
      final r = await callFn('verify-provider-transaction', {'reference': lastRef});
      info = r['status'] == 'confirmee' ? 'Dépôt confirmé et crédité.' : (s(r['message']).isEmpty ? 'Pas encore confirmé par le prestataire.' : s(r['message']));
      refreshAll(ref);
    } catch (e) { info = errMsg(e); }
    if (mounted) setState(() => busy = false);
  }
  @override
  Widget build(BuildContext context) {
    final p = ref.watch(paletteProvider);
    final st = ref.watch(settingsP).valueOrNull;
    final dep = widget.deposit;
    final hist = ref.watch(dep ? depositsP : withdrawalsP);
    final q = quote;
    final rate = q?['rate'];
    return KPage(title: dep ? L.t('deposit') : L.t('withdraw'), scroll: true, body: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      StateBanner(moduleState(st, (provider == 'natcash' ? 'natcash' : 'moncash')), names[provider]!),
      Row(children: [for (final k in names.keys.where((k) => dep || k == 'moncash' || k == 'natcash')) Expanded(child: Padding(padding: const EdgeInsets.only(right: 8), child: KCard(color: provider == k ? p.primary : p.surface, pad: const EdgeInsets.symmetric(vertical: 14), onTap: () { setState(() => provider = k); doQuote(); }, child: Center(child: Text(names[k]!, style: TextStyle(fontWeight: FontWeight.w700, color: provider == k ? p.onPrimary : p.text))))))]),
      const SizedBox(height: 14),
      Text(dep ? 'Portefeuille à créditer' : 'Portefeuille à débiter', style: TextStyle(color: p.muted, fontSize: 12)), const SizedBox(height: 6),
      Chips(const ['HTG', 'USD'], wallet, (v) { setState(() => wallet = v); doQuote(); }),
      const SizedBox(height: 12),
      KField(amount, wallet == 'USD' ? (dep ? 'Montant en USD que je veux recevoir' : 'Montant en USD à retirer de mon portefeuille') : (dep ? 'Montant payé (HTG)' : 'Montant à recevoir (HTG)'), type: const TextInputType.numberWithOptions(decimal: true), icon: wallet == 'USD' ? Icons.attach_money : Icons.payments_outlined, onChanged: (_) => doQuote()),
      if (dep && provider == 'moncash') ...[
        Text('Mode de paiement', style: TextStyle(color: p.muted, fontSize: 12)), const SizedBox(height: 6),
        Chips(const ['page', 'ussd'], ussd ? 'ussd' : 'page', (v) => setState(() => ussd = v == 'ussd'), labelOf: (v) => v == 'page' ? 'Page de paiement' : 'Invite sur mon téléphone'),
        const SizedBox(height: 12),
      ],
      KField(phone, dep ? (ussd && provider == 'moncash' ? 'Numéro ${names[provider]} (509XXXXXXXX)' : 'Numéro ${names[provider]} (facultatif)') : 'Numéro ${names[provider]} du bénéficiaire (509XXXXXXXX)', type: TextInputType.phone, icon: Icons.phone_outlined),
      if (!dep) const FeePhaseNote(),
      KCard(child: Column(children: [
        if (quoteErr != null) Text(quoteErr!, style: TextStyle(color: p.negative)),
        if (q != null) ...[
          if (rate != null) Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text('Taux appliqué', style: TextStyle(color: p.muted)), Text('1 USD = ${n(rate)} HTG', style: TextStyle(color: p.text, fontWeight: FontWeight.w700))]),
          if (wallet == 'USD' && q['paid_amount'] != null) Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text(dep ? 'Vous payez (HTG)' : 'Vous recevez (HTG)', style: TextStyle(color: p.text, fontWeight: FontWeight.w800)), Text(money(q['paid_amount'], 'HTG'), style: TextStyle(color: p.primary, fontWeight: FontWeight.w800, fontSize: 18))]),
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text(L.t('fees'), style: TextStyle(color: p.muted)), Text(money(q['fee'], 'HTG'), style: TextStyle(color: p.text, fontWeight: FontWeight.w700))]),
          const Divider(),
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text(dep ? 'Crédité sur le portefeuille' : 'Débité du portefeuille', style: TextStyle(color: p.text, fontWeight: FontWeight.w800)), Text(money(dep ? q['wallet_amount'] : q['total_wallet'], wallet), style: TextStyle(color: p.primary, fontWeight: FontWeight.w800, fontSize: 18))]),
        ],
        if (q == null && quoteErr == null) Text('Saisissez un montant pour voir le détail.', style: TextStyle(color: p.muted, fontSize: 12)),
      ])),
      const SizedBox(height: 14),
      KButton(dep ? 'Créer le dépôt' : 'Demander le retrait', loading: busy, onPressed: submit),
      if (dep && payUrl != null) ...[const SizedBox(height: 8), KButton('Ouvrir la page de paiement', secondary: true, icon: Icons.open_in_new, onPressed: () => openUrl(payUrl!))],
      if (dep && poll != null && poll!.isActive) Padding(padding: const EdgeInsets.only(top: 10), child: Row(children: [const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)), const SizedBox(width: 10), Expanded(child: Text('Vérification automatique en cours…', style: TextStyle(color: p.muted, fontSize: 12)))])),
      if (info != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(info!, style: TextStyle(color: p.text))),
      Section('Mes demandes'),
      asyncBody(hist, (rows) => rows.isEmpty ? Text(L.t('empty'), style: TextStyle(color: p.muted)) : Column(children: [
        for (final r in rows) ListTile(contentPadding: EdgeInsets.zero, title: Text('${names[r['provider']] ?? r['provider']} · ${money(r['amount'], s(r['currency']))}', style: TextStyle(color: p.text)), subtitle: Text('${r['status']} · ${shortDate(r['created_at'])}', style: TextStyle(color: p.muted, fontSize: 12)),
          trailing: Text(s(r['status']) == 'confirmee' ? 'Confirmé' : s(r['status']) == 'echouee' ? 'Échoué' : 'En attente', style: TextStyle(color: s(r['status']) == 'confirmee' ? p.positive : s(r['status']) == 'echouee' ? p.negative : p.muted, fontWeight: FontWeight.w700, fontSize: 12))),
      ])),
    ]));
  }
}
