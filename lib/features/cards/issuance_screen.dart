import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api.dart';
import '../../core/config.dart';
import '../../core/providers.dart';
import '../../shared/brand.dart';
import '../../shared/ui.dart';
import 'cards_screen.dart' show newIdem;

const _reasonText = {
  'ACCOUNT_RESTRICTED': 'Votre compte est restreint.',
  'KYC_REQUIRED': 'Votre identité générale doit être approuvée par l\'équipe KATKOB avant de créer une carte.',
  'CARD_KYC_REQUIRED': 'Votre dossier carte doit être complété, transmis au fournisseur et approuvé.',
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
  String? err, result, errRaw;
  bool busy = false;
  String idem = newIdem();
  @override
  void initState() { super.initState(); WidgetsBinding.instance.addPostFrameCallback((_) => load()); }
  List<String> brands() {
    final prog = ref.read(settingsP).valueOrNull?['card_program'];
    final b = (prog is Map ? prog['available_brands'] : null);
    return b is List && b.isNotEmpty ? b.map((e) => '$e').toList() : ['visa'];
  }
  Future<void> load() async {
    final bs = brands();
    if (!bs.contains(brand)) brand = bs.first;
    setState(() { err = null; errRaw = null; });
    try {
      final r = await rpc('issuance_quote', {'p_brand': brand, 'p_kind': 'virtual'});
      if (mounted) setState(() => q = Map<String, dynamic>.from(r as Map));
    } catch (e) { if (mounted) setState(() { err = errMsg(e); errRaw = rawErr(e); q = null; }); }
  }
  Future<void> submit() async {
    final x = q!;
    final ok = await confirmDialog(context, 'Confirmer la création', 'Total prélevé: ${money(x['total'], 'USD')}\nMontant crédité sur la carte: ${money(x['card_credit'], 'USD')}\nSolde du portefeuille après: ${money(x['wallet_after'], 'USD')}');
    if (!ok || !mounted) return;
    setState(() { busy = true; result = null; });
    try {
      final r = await callFn('card-action', {'action': 'issue', 'brand': brand, 'idem': idem});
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
    final bs = brands();
    final reasons = x == null ? <String>[] : (x['reasons'] as List).map((e) => '$e').toList();
    Widget row(String a, String b, {bool bold = false}) => Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text(a, style: TextStyle(color: bold ? p.text : p.muted, fontWeight: bold ? FontWeight.w800 : FontWeight.w400)), Text(b, style: TextStyle(color: p.text, fontWeight: bold ? FontWeight.w800 : FontWeight.w600, fontSize: bold ? 18 : 14))]));
    final needKyc = reasons.contains('CARD_KYC_REQUIRED');
    final cardKycApproved = s(ref.watch(cardKycP).valueOrNull?['provider_status']) == 'approuve';   // dossier approuvé: plus aucun formulaire
    return KPage(title: 'Nouvelle carte', scroll: true, body: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      StateBanner(moduleState(st, 'cards'), 'Cartes'),
      const _KycSteps(),
      KatkobCard(label: 'Aperçu', amount: n(x?['card_credit']), currency: 'USD', name: s(prof?['full_name']).toUpperCase(), brand: brand, expiry: '••/••', height: 200),
      const SizedBox(height: 14),
      if (bs.length > 1) ...[Chips(bs, brand, (v) { setState(() => brand = v); load(); }, labelOf: (v) => v == 'visa' ? 'Visa' : 'Mastercard'), const SizedBox(height: 14)]
      else Text('Carte virtuelle ${brand == 'visa' ? 'Visa' : 'Mastercard'} en dollars (USD)', style: TextStyle(color: p.muted, fontSize: 12)),
      const SizedBox(height: 8),
      if (err != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(err!, style: TextStyle(color: p.negative, fontSize: 12))),
      if (err != null && errRaw != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: SelectableText('Détail technique: $errRaw\nServeur: ${Uri.tryParse(Env.url)?.host ?? 'inconnu'}', style: TextStyle(color: p.muted, fontSize: 10.5))),
      if (!cardKycApproved && (needKyc || (x == null && err != null))) _CardKycStep(onChanged: load),
      if (cardKycApproved && x == null && err != null) ...[
        KButton('Réessayer', secondary: true, icon: Icons.refresh, onPressed: load),
        const SizedBox(height: 8),
        KButton('Déposer des fonds', secondary: true, icon: Icons.south_west, onPressed: () => context.push('/deposit')),
      ],
      if (x != null && !needKyc) ...[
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
        for (final r in reasons) Padding(padding: const EdgeInsets.only(bottom: 6), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Icon(Icons.info_outline, color: p.negative, size: 18), const SizedBox(width: 8), Expanded(child: Text(r == 'INSUFFICIENT_FUNDS' ? 'Il manque ${money(x['missing'], 'USD')} dans votre portefeuille USD.' : (r == 'KYC_REQUIRED' ? '${_reasonText[r]} Statut actuel: ${x['kyc_status']}. Un envoi de documents ne suffit pas: il faut la décision « approuvé ».' : (_reasonText[r] ?? r)), style: TextStyle(color: p.text, fontSize: 13)))])),
        if (reasons.contains('KYC_REQUIRED')) KButton('Vérifier mon identité', secondary: true, icon: Icons.badge_outlined, onPressed: () => context.push('/kyc')),
        if (reasons.contains('INSUFFICIENT_FUNDS')) ...[const SizedBox(height: 8), KButton('Déposer des fonds', secondary: true, icon: Icons.south_west, onPressed: () => context.push('/deposit'))],
        const SizedBox(height: 10),
        KButton('Payer et créer ma carte', loading: busy, onPressed: x['eligible'] == true ? submit : null),
      ],
      if (x != null && needKyc) ...[const SizedBox(height: 8), for (final r in reasons.where((e) => e != 'CARD_KYC_REQUIRED')) Text('• ${_reasonText[r] ?? r}', style: TextStyle(color: p.muted, fontSize: 12))],
      if (result != null) Padding(padding: const EdgeInsets.only(top: 14), child: Text(result!, style: TextStyle(color: p.text, fontWeight: FontWeight.w600))),
      const SizedBox(height: 16),
      Text('Les frais de création sont facturés par KATKOB. La recharge initiale reste votre argent: elle n\'est confirmée qu\'une fois présente sur la carte. Une seule demande à la fois; chaque carte doit être créée avant la suivante.', style: TextStyle(color: p.muted, fontSize: 12, height: 1.4)),
      Section('Mes demandes'),
      asyncBody(ref.watch(issuanceReqP), (rows) => rows.isEmpty ? Text('Aucune demande.', style: TextStyle(color: p.muted)) : Column(children: [
        for (final r in rows) ListTile(dense: true, contentPadding: EdgeInsets.zero, title: Text('${r['reference']} · ${s(r['brand']).toUpperCase()} · ${money(r['total_amount'], 'USD')}', style: TextStyle(color: p.text)), subtitle: Text('${r['status']} · ${shortDate(r['created_at'])}${s(r['error']).isEmpty ? '' : '\n${r['error']}'}', style: TextStyle(color: p.muted, fontSize: 12))),
      ])),
    ]));
  }
}

// ---------- Dossier carte (complément de vérification exigé pour émettre une carte) ----------
class _CardKycStep extends ConsumerStatefulWidget {
  final Future<void> Function() onChanged;
  const _CardKycStep({required this.onChanged});
  @override
  ConsumerState<_CardKycStep> createState() => _CardKycState();
}
class _CardKycState extends ConsumerState<_CardKycStep> {
  String idType = 'national_id', employment = 'employed';
  final idNumber = TextEditingController(), line1 = TextEditingController(), city = TextEditingController(), state = TextEditingController(), postal = TextEditingController(),
      occupation = TextEditingController(), purpose = TextEditingController(text: 'Achats en ligne'), salary = TextEditingController(), volume = TextEditingController(), birthPlace = TextEditingController();
  bool busy = false;
  String? msg;
  Future<void> send() async {
    setState(() { busy = true; msg = null; });
    try {
      await rpc('save_card_kyc_profile', {
        'p_id_type': idType, 'p_id_number': idNumber.text.trim(), 'p_line1': line1.text.trim(), 'p_city': city.text.trim(), 'p_state': state.text.trim(), 'p_postal': postal.text.trim().isEmpty ? '0000' : postal.text.trim(),
        'p_occupation': occupation.text.trim().toLowerCase().replaceAll(RegExp(r'\s+'), '_'), 'p_employment': employment, 'p_purpose': purpose.text.trim(), 'p_salary': salary.text.trim(), 'p_volume': volume.text.trim(), 'p_birth_place': birthPlace.text.trim(),
      });
      final r = await callFn('card-action', {'action': 'kyc_submit'});
      msg = s(r['message']).isEmpty ? (r['ok'] == true ? 'Dossier transmis.' : 'Échec') : s(r['message']);
      ref.invalidate(cardKycP);
      await widget.onChanged();
    } catch (e) { msg = errMsg(e); }
    if (mounted) setState(() => busy = false);
  }
  Future<void> refresh() async {
    setState(() { busy = true; msg = null; });
    try {
      final r = await callFn('card-action', {'action': 'kyc_status'});
      msg = r['status'] == 'approuve' ? 'Dossier approuvé.' : (r['status'] == 'refuse' ? 'Dossier refusé.' : 'Toujours en cours d\'examen.');
      ref.invalidate(cardKycP);
      await widget.onChanged();
    } catch (e) { msg = errMsg(e); }
    if (mounted) setState(() => busy = false);
  }
  @override
  Widget build(BuildContext context) {
    final p = ref.watch(paletteProvider);
    final k = ref.watch(cardKycP).valueOrNull;
    final mainKyc = s(ref.watch(profileP).valueOrNull?['kyc_status']);
    if (mainKyc != 'verifie') {
      final txt = mainKyc == 'en_cours'
          ? 'Vos documents d\'identité ont été reçus. Ils sont en attente d\'approbation par l\'équipe KATKOB. Le dossier carte s\'ouvrira dès l\'approbation.'
          : mainKyc == 'refuse'
              ? 'Votre vérification d\'identité a été refusée. Renvoyez des documents lisibles dans « Vérification d\'identité ».'
              : 'Votre identité n\'est pas encore vérifiée. Envoyez vos documents dans « Vérification d\'identité ».';
      return KCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [Icon(mainKyc == 'en_cours' ? Icons.hourglass_top : Icons.badge_outlined, color: p.primary), const SizedBox(width: 10), Expanded(child: Text(txt, style: TextStyle(color: p.text, fontSize: 13)))]),
        const SizedBox(height: 10),
        if (mainKyc == 'en_cours') KButton('Actualiser mon statut', secondary: true, icon: Icons.sync, onPressed: () async { ref.invalidate(profileP); await widget.onChanged(); })
        else KButton('Ouvrir la vérification d\'identité', secondary: true, icon: Icons.arrow_forward, onPressed: () => context.push('/kyc')),
      ]));
    }
    final status = s(k?['provider_status']).isEmpty ? 'non_soumis' : s(k?['provider_status']);
    if (status == 'en_cours') {
      return KCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [Icon(Icons.hourglass_top, color: p.primary), const SizedBox(width: 10), Expanded(child: Text('Votre dossier carte est en cours d\'examen. Vous serez notifié dès la décision.', style: TextStyle(color: p.text)))]),
        const SizedBox(height: 10), KButton('Vérifier le statut', secondary: true, icon: Icons.sync, loading: busy, onPressed: refresh),
        if (msg != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(msg!, style: TextStyle(color: p.muted))),
      ]));
    }
    final types = const {'national_id': 'Carte d\'identité nationale', 'passport': 'Passeport', 'drivers_license': 'Permis de conduire', 'voters_card': 'Carte d\'électeur'};
    return KCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Dossier carte', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 16)),
      const SizedBox(height: 4), Text('Informations complémentaires exigées pour émettre une carte. Votre pièce d\'identité déjà envoyée est réutilisée.', style: TextStyle(color: p.muted, fontSize: 12)),
      if (status == 'refuse') Padding(padding: const EdgeInsets.only(top: 8), child: Text('Dernier dossier refusé${s(k?['error']).isEmpty ? '' : ': ${k?['error']}'}. Corrigez puis renvoyez.', style: TextStyle(color: p.negative, fontSize: 12))),
      const SizedBox(height: 12),
      Chips(types.keys.toList(), idType, (v) => setState(() => idType = v), labelOf: (v) => types[v]!),
      const SizedBox(height: 12),
      KField(idNumber, 'Numéro de la pièce', icon: Icons.badge_outlined), KField(line1, 'Adresse', icon: Icons.home_outlined), KField(city, 'Ville', icon: Icons.location_city),
      KField(state, 'Département', icon: Icons.map_outlined), KField(postal, 'Code postal (facultatif)', icon: Icons.markunread_mailbox_outlined), KField(birthPlace, 'Lieu de naissance', icon: Icons.place_outlined),
      KField(occupation, 'Profession (ex. commerçant, étudiant)', icon: Icons.work_outline),
      Text('Situation professionnelle', style: TextStyle(color: p.muted, fontSize: 12)), const SizedBox(height: 6),
      Chips(const ['employed', 'self_employed', 'student', 'unemployed', 'retired'], employment, (v) => setState(() => employment = v), labelOf: (v) => {'employed': 'Salarié', 'self_employed': 'Indépendant', 'student': 'Étudiant', 'unemployed': 'Sans emploi', 'retired': 'Retraité'}[v]!),
      const SizedBox(height: 12),
      KField(purpose, 'Usage prévu de la carte', icon: Icons.shopping_bag_outlined),
      KField(salary, 'Revenu annuel (USD)', type: TextInputType.number, icon: Icons.attach_money), KField(volume, 'Volume mensuel prévu (USD)', type: TextInputType.number, icon: Icons.stacked_line_chart),
      KButton('Envoyer mon dossier carte', loading: busy, onPressed: send),
      if (msg != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(msg!, style: TextStyle(color: p.text))),
    ]));
  }
}


// ---------- Étapes visibles: identité générale -> infos cartes -> fournisseur -> résultat ----------
class _KycSteps extends ConsumerWidget {
  const _KycSteps();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    final mainKyc = s(ref.watch(profileP).valueOrNull?['kyc_status']);
    final k = ref.watch(cardKycP).valueOrNull;
    final ck = s(k?['provider_status']).isEmpty ? 'non_soumis' : s(k?['provider_status']);
    final hasForm = k != null && s(k['id_number']).isNotEmpty;
    // 'ok' | 'wait' | 'bad' | 'todo'
    final steps = <(String, String)>[
      mainKyc == 'verifie' ? ('ok', 'Identité générale vérifiée.')
          : mainKyc == 'en_cours' ? ('wait', 'Identité envoyée: en attente d\'approbation par l\'équipe KATKOB.')
          : mainKyc == 'refuse' ? ('bad', 'Identité refusée: renvoyez vos documents.')
          : ('todo', 'Identité à vérifier dans « Vérification d\'identité ».'),
      ck == 'non_soumis' && !hasForm ? ('todo', 'Informations complémentaires nécessaires pour les cartes.') : ('ok', 'Informations complémentaires pour les cartes complétées.'),
      ck == 'approuve' ? ('ok', 'Dossier transmis au fournisseur.')
          : ck == 'en_cours' ? ('wait', 'Dossier transmis au fournisseur, en cours d\'examen.')
          : ck == 'refuse' ? ('bad', 'Dossier à corriger${s(k?['error']).isEmpty ? '' : ': ${k?['error']}'}')
          : ('todo', 'Dossier pas encore transmis au fournisseur.'),
      ck == 'approuve' ? ('ok', 'Vérification fournisseur approuvée. Vous pouvez créer votre carte.') : ('todo', 'Approbation du fournisseur en attente.'),
    ];
    IconData ic(String t) => t == 'ok' ? Icons.check_circle : t == 'wait' ? Icons.hourglass_top : t == 'bad' ? Icons.error_outline : Icons.radio_button_unchecked;
    Color col(String t) => t == 'ok' ? p.positive : t == 'bad' ? p.negative : (t == 'wait' ? p.primary : p.muted);
    return Padding(padding: const EdgeInsets.only(bottom: 12), child: KCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Étapes pour obtenir votre carte', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 14)),
      const SizedBox(height: 8),
      for (final e in steps) Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Icon(ic(e.$1), color: col(e.$1), size: 18), const SizedBox(width: 8), Expanded(child: Text(e.$2, style: TextStyle(color: e.$1 == 'todo' ? p.muted : p.text, fontSize: 12.5)))])),
    ])));
  }
}
