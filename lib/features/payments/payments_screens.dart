import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/api.dart';
import '../../core/i18n.dart';
import '../../core/providers.dart';
import '../../shared/brand.dart';
import '../../shared/ui.dart';

// ---------- Recevoir: QR personnel ----------
class ReceiveScreen extends ConsumerWidget {
  const ReceiveScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    final prof = ref.watch(profileP);
    return KPage(title: L.t('receive'), scroll: true, body: asyncBody(prof, (pr) {
      final id = s(pr['id']);
      return Column(children: [
        KCard(child: Column(children: [
          Container(padding: const EdgeInsets.all(14), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20)), child: QrImageView(data: 'katkob://u/$id', size: 220, backgroundColor: Colors.white)),
          const SizedBox(height: 14), Text(s(pr['full_name']), style: TextStyle(color: p.text, fontSize: 18, fontWeight: FontWeight.w800)),
          Text(s(pr['email']), style: TextStyle(color: p.muted)),
        ])),
        const SizedBox(height: 12),
        KButton('Copier mon identifiant', secondary: true, icon: Icons.copy, onPressed: () => copy(context, id)),
        const SizedBox(height: 8), KButton('Copier mon e-mail', secondary: true, icon: Icons.mail_outline, onPressed: () => copy(context, s(pr['email']))),
        const SizedBox(height: 12), Text('Pour être payé avec un montant précis, créez une demande de paiement.', style: TextStyle(color: p.muted), textAlign: TextAlign.center),
      ]);
    }));
  }
}

// ---------- Payer avec un code ----------
class PayCodeScreen extends ConsumerStatefulWidget {
  const PayCodeScreen({super.key});
  @override
  ConsumerState<PayCodeScreen> createState() => _PayCodeState();
}
class _PayCodeState extends ConsumerState<PayCodeScreen> {
  final code = TextEditingController();
  M? info;
  bool busy = false;
  @override
  void initState() {
    super.initState();
    // Retour de la page de scan (web/scan.html): l'adresse contient #/pay?code=XXXX
    final m = RegExp(r'[?&]code=([A-Za-z0-9_-]+)').firstMatch(Uri.base.fragment);
    if (m != null) {
      code.text = m.group(1)!;
      WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) lookup(); });
    }
  }
  Future<void> scan() async {
    final here = Uri.base;
    final seg = here.pathSegments.isNotEmpty ? '${here.pathSegments.first}/' : '';
    final url = kIsWeb
        ? Uri(scheme: here.scheme, host: here.host, port: here.hasPort ? here.port : null, path: '/${seg}scan.html')
        : Uri.https('davenji-official.github.io', '/KATKOB/scan.html');
    try { await launchUrl(url, webOnlyWindowName: '_self'); } catch (_) { if (mounted) context.toast('Scan indisponible: saisissez le code'); }
  }
  Future<void> lookup() async {
    var c = code.text.trim();
    if (c.contains('/')) c = c.split('/').last;
    setState(() => busy = true);
    await guard(context, () async {
      final r = Map<String, dynamic>.from(await rpc('lookup_payment_request', {'p_code': c}) as Map);
      setState(() => info = r['found'] == true ? r : null);
      if (r['found'] != true && mounted) context.toast('Code introuvable');
    });
    if (mounted) setState(() => busy = false);
  }
  Future<void> pay() async {
    final i = info!;
    if (!await confirmDialog(context, 'Confirmer le paiement', 'Payer ${money(i['amount'], s(i['currency']))} à ${i['merchant']} ?')) return;
    if (!mounted) return;
    setState(() => busy = true);
    final ok = await guard(context, () async { await rpc('pay_payment_request', {'p_code': i['code'], 'p_idem': null}); }, ok: L.t('success'));
    if (mounted) { setState(() => busy = false); if (ok) { refreshAll(ref); setState(() => info = null); code.clear(); } }
  }
  @override
  Widget build(BuildContext context) {
    final p = ref.watch(paletteProvider);
    return KPage(title: L.t('pay'), scroll: true, body: Column(children: [
      KButton('Scanner un QR avec la caméra', icon: Icons.qr_code_scanner, onPressed: scan),
      const SizedBox(height: 8),
      KField(code, 'Ou saisissez / collez le code (ex. PR1A2B3C4D5E)', icon: Icons.qr_code_2),
      KButton('Rechercher', loading: busy && info == null, onPressed: lookup),
      if (info != null) ...[
        const SizedBox(height: 16),
        KCard(child: Column(children: [
          Text(s(info!['merchant']), style: TextStyle(color: p.text, fontSize: 18, fontWeight: FontWeight.w800)),
          Text(money(info!['amount'], s(info!['currency'])), style: TextStyle(color: p.primary, fontSize: 32, fontWeight: FontWeight.w800)),
          if (s(info!['note']).isNotEmpty) Text(s(info!['note']), style: TextStyle(color: p.muted)),
          Text('Statut: ${info!['status']}', style: TextStyle(color: p.muted)),
        ])),
        const SizedBox(height: 12), KButton('Payer maintenant', loading: busy, onPressed: info!['status'] == 'en_attente' ? pay : null),
      ],
    ]));
  }
}

// ---------- Demande de paiement ----------
class PaymentRequestScreen extends ConsumerStatefulWidget {
  const PaymentRequestScreen({super.key});
  @override
  ConsumerState<PaymentRequestScreen> createState() => _PRState();
}
class _PRState extends ConsumerState<PaymentRequestScreen> {
  final amount = TextEditingController(), note = TextEditingController();
  String cur = 'HTG';
  String? code;
  bool busy = false;
  @override
  Widget build(BuildContext context) {
    final p = ref.watch(paletteProvider);
    return KPage(title: L.t('request'), scroll: true, body: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Chips(const ['HTG', 'USD'], cur, (v) => setState(() => cur = v)), const SizedBox(height: 12),
      KField(amount, L.t('amount'), type: const TextInputType.numberWithOptions(decimal: true), icon: Icons.payments_outlined),
      KField(note, L.t('note'), icon: Icons.edit_note),
      KButton('Créer la demande', loading: busy, onPressed: () async {
        setState(() => busy = true);
        await guard(context, () async {
          final r = Map<String, dynamic>.from(await rpc('create_payment_request', {'p_amount': num.parse(amount.text), 'p_currency': cur, 'p_note': note.text.trim()}) as Map);
          setState(() => code = s(r['code']));
          ref.invalidate(payReqP);
        });
        if (mounted) setState(() => busy = false);
      }),
      if (code != null) ...[
        const SizedBox(height: 16),
        KCard(child: Center(child: Column(children: [
          Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18)), child: QrImageView(data: 'katkob://pay/$code', size: 190, backgroundColor: Colors.white)),
          const SizedBox(height: 10), Text(code!, style: TextStyle(color: p.text, fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: 2)),
          TextButton.icon(onPressed: () => copy(context, code!), icon: const Icon(Icons.copy, size: 18), label: const Text('Copier le code')),
        ]))),
      ],
      Section('Mes demandes'),
      asyncBody(ref.watch(payReqP), (all) {
        final rows = all.where((r) => r['merchant_id'] == uid).toList();
        if (rows.isEmpty) return Text(L.t('empty'), style: TextStyle(color: p.muted));
        return Column(children: [
          for (final r in rows) ListTile(contentPadding: EdgeInsets.zero, onTap: () => _showRequest(context, ref, r),
            title: Text('${r['code']} · ${money(r['amount'], s(r['currency']))}', style: TextStyle(color: p.text)),
            subtitle: Text('${r['status']} · ${shortDate(r['created_at'])}', style: TextStyle(color: p.muted, fontSize: 12)),
            trailing: Icon(Icons.qr_code_2, color: r['status'] == 'en_attente' ? p.primary : p.muted)),
        ]);
      }),
    ]));
  }
}

// ---------- Split payment ----------
class SplitScreen extends ConsumerStatefulWidget {
  const SplitScreen({super.key});
  @override
  ConsumerState<SplitScreen> createState() => _SplitState();
}
class _SplitState extends ConsumerState<SplitScreen> {
  final title = TextEditingController(), total = TextEditingController(), find = TextEditingController();
  String cur = 'HTG';
  String mode = 'equal';
  bool busy = false;
  final List<Map<String, dynamic>> parts = [];
  final Map<String, TextEditingController> shareCtl = {};
  List<Map<String, dynamic>> sugg = [];
  Timer? deb;

  @override
  void dispose() {
    deb?.cancel();
    for (final c in shareCtl.values) { c.dispose(); }
    title.dispose();
    total.dispose();
    find.dispose();
    super.dispose();
  }

  num get totalNum => num.tryParse(total.text.trim().replaceAll(',', '.')) ?? 0;
  num shareOf(Map<String, dynamic> p) => num.tryParse((shareCtl[s(p['key'])]?.text ?? '').trim().replaceAll(',', '.')) ?? 0;
  num get assigned => parts.fold<num>(0, (a, p) => a + shareOf(p));

  void onFind(String v) {
    setState(() {});
    deb?.cancel();
    final q = v.trim();
    if (q.length < 2) { if (sugg.isNotEmpty) { setState(() => sugg = []); } return; }
    deb = Timer(const Duration(milliseconds: 300), () async {
      try {
        final r = await rpc('search_users', {'p_q': q}) as List;
        if (!mounted) return;
        setState(() => sugg = r.map((e) => Map<String, dynamic>.from(e as Map)).where((u) => !parts.any((p) => p['id'] == u['id'])).toList());
      } catch (_) {}
    });
  }

  void add(Map<String, dynamic> p) {
    final key = s(p['key']);
    if (parts.any((x) => x['key'] == key)) return;
    setState(() {
      parts.add(p);
      shareCtl[key] = TextEditingController();
      sugg = [];
      find.clear();
    });
  }

  void addUser(Map<String, dynamic> u) => add({'key': s(u['id']), 'id': s(u['id']), 'name': s(u['name']), 'username': s(u['username'])});

  void addTyped() {
    final q = find.text.trim();
    if (q.length < 3) return;
    add({'key': 'q:${q.toLowerCase()}', 'q': q, 'name': q, 'username': ''});
  }

  void removeAt(int i) {
    final key = s(parts[i]['key']);
    setState(() {
      parts.removeAt(i);
      shareCtl.remove(key)?.dispose();
    });
  }

  /// Remplit les montants personnalisés avec une répartition égale (le dernier prend l'arrondi).
  void equalize() {
    if (parts.isEmpty || totalNum <= 0) return;
    final base = (totalNum / parts.length * 100).floor() / 100;
    final last = double.parse((totalNum - base * (parts.length - 1)).toStringAsFixed(2));
    setState(() {
      for (var i = 0; i < parts.length; i++) { shareCtl[s(parts[i]['key'])]!.text = (i == parts.length - 1 ? last : base).toStringAsFixed(2); }
    });
  }

  Future<void> create() async {
    final tot = num.tryParse(total.text.trim().replaceAll(',', '.'));
    if (title.text.trim().isEmpty) { context.toast('Donnez un titre au partage'); return; }
    if (tot == null || tot <= 0) { context.toast('Montant total invalide'); return; }
    if (parts.isEmpty) { context.toast('Ajoutez au moins un participant'); return; }
    if (mode == 'custom' && (assigned - tot).abs() > 0.004) { context.toast('La somme des parts doit être égale au total'); return; }
    final list = <Map<String, dynamic>>[
      for (final p in parts) {
        if (p['id'] != null) 'id': p['id'] else 'q': p['q'],
        if (mode == 'custom') 'share': shareOf(p),
      },
    ];
    setState(() => busy = true);
    final ok = await guard(context, () async {
      await rpc('create_split_v2', {'p_title': title.text.trim(), 'p_total': tot, 'p_currency': cur, 'p_parts': list, 'p_mode': mode, 'p_days': 7});
      ref.invalidate(splitsP);
    }, ok: 'Partage créé, les participants sont notifiés.');
    if (!mounted) return;
    setState(() {
      busy = false;
      if (ok) {
        title.clear();
        total.clear();
        find.clear();
        for (final c in shareCtl.values) { c.dispose(); }
        shareCtl.clear();
        parts.clear();
        sugg = [];
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = ref.watch(paletteProvider);
    final typed = find.text.trim();
    return KPage(title: L.t('split'), scroll: true, body: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      KCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Nouveau partage', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 16)), const SizedBox(height: 10),
        KField(title, 'Titre (ex. Dîner)', icon: Icons.title),
        KField(total, 'Total à collecter', type: const TextInputType.numberWithOptions(decimal: true), icon: Icons.payments_outlined, onChanged: (_) => setState(() {})),
        Chips(const ['HTG', 'USD'], cur, (v) => setState(() => cur = v)), const SizedBox(height: 14),
        Text('Participants', style: TextStyle(color: p.text, fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        KField(find, 'Rechercher: nom, @utilisateur, e-mail ou téléphone', icon: Icons.person_search, onChanged: onFind),
        if (sugg.isNotEmpty) Container(margin: const EdgeInsets.only(bottom: 8), decoration: BoxDecoration(color: p.surface2, borderRadius: BorderRadius.circular(14)), child: Column(children: [
          for (final u in sugg) ListTile(dense: true,
            leading: KAvatar(url: u['avatar'] as String?, name: s(u['name']), radius: 16),
            title: Text(s(u['name']), style: TextStyle(color: p.text, fontWeight: FontWeight.w600)),
            subtitle: Text(u['via'] == 'email' ? 'trouvé par e-mail' : (u['via'] == 'phone' ? 'trouvé par téléphone' : (s(u['username']).isEmpty ? '' : '@${s(u['username'])}')), style: TextStyle(color: p.muted, fontSize: 12)),
            onTap: () => addUser(u)),
        ])),
        if (typed.length >= 3 && sugg.isEmpty) Align(alignment: Alignment.centerLeft, child: TextButton.icon(onPressed: addTyped, icon: const Icon(Icons.add, size: 18), label: Text('Ajouter « $typed » tel quel'))),
        if (parts.isEmpty) Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Text('Aucun participant pour le moment. Vous pouvez en ajouter autant que vous voulez.', style: TextStyle(color: p.muted, fontSize: 12))),
        for (var i = 0; i < parts.length; i++) ListTile(
          contentPadding: EdgeInsets.zero, dense: true,
          leading: CircleAvatar(radius: 16, backgroundColor: p.surface2, child: Icon(Icons.person, size: 18, color: p.primary)),
          title: Text(s(parts[i]['name']), style: TextStyle(color: p.text, fontWeight: FontWeight.w600)),
          subtitle: s(parts[i]['username']).isEmpty ? null : Text('@${s(parts[i]['username'])}', style: TextStyle(color: p.muted, fontSize: 12)),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            if (mode == 'custom') SizedBox(width: 104, child: TextField(
              controller: shareCtl[s(parts[i]['key'])],
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              style: TextStyle(color: p.text),
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(isDense: true, hintText: '0.00', suffixText: cur),
            )),
            IconButton(icon: Icon(Icons.close, color: p.muted), onPressed: () => removeAt(i)),
          ]),
        ),
        const SizedBox(height: 10),
        Chips(const ['equal', 'custom'], mode, (v) => setState(() => mode = v), labelOf: (v) => v == 'equal' ? 'Parts égales' : 'Montants personnalisés'),
        const SizedBox(height: 6),
        if (mode == 'equal' && parts.isNotEmpty && totalNum > 0) Text('Chaque participant paie environ ${money(totalNum / parts.length, cur)} (le dernier prend l\'arrondi).', style: TextStyle(color: p.muted, fontSize: 12)),
        if (mode == 'custom') Row(children: [
          Expanded(child: Text('Réparti: ${money(assigned, cur)} sur ${money(totalNum, cur)} · reste ${money(totalNum - assigned, cur)}', style: TextStyle(color: (assigned - totalNum).abs() < 0.005 ? p.positive : p.negative, fontSize: 12))),
          TextButton(onPressed: equalize, child: const Text('Répartir également')),
        ]),
        const SizedBox(height: 8),
        KButton('Créer le partage', loading: busy, onPressed: create),
      ])),
      Section('Mes partages'),
      asyncBody(ref.watch(splitsP), (rows) => rows.isEmpty ? Text(L.t('empty'), style: TextStyle(color: p.muted)) : Column(children: [
        for (final sp in rows) Builder(builder: (_) {
          final parts = (sp['split_participants'] as List).cast<Map>();
          final mine = parts.where((x) => x['user_id'] == uid).toList();
          final isOrg = sp['organizer_id'] == uid;
          final paid = parts.where((x) => x['paid'] == true).length;
          return Padding(padding: const EdgeInsets.only(bottom: 10), child: KCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [Expanded(child: Text(s(sp['title']), style: TextStyle(color: p.text, fontWeight: FontWeight.w800))), Text(s(sp['status']), style: TextStyle(color: p.muted))]),
            Text('${money(sp['total'], s(sp['currency']))} · $paid/${parts.length} payé(s)${isOrg ? ' · vous organisez' : ''}', style: TextStyle(color: p.muted, fontSize: 12)),
            const SizedBox(height: 8), ClipRRect(borderRadius: BorderRadius.circular(6), child: LinearProgressIndicator(value: parts.isEmpty ? 0 : paid / parts.length, minHeight: 8, backgroundColor: p.surface2, color: p.primary)),
            const SizedBox(height: 8),
            Row(children: [
              if (mine.isNotEmpty && mine.first['paid'] != true && sp['status'] == 'ouvert') FilledButton(onPressed: () => guard(context, () async { await rpc('pay_split_share', {'p_split': sp['id']}); refreshAll(ref); }, ok: 'Part payée'), child: Text('Payer ${money(mine.first['share'], s(sp['currency']))}')),
              const Spacer(),
              if (isOrg && sp['status'] == 'ouvert') TextButton(onPressed: () => guard(context, () async { await rpc('cancel_split', {'p_split': sp['id']}); refreshAll(ref); }, ok: 'Partage annulé et remboursé'), child: const Text('Annuler')),
            ]),
          ])));
        }),
      ])),
    ]));
  }
}

// ---------- Détail d'une demande: code, QR, partage (tant qu'elle est valide) ----------
void _showRequest(BuildContext context, WidgetRef ref, Map<String, dynamic> r) {
  final p = ref.read(paletteProvider);
  final code = s(r['code']);
  final valid = r['status'] == 'en_attente';
  final msg = 'Payez ${money(r['amount'], s(r['currency']))} sur KATKOB.\nCode de paiement: $code\n(KATKOB > Payer > saisir le code)';
  Future<void> open(String url) async { try { await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication); } catch (_) {} }
  showModalBottomSheet(context: context, isScrollControlled: true, backgroundColor: p.surface, shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    builder: (ctx) => SafeArea(child: SingleChildScrollView(padding: const EdgeInsets.all(20), child: Column(mainAxisSize: MainAxisSize.min, children: [
      Text(money(r['amount'], s(r['currency'])), style: TextStyle(color: p.primary, fontSize: 30, fontWeight: FontWeight.w800)),
      if (s(r['note']).isNotEmpty) Text(s(r['note']), style: TextStyle(color: p.muted)),
      const SizedBox(height: 4), Text('Statut: ${r['status']}', style: TextStyle(color: valid ? p.positive : p.muted, fontWeight: FontWeight.w700)),
      const SizedBox(height: 12),
      if (valid) Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18)), child: QrImageView(data: 'katkob://pay/$code', size: 200, backgroundColor: Colors.white))
      else Text('Cette demande n\'est plus valide: le QR et le code sont désactivés.', textAlign: TextAlign.center, style: TextStyle(color: p.muted)),
      const SizedBox(height: 10), SelectableText(code, style: TextStyle(color: p.text, fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: 2)),
      const SizedBox(height: 10),
      if (valid) Wrap(spacing: 8, runSpacing: 4, alignment: WrapAlignment.center, children: [
        TextButton.icon(onPressed: () => copy(context, code), icon: const Icon(Icons.copy, size: 18), label: const Text('Copier le code')),
        TextButton.icon(onPressed: () => copy(context, msg), icon: const Icon(Icons.content_copy, size: 18), label: const Text('Copier le message')),
        TextButton.icon(onPressed: () => open('https://wa.me/?text=${Uri.encodeComponent(msg)}'), icon: const Icon(Icons.chat, size: 18), label: const Text('WhatsApp')),
        TextButton.icon(onPressed: () => open('sms:?body=${Uri.encodeComponent(msg)}'), icon: const Icon(Icons.sms_outlined, size: 18), label: const Text('SMS')),
      ]),
      if (valid) TextButton(onPressed: () async { Navigator.pop(ctx); await guard(context, () async { await rpc('cancel_payment_request', {'p_code': code}); ref.invalidate(payReqP); }, ok: 'Demande annulée'); }, child: Text('Annuler cette demande', style: TextStyle(color: p.negative))),
    ]))));
}
