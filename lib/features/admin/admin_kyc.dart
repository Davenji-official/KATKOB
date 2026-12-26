import 'dart:typed_data';
import 'dart:ui' as ui;
import 'kyc_editor.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show FileOptions;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api.dart';
import '../../core/providers.dart';
import '../../shared/kyc_docs.dart';
import '../../shared/ui.dart';

final _kycListP = FutureProvider.autoDispose.family<Rows, String>((ref, status) async {
  final base = sb.from('user_kyc').select('*, profiles(full_name,email,phone)');
  return status == 'all'
      ? await base.order('submitted_at', ascending: false).limit(150)
      : await base.eq('status', status).order('submitted_at', ascending: false).limit(150);
});

/// Un dossier KYC avec ses pièces, son historique et les boutons de décision.
class KycCard extends ConsumerWidget {
  final Map<String, dynamic> k;
  final VoidCallback onChanged;
  const KycCard(this.k, {super.key, required this.onChanged});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    final prof = k['profiles'] is Map ? Map<String, dynamic>.from(k['profiles'] as Map) : <String, dynamic>{};
    final id = s(k['id']);
    final st = s(k['status']);
    Future<void> decide(String d, int lvl) async {
      final note = await promptDialog(context, d == 'verifie' ? 'Note (facultative)' : 'Motif envoyé au client');
      if (note == null || !context.mounted) return;
      await guard(context, () async {
        await rpc('admin_review_kyc', {'p_kyc': id, 'p_decision': d, 'p_note': note, 'p_level': lvl});
        onChanged();
      }, ok: 'Décision enregistrée');
    }
    final col = st == 'verifie' ? p.positive : (st == 'refuse' ? p.negative : p.primary);
    return Padding(padding: const EdgeInsets.only(bottom: 10), child: KCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Expanded(child: Text('${s(prof['full_name']).isEmpty ? s(k['full_name']) : s(prof['full_name'])} · ${kycDocLabel(s(k['doc_type']))}', style: TextStyle(color: p.text, fontWeight: FontWeight.w800))),
        Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3), decoration: BoxDecoration(color: col.withOpacity(0.15), borderRadius: BorderRadius.circular(10)), child: Text(kycStatusLabel(st), style: TextStyle(color: col, fontSize: 11, fontWeight: FontWeight.w700))),
      ]),
      Text('${s(prof['email'])} ${s(prof['phone'])}', style: TextStyle(color: p.muted, fontSize: 12)),
      Text('Envoyé le ${shortDate(k['submitted_at'])}${k['decided_at'] == null ? '' : ' · décidé le ${shortDate(k['decided_at'])}'}', style: TextStyle(color: p.muted, fontSize: 12)),
      const SizedBox(height: 4),
      Text('Déclaré: ${s(k['full_name'])} · né(e) ${s(k['birth_date'])} · ${s(k['address'])} ${s(k['country'])}', style: TextStyle(color: p.text, fontSize: 12)),
      const SizedBox(height: 8),
      KycThumbs(id),
      KycNotes(id),
      const SizedBox(height: 6),
      Wrap(spacing: 4, children: [
        TextButton(onPressed: () => decide('verifie', 1), child: const Text('Approuver niveau 1')),
        TextButton(onPressed: () => decide('verifie', 2), child: const Text('Niveau 2')),
        TextButton(onPressed: () => decide('complement_requis', 0), child: const Text('Demander un complément')),
        TextButton(onPressed: () => decide('refuse', 0), child: Text('Refuser', style: TextStyle(color: p.negative))),
        TextButton.icon(icon: const Icon(Icons.crop_rotate, size: 18), label: const Text('Modifier une pièce'), onPressed: () async {
          await guard(context, () async {
            final docs = await sb.from('kyc_documents').select('kind,storage_path').eq('kyc_id', id);
            if (!context.mounted) return;
            final doc = await showDialog<Map<String, dynamic>>(context: context, builder: (ctx) => SimpleDialog(title: const Text('Quelle pièce ?'), children: [
              for (final d in docs) SimpleDialogOption(onPressed: () => Navigator.pop(ctx, d),
                child: Text({'id_front': 'Recto', 'id_back': 'Verso', 'selfie': 'Selfie', 'address_proof': 'Preuve d\'adresse'}[d['kind']] ?? 'Autre')),
            ]));
            if (doc == null) return;
            final bytes = await sb.storage.from('kyc').download('${doc['storage_path']}');
            final image = (await (await ui.instantiateImageCodec(bytes)).getNextFrame()).image;
            if (!context.mounted) return;
            final png = await Navigator.of(context).push<Uint8List>(MaterialPageRoute(builder: (_) => KycEditor(image)));
            if (png == null) return;
            final path = '${k['user_id']}/admin_${DateTime.now().millisecondsSinceEpoch}_${doc['kind']}.png';
            await sb.storage.from('kyc').uploadBinary(path, png, fileOptions: const FileOptions(contentType: 'image/png'));
            await rpc('admin_replace_kyc_doc', {'p_kyc': id, 'p_kind': doc['kind'], 'p_path': path});
            onChanged();
          });
        }),
        TextButton.icon(icon: const Icon(Icons.upload_file, size: 18), label: const Text('Remplacer une pièce'), onPressed: () async {
          final kind = await showDialog<String>(context: context, builder: (ctx) => SimpleDialog(title: const Text('Quelle pièce ?'), children: [
            for (final e in {'id_front': 'Recto', 'id_back': 'Verso', 'selfie': 'Selfie', 'address_proof': 'Preuve d\'adresse'}.entries)
              SimpleDialogOption(onPressed: () => Navigator.pop(ctx, e.key), child: Text(e.value)),
          ]));
          if (kind == null || !context.mounted) return;
          final x = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 85, maxWidth: 2000);
          if (x == null || !context.mounted) return;
          await guard(context, () async {
            final path = '${k['user_id']}/admin_${DateTime.now().millisecondsSinceEpoch}_$kind.jpg';
            await sb.storage.from('kyc').uploadBinary(path, await x.readAsBytes(), fileOptions: const FileOptions(contentType: 'image/jpeg'));
            await rpc('admin_replace_kyc_doc', {'p_kyc': id, 'p_kind': kind, 'p_path': path});
            onChanged();
          }, ok: 'Pièce remplacée');
        }),
        TextButton.icon(icon: Icon(Icons.delete_outline, color: p.negative, size: 18), label: const Text('Supprimer'), onPressed: () async {
          final why = await promptDialog(context, 'Suppression définitive. Motif :');
          if (why == null || why.isEmpty || !context.mounted) return;
          await guard(context, () async {
            final paths = List<String>.from(await rpc('admin_delete_kyc', {'p_kyc': id, 'p_reason': why}) as List);
            if (paths.isNotEmpty) await sb.storage.from('kyc').remove(paths);
            onChanged();
          }, ok: 'Dossier supprimé');
        }),
      ]),
    ])));
  }
}

/// Centre KYC: tous les dossiers, filtrés par statut et recherchables.
class AdminKycCenter extends ConsumerStatefulWidget {
  const AdminKycCenter({super.key});
  @override
  ConsumerState<AdminKycCenter> createState() => _KycCenterState();
}

class _KycCenterState extends ConsumerState<AdminKycCenter> {
  String status = 'en_cours';
  final search = TextEditingController();
  @override
  void dispose() { search.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    final p = ref.watch(paletteProvider);
    const labels = {'en_cours': 'En attente', 'complement_requis': 'Complément', 'verifie': 'Vérifiés', 'refuse': 'Refusés', 'all': 'Tous'};
    final q = search.text.trim().toLowerCase();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Section('Vérifications d\'identité (KYC)'),
      Chips(const ['en_cours', 'complement_requis', 'verifie', 'refuse', 'all'], status, (v) => setState(() => status = v), labelOf: (v) => labels[v]!),
      const SizedBox(height: 8),
      KField(search, 'Rechercher un nom ou un e-mail', icon: Icons.search, onChanged: (_) => setState(() {})),
      asyncBody(ref.watch(_kycListP(status)), (all) {
        final rows = all.where((r) {
          if (q.isEmpty) return true;
          final pr = r['profiles'] is Map ? r['profiles'] as Map : const {};
          return '${r['full_name']} ${pr['full_name']} ${pr['email']}'.toLowerCase().contains(q);
        }).toList();
        if (rows.isEmpty) return Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text('Aucun dossier ${labels[status]!.toLowerCase()}.', style: TextStyle(color: p.muted)));
        return Column(children: [for (final r in rows) KycCard(r, onChanged: () { ref.invalidate(_kycListP(status)); })]);
      }),
    ]);
  }
}

/// Dossiers KYC d'un utilisateur précis (utilisé dans sa fiche administrateur).
class AdminUserKyc extends ConsumerStatefulWidget {
  final String userId;
  const AdminUserKyc(this.userId, {super.key});
  @override
  ConsumerState<AdminUserKyc> createState() => _UserKycState();
}

class _UserKycState extends ConsumerState<AdminUserKyc> {
  late Future<Rows> f = _load();
  Future<Rows> _load() => sb.from('user_kyc').select('*, profiles(full_name,email,phone)').eq('user_id', widget.userId).order('submitted_at', ascending: false);
  @override
  Widget build(BuildContext context) {
    final p = ref.watch(paletteProvider);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Section('Vérification d\'identité (pièces et décisions)'),
      FutureBuilder<Rows>(future: f, builder: (c, snap) {
        if (snap.connectionState != ConnectionState.done) return const Padding(padding: EdgeInsets.all(8), child: CircularProgressIndicator());
        final rows = snap.data ?? [];
        if (rows.isEmpty) return Text('Aucun dossier KYC envoyé par cet utilisateur.', style: TextStyle(color: p.muted));
        return Column(children: [for (final r in rows) KycCard(r, onChanged: () => setState(() => f = _load()))]);
      }),
    ]);
  }
}
