import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:local_auth/local_auth.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../shared/kyc_docs.dart';
import '../../core/api.dart';
import '../../core/i18n.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../shared/brand.dart';
import '../../shared/ui.dart';

// ================= PROFIL (onglet) =================
class SettingsTab extends ConsumerWidget {
  const SettingsTab({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    final prof = ref.watch(profileP).valueOrNull;
    final roles = ref.watch(rolesP).valueOrNull ?? [];
    final kyc = s(prof?['kyc_status']);
    Widget tile(IconData i, String t, String route, {String? sub}) => KCard(pad: EdgeInsets.zero, child: ListTile(leading: Icon(i, color: p.primary), title: Text(t, style: TextStyle(color: p.text, fontWeight: FontWeight.w600)), subtitle: sub == null ? null : Text(sub, style: TextStyle(color: p.muted, fontSize: 12)), trailing: Icon(Icons.chevron_right, color: p.muted), onTap: () => context.push(route)));
    return ListView(padding: const EdgeInsets.all(16), children: [
      Text(L.t('settings'), style: TextStyle(color: p.text, fontSize: 28, fontWeight: FontWeight.w800)), const SizedBox(height: 14),
      KCard(child: Row(children: [
        KAvatar(url: prof?['avatar_url'] as String?, name: s(prof?['full_name']), radius: 34),
        const SizedBox(width: 14),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(s(prof?['full_name']), style: TextStyle(color: p.text, fontSize: 18, fontWeight: FontWeight.w800)), Text(s(prof?['email']), style: TextStyle(color: p.muted, fontSize: 12)),
          const SizedBox(height: 4), Text('KYC: ${kyc.isEmpty ? '—' : kyc} · niveau ${prof?['kyc_level'] ?? 0}', style: TextStyle(color: kyc == 'verifie' ? p.positive : p.muted, fontSize: 12, fontWeight: FontWeight.w700)),
        ])),
      ])),
      const SizedBox(height: 12),
      tile(Icons.badge_outlined, L.t('kyc'), '/kyc'), const SizedBox(height: 8),
      tile(Icons.person_outline, 'Mes informations', '/profile'), const SizedBox(height: 8),
      tile(Icons.shield_outlined, L.t('security'), '/security'), const SizedBox(height: 8),
      tile(Icons.palette_outlined, '${L.t('theme')} & ${L.t('language')}', '/appearance', sub: palettes[ref.watch(styleProvider)]!.label), const SizedBox(height: 8),
      tile(Icons.notifications_none, L.t('notifications'), '/notifications'), const SizedBox(height: 8),
      tile(Icons.groups_outlined, L.t('referral'), '/referral'), const SizedBox(height: 8),
      tile(Icons.support_agent, L.t('support'), '/support'), const SizedBox(height: 8),
      asyncBody(ref.watch(settingsP), (st) {
        final ch = (st['official_channels'] as Map?) ?? {};
        final links = ch.entries.where((e) => s(e.value).isNotEmpty).toList();
        if (links.isEmpty) return const SizedBox.shrink();
        return Wrap(spacing: 8, children: [for (final e in links) ActionChip(label: Text('${e.key}'), onPressed: () => openUrl('${e.value}'))]);
      }),
      const SizedBox(height: 12),
      KButton(L.t('logout'), secondary: true, icon: Icons.logout, onPressed: () async { await sb.auth.signOut(); }),
      const SizedBox(height: 10), const _EggLogo(),
    ]);
  }
}

// ================= APPARENCE (7 styles issus des 6 designs) =================
class AppearanceScreen extends ConsumerWidget {
  const AppearanceScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    final cur = ref.watch(styleProvider);
    final lang = ref.watch(langProvider);
    return KPage(title: '${L.t('theme')} & ${L.t('language')}', scroll: true, body: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      GridView.count(crossAxisCount: 2, shrinkWrap: true, physics: const NeverScrollableScrollPhysics(), mainAxisSpacing: 12, crossAxisSpacing: 12, childAspectRatio: 1.25, children: [
        for (final e in palettes.entries) InkWell(borderRadius: BorderRadius.circular(22), onTap: () => ref.read(styleProvider.notifier).set(e.key), child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: e.value.bg, borderRadius: BorderRadius.circular(22), border: Border.all(color: cur == e.key ? p.primary : Colors.transparent, width: 3)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: Container(decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), gradient: LinearGradient(colors: e.value.card)), child: Align(alignment: Alignment.bottomRight, child: Padding(padding: const EdgeInsets.all(6), child: CircleAvatar(radius: 8, backgroundColor: e.value.primary))))),
            const SizedBox(height: 8), Text(e.value.label, style: TextStyle(color: e.value.text, fontWeight: FontWeight.w700, fontSize: 13)),
          ]),
        )),
      ]),
      const Section('Langue'),
      Chips(const ['fr', 'ht', 'en'], lang, (v) => ref.read(langProvider.notifier).set(v), labelOf: (v) => {'fr': 'Français', 'ht': 'Kreyòl', 'en': 'English'}[v]!),
    ]));
  }
}

// ================= SÉCURITÉ =================
class SecurityScreen extends ConsumerStatefulWidget {
  const SecurityScreen({super.key});
  @override
  ConsumerState<SecurityScreen> createState() => _SecState();
}
class _SecState extends ConsumerState<SecurityScreen> {
  final pass = TextEditingController();
  @override
  Widget build(BuildContext context) {
    final p = ref.watch(paletteProvider);
    final prefs = ref.watch(prefsProvider);
    final bio = prefs.getBool('biometric') ?? false;
    return KPage(title: L.t('security'), scroll: true, body: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (!kIsWeb) KCard(child: SwitchListTile(contentPadding: EdgeInsets.zero, title: Text('Verrouillage biométrique', style: TextStyle(color: p.text)), subtitle: Text('Déverrouille l\'application sur cet appareil. Ce n\'est pas une preuve d\'identité.', style: TextStyle(color: p.muted, fontSize: 12)), value: bio,
        onChanged: (v) async {
          if (v) {
            try { final ok = await LocalAuthentication().authenticate(localizedReason: 'Activer le verrouillage'); if (!ok) return; } catch (e) { if (context.mounted) context.toast('Biométrie indisponible sur cet appareil'); return; }
          }
          await prefs.setBool('biometric', v);
          setState(() {});
        })),
      const SizedBox(height: 12),
      KCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Changer le mot de passe', style: TextStyle(color: p.text, fontWeight: FontWeight.w700)), const SizedBox(height: 10),
        KField(pass, 'Nouveau mot de passe (8+)', obscure: true, icon: Icons.lock_outline),
        KButton('Mettre à jour', onPressed: () async { if (pass.text.length < 8) { context.toast('8 caractères minimum'); return; } await guard(context, () async { await sb.auth.updateUser(UserAttributes(password: pass.text)); await rpc('log_security_event', {'p_event': 'password_changed'}); pass.clear(); }, ok: 'Mot de passe mis à jour'); }),
      ])),
      const SizedBox(height: 12),
      KButton('Déconnecter tous mes appareils', secondary: true, icon: Icons.devices_other, onPressed: () async { await sb.auth.signOut(scope: SignOutScope.global); }),
      const Section('Activité de sécurité'),
      FutureBuilder<Rows>(future: sb.from('security_events').select().order('created_at', ascending: false).limit(15), builder: (c, snap) {
        final rows = snap.data ?? [];
        if (rows.isEmpty) return Text(L.t('empty'), style: TextStyle(color: p.muted));
        return Column(children: [for (final r in rows) ListTile(dense: true, contentPadding: EdgeInsets.zero, leading: Icon(Icons.history, color: p.muted), title: Text(s(r['event']), style: TextStyle(color: p.text)), subtitle: Text(shortDate(r['created_at']), style: TextStyle(color: p.muted, fontSize: 12)))]);
      }),
    ]));
  }
}

// ================= PROFIL =================
class ProfileEditScreen extends ConsumerStatefulWidget {
  const ProfileEditScreen({super.key});
  @override
  ConsumerState<ProfileEditScreen> createState() => _ProfEditState();
}
class _ProfEditState extends ConsumerState<ProfileEditScreen> {
  final name = TextEditingController(), phone = TextEditingController(), addr = TextEditingController(), user = TextEditingController();
  Map<String, dynamic>? uInfo;
  Timer? uDeb;
  @override
  void dispose() { uDeb?.cancel(); super.dispose(); }
  void checkUser(String v) {
    uDeb?.cancel();
    final nm = v.trim().toLowerCase();
    if (nm.isEmpty) { setState(() => uInfo = null); return; }
    uDeb = Timer(const Duration(milliseconds: 350), () async {
      try {
        final r = Map<String, dynamic>.from(await rpc('username_check', {'p_name': nm}) as Map);
        if (mounted && user.text.trim().toLowerCase() == nm) setState(() => uInfo = r);
      } catch (_) {}
    });
  }
  String cur = 'HTG';
  bool loaded = false;
  Future<void> _pickAvatar() async {
    final x = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 80, maxWidth: 800);
    if (x == null || !mounted) return;
    await guard(context, () async {
      final path = '${uid!}/avatar_${DateTime.now().millisecondsSinceEpoch}.jpg';
      await sb.storage.from('avatars').uploadBinary(path, await x.readAsBytes(), fileOptions: const FileOptions(contentType: 'image/jpeg'));
      final url = sb.storage.from('avatars').getPublicUrl(path);
      await sb.from('profiles').update({'avatar_url': url}).eq('id', uid!);
      ref.invalidate(profileP);
    }, ok: 'Photo de profil mise à jour');
  }
  @override
  Widget build(BuildContext context) {
    final p = ref.watch(paletteProvider);
    return KPage(title: 'Mes informations', scroll: true, body: asyncBody(ref.watch(profileP), (pr) {
      if (!loaded) { name.text = s(pr['full_name']); phone.text = s(pr['phone']); addr.text = s(pr['address']); user.text = s(pr['username']); cur = s(pr['primary_currency']); loaded = true; }
      return Column(children: [
        Center(child: Stack(children: [
          KAvatar(url: pr['avatar_url'] as String?, name: s(pr['full_name']), radius: 54),
          Positioned(right: 0, bottom: 0, child: InkWell(onTap: _pickAvatar, child: CircleAvatar(radius: 18, backgroundColor: p.primary, child: Icon(Icons.photo_camera, color: p.onPrimary, size: 18)))),
        ])),
        const SizedBox(height: 18),
        KField(name, L.t('name'), icon: Icons.person_outline), KField(user, 'Nom d\'utilisateur unique (facultatif)', icon: Icons.alternate_email, onChanged: checkUser),
        if (uInfo != null) Align(alignment: Alignment.centerLeft, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(uInfo!['valid'] == false ? '3 à 20 caractères: lettres minuscules, chiffres, _ et . uniquement' : (uInfo!['available'] == true ? (uInfo!['mine'] == true ? 'C\'est votre nom actuel' : 'Nom disponible ✓') : 'Ce nom est déjà pris. Suggestions:'), style: TextStyle(color: uInfo!['available'] == true ? p.positive : p.negative, fontSize: 12)),
          if (uInfo!['available'] != true && uInfo!['valid'] != false) Wrap(spacing: 6, children: [for (final sg in (uInfo!['suggestions'] as List)) ActionChip(label: Text('$sg'), onPressed: () { setState(() => user.text = '$sg'); checkUser('$sg'); })]),
        ])),
        KField(phone, L.t('phone'), type: TextInputType.phone, icon: Icons.phone_outlined), KField(addr, 'Adresse', icon: Icons.home_outlined),
        Align(alignment: Alignment.centerLeft, child: Chips(const ['HTG', 'USD'], cur, (v) => setState(() => cur = v))), const SizedBox(height: 12),
        KButton('Enregistrer', onPressed: () => guard(context, () async {
          await rpc('set_my_username', {'p_name': user.text.trim()});
          await sb.from('profiles').update({'full_name': name.text.trim(), 'phone': phone.text.trim().isEmpty ? null : phone.text.trim(), 'address': addr.text.trim(), 'primary_currency': cur}).eq('id', uid!);
          ref.read(currencyProvider.notifier).state = cur; ref.invalidate(profileP);
        }, ok: 'Profil enregistré')),
        const SizedBox(height: 10), Text('Le niveau de vérification et le statut du compte ne sont pas modifiables ici.', style: TextStyle(color: p.muted, fontSize: 12)),
      ]);
    }));
  }
}

// ================= KYC =================
class KycScreen extends ConsumerStatefulWidget {
  const KycScreen({super.key});
  @override
  ConsumerState<KycScreen> createState() => _KycState();
}
class _KycState extends ConsumerState<KycScreen> {
  String docType = 'carte_identite';
  final name = TextEditingController(), addr = TextEditingController(), birth = TextEditingController();
  final Map<String, XFile> files = {};
  bool busy = false;
  Future<void> pick(String kind) async {
    final x = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 80, maxWidth: 1800);
    if (x != null) setState(() => files[kind] = x);
  }
  Future<void> submit() async {
    if (!files.containsKey('id_front') || !files.containsKey('selfie')) { context.toast('Ajoutez au moins le recto de la pièce et un selfie.'); return; }
    if (docType != 'passeport' && !files.containsKey('id_back')) { context.toast('Ajoutez aussi le verso de la pièce.'); return; }
    setState(() => busy = true);
    await guard(context, () async {
      final paths = <String, String>{};
      for (final e in files.entries) {
        final path = '${uid!}/${e.key}_${DateTime.now().millisecondsSinceEpoch}.jpg';
        await sb.storage.from('kyc').uploadBinary(path, await e.value.readAsBytes(), fileOptions: const FileOptions(contentType: 'image/jpeg'));
        paths[e.key] = path;
      }
      await rpc('submit_kyc', {'p_doc_type': docType, 'p_docs': paths, 'p_full_name': name.text.trim(), 'p_birth_date': birth.text.trim().isEmpty ? null : birth.text.trim(), 'p_address': addr.text.trim(), 'p_country': 'HT'});
      ref.invalidate(profileP); ref.invalidate(kycP); files.clear();
    }, ok: 'Documents envoyés. Vérification en cours.');
    if (mounted) setState(() => busy = false);
  }
  @override
  Widget build(BuildContext context) {
    final p = ref.watch(paletteProvider);
    final st = ref.watch(settingsP).valueOrNull;
    final prof = ref.watch(profileP).valueOrNull;
    Widget slot(String k, String label) => Expanded(child: Padding(padding: const EdgeInsets.all(4), child: KCard(onTap: () => pick(k), child: Column(children: [Icon(files.containsKey(k) ? Icons.check_circle : Icons.add_a_photo_outlined, color: files.containsKey(k) ? p.positive : p.primary), const SizedBox(height: 4), Text(label, textAlign: TextAlign.center, style: TextStyle(color: p.text, fontSize: 11))]))));
    return KPage(title: L.t('kyc'), scroll: true, body: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      KCard(child: Row(children: [Icon(Icons.verified_user_outlined, color: p.primary), const SizedBox(width: 10), Expanded(child: Text('Statut: ${prof?['kyc_status'] ?? '—'} · niveau ${prof?['kyc_level'] ?? 0}. Vos documents sont stockés dans un espace privé et examinés par l\'équipe.', style: TextStyle(color: p.text, fontSize: 13)))])),
      const SizedBox(height: 12),
      Chips(const ['carte_identite', 'passeport', 'permis'], docType, (v) => setState(() => docType = v), labelOf: (v) => {'carte_identite': 'Carte d\'identité', 'passeport': 'Passeport', 'permis': 'Permis'}[v]!),
      const SizedBox(height: 12),
      KField(name, 'Nom complet sur la pièce', icon: Icons.badge_outlined), KField(birth, 'Date de naissance (AAAA-MM-JJ)', icon: Icons.cake_outlined), KField(addr, 'Adresse', icon: Icons.home_outlined),
      Row(children: [slot('id_front', docType == 'passeport' ? 'Passeport (page photo)' : 'Pièce (recto) *'), if (docType != 'passeport') slot('id_back', 'Pièce (verso) *'), slot('selfie', 'Selfie *'), slot('address_proof', 'Justificatif')]),
      Padding(padding: const EdgeInsets.only(top: 6), child: Text(docType == 'passeport' ? 'Passeport: une seule photo suffit (la page avec votre photo et vos informations).' : 'Carte d\'identité et permis: le recto ET le verso sont obligatoires (le verso contient des informations de vérification).', style: TextStyle(color: p.muted, fontSize: 12))),
      const SizedBox(height: 12), KButton('Envoyer pour vérification', loading: busy, onPressed: submit),
      const Section('Historique'),
      asyncBody(ref.watch(kycP), (rows) => rows.isEmpty ? Text(L.t('empty'), style: TextStyle(color: p.muted)) : Column(children: [for (final r in rows) Padding(padding: const EdgeInsets.only(bottom: 10), child: KCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${kycDocLabel(s(r['doc_type']))} · ${kycStatusLabel(s(r['status']))}', style: TextStyle(color: p.text, fontWeight: FontWeight.w700)),
        Text('Envoyé le ${shortDate(r['submitted_at'])}', style: TextStyle(color: p.muted, fontSize: 12)),
        const SizedBox(height: 6), KycThumbs(s(r['id'])), KycNotes(s(r['id'])),
      ])))])),
    ]));
  }
}

// ================= NOTIFICATIONS =================
class NotificationsScreen extends ConsumerWidget {
  const NotificationsScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    return KPage(
      title: L.t('notifications'),
      actions: [IconButton(tooltip: 'Tout effacer', icon: const Icon(Icons.delete_sweep_outlined), onPressed: () async { await rpc('clear_my_notifications'); ref.invalidate(notifsP); }), TextButton(onPressed: () async { await rpc('mark_notifications_read'); ref.invalidate(notifsP); }, child: Text('Tout lire', style: TextStyle(color: p.primary)))],
      body: asyncBody(ref.watch(notifsP), (rows) => rows.isEmpty ? Center(child: Text(L.t('empty'), style: TextStyle(color: p.muted))) : ListView(padding: const EdgeInsets.all(16), children: [
        for (final n_ in rows) Padding(padding: const EdgeInsets.only(bottom: 8), child: KCard(color: n_['read'] == true ? p.surface : p.surface2, child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(Icons.notifications, color: n_['read'] == true ? p.muted : p.primary, size: 20), const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(s(n_['title']), style: TextStyle(color: p.text, fontWeight: FontWeight.w700)), if (s(n_['body']).isNotEmpty) Text(s(n_['body']), style: TextStyle(color: p.muted, fontSize: 13)), Text(shortDate(n_['created_at']), style: TextStyle(color: p.muted, fontSize: 11))])),
        ]))),
      ])),
    );
  }
}

// ================= SUPPORT =================
class SupportScreen extends ConsumerWidget {
  const SupportScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    final hours = ref.watch(settingsP).valueOrNull?['support_hours'];
    return KPage(
      title: L.t('support'),
      actions: [IconButton(icon: const Icon(Icons.add), onPressed: () async {
        final subj = TextEditingController(), body = TextEditingController();
        await showDialog(context: context, builder: (ctx) => AlertDialog(title: const Text('Nouveau ticket'), content: Column(mainAxisSize: MainAxisSize.min, children: [TextField(controller: subj, decoration: const InputDecoration(labelText: 'Sujet')), TextField(controller: body, minLines: 3, maxLines: 6, decoration: const InputDecoration(labelText: 'Décrivez votre problème'))]),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')), FilledButton(onPressed: () async { Navigator.pop(ctx); await guard(context, () async { await rpc('create_ticket', {'p_subject': subj.text.trim(), 'p_category': 'general', 'p_body': body.text.trim()}); ref.invalidate(ticketsP); }, ok: 'Ticket créé'); }, child: const Text('Envoyer'))]));
      })],
      body: asyncBody(ref.watch(ticketsP), (rows) => ListView(padding: const EdgeInsets.all(16), children: [
        Text('${hours ?? ''}', style: TextStyle(color: p.muted, fontSize: 12)), const SizedBox(height: 10),
        if (rows.isEmpty) Padding(padding: const EdgeInsets.all(24), child: Text(L.t('empty'), textAlign: TextAlign.center, style: TextStyle(color: p.muted))),
        for (final t in rows) Padding(padding: const EdgeInsets.only(bottom: 8), child: KCard(onTap: () => context.push('/ticket/${t['id']}'), child: Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(s(t['subject']), style: TextStyle(color: p.text, fontWeight: FontWeight.w700)), Text('${t['status']} · ${shortDate(t['updated_at'])}', style: TextStyle(color: p.muted, fontSize: 12))])), Icon(Icons.chevron_right, color: p.muted),
        ]))),
      ])),
    );
  }
}

final _msgsP = FutureProvider.autoDispose.family<Rows, String>((ref, id) async => await sb.from('support_messages').select().eq('ticket_id', id).order('created_at'));

class TicketScreen extends ConsumerStatefulWidget {
  final String id;
  const TicketScreen({super.key, required this.id});
  @override
  ConsumerState<TicketScreen> createState() => _TicketState();
}
class _TicketState extends ConsumerState<TicketScreen> {
  final msg = TextEditingController();
  Future<void> send({String? attach}) async {
    if (msg.text.trim().isEmpty && attach == null) return;
    await guard(context, () async { await rpc('add_ticket_message', {'p_ticket': widget.id, 'p_body': msg.text.trim(), 'p_attachment': attach}); msg.clear(); ref.invalidate(_msgsP(widget.id)); });
  }
  Future<void> attach() async {
    final x = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 80);
    if (x == null || !mounted) return;
    await guard(context, () async {
      final path = '${uid!}/${DateTime.now().millisecondsSinceEpoch}.jpg';
      await sb.storage.from('support').uploadBinary(path, await x.readAsBytes(), fileOptions: const FileOptions(contentType: 'image/jpeg'));
      await send(attach: path);
    });
  }
  @override
  Widget build(BuildContext context) {
    final p = ref.watch(paletteProvider);
    return KPage(title: 'Ticket', body: Column(children: [
      Expanded(child: asyncBody(ref.watch(_msgsP(widget.id)), (rows) => ListView(padding: const EdgeInsets.all(16), children: [
        for (final m in rows) Align(alignment: m['is_staff'] == true ? Alignment.centerLeft : Alignment.centerRight, child: Container(
          margin: const EdgeInsets.only(bottom: 8), padding: const EdgeInsets.all(12), constraints: const BoxConstraints(maxWidth: 320),
          decoration: BoxDecoration(color: m['is_staff'] == true ? p.surface : p.primary, borderRadius: BorderRadius.circular(16)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (s(m['body']).isNotEmpty) Text(s(m['body']), style: TextStyle(color: m['is_staff'] == true ? p.text : p.onPrimary)),
            if (s(m['attachment_path']).isNotEmpty) Text('📎 pièce jointe (privée)', style: TextStyle(color: m['is_staff'] == true ? p.muted : p.onPrimary, fontSize: 12)),
            Text(shortDate(m['created_at']), style: TextStyle(color: (m['is_staff'] == true ? p.muted : p.onPrimary).withAlpha(170), fontSize: 10)),
          ]),
        )),
      ]))),
      Padding(padding: const EdgeInsets.all(12), child: Row(children: [
        IconButton(onPressed: attach, icon: Icon(Icons.attach_file, color: p.muted)),
        Expanded(child: KField(msg, 'Votre message')), IconButton(onPressed: () => send(), icon: Icon(Icons.send, color: p.primary)),
      ])),
    ]));
  }
}

// Le logo en bas du profil: 10 touches rapprochées ouvrent l'accès sécurisé (panneau d'administration)
class _EggLogo extends ConsumerStatefulWidget {
  const _EggLogo();
  @override
  ConsumerState<_EggLogo> createState() => _EggState();
}
class _EggState extends ConsumerState<_EggLogo> {
  int taps = 0;
  DateTime last = DateTime.fromMillisecondsSinceEpoch(0);
  @override
  Widget build(BuildContext context) {
    final p = ref.watch(paletteProvider);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        final now = DateTime.now();
        taps = now.difference(last).inMilliseconds > 2500 ? 1 : taps + 1;
        last = now;
        if (taps >= 10) { taps = 0; context.push('/admin'); }
      },
      child: Column(children: [const KLogo(height: 40), const SizedBox(height: 6), Text('Powered by FIBRAXA · ${L.t('tagline')}', style: TextStyle(color: p.muted, fontSize: 11))]),
    );
  }
}
