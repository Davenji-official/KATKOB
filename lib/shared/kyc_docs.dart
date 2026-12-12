import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/api.dart';
import '../core/providers.dart';
import 'ui.dart';

const _kindLabels = {'id_front': 'Recto', 'id_back': 'Verso', 'selfie': 'Selfie', 'address_proof': 'Justificatif', 'other': 'Autre'};

String kycStatusLabel(String s) => const {
      'en_cours': 'En attente de vérification',
      'verifie': 'Vérifié',
      'refuse': 'Refusé',
      'complement_requis': 'Complément demandé',
      'restreint': 'Restreint',
    }[s] ?? s;

String kycDocLabel(String s) => const {'carte_identite': 'Carte d\'identité', 'passeport': 'Passeport', 'permis': 'Permis de conduire', 'autre': 'Autre pièce'}[s] ?? s;

/// Miniatures des pièces d'un dossier KYC (URL signées de 15 minutes, stockage privé). Toucher une miniature l'ouvre en grand.
class KycThumbs extends StatelessWidget {
  final String kycId;
  const KycThumbs(this.kycId, {super.key});
  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Rows>(
      future: sb.from('kyc_documents').select().eq('kyc_id', kycId),
      builder: (c, snap) {
        if (snap.connectionState != ConnectionState.done) return const Padding(padding: EdgeInsets.all(8), child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)));
        final docs = snap.data ?? [];
        if (docs.isEmpty) return const Text('Aucun document rattaché à ce dossier.', style: TextStyle(fontSize: 12));
        return Wrap(spacing: 8, runSpacing: 8, children: [for (final d in docs) _KycThumb(path: s(d['storage_path']), kind: s(d['kind']))]);
      },
    );
  }
}

class _KycThumb extends ConsumerStatefulWidget {
  final String path, kind;
  const _KycThumb({required this.path, required this.kind});
  @override
  ConsumerState<_KycThumb> createState() => _KycThumbState();
}

class _KycThumbState extends ConsumerState<_KycThumb> {
  late final Future<String> url = sb.storage.from('kyc').createSignedUrl(widget.path, 900);
  @override
  Widget build(BuildContext context) {
    final p = ref.watch(paletteProvider);
    return FutureBuilder<String>(
      future: url,
      builder: (c, snap) {
        final u = snap.data;
        return InkWell(
          onTap: u == null ? null : () => openUrl(u),
          child: Column(children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Container(
                width: 92, height: 92, color: p.surface2,
                child: u == null
                    ? Center(child: snap.hasError ? Icon(Icons.error_outline, color: p.negative) : const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)))
                    : Image.network(u, fit: BoxFit.cover, errorBuilder: (_, __, ___) => Center(child: Icon(Icons.open_in_new, color: p.muted))),
              ),
            ),
            const SizedBox(height: 2),
            Text(_kindLabels[widget.kind] ?? widget.kind, style: TextStyle(color: p.muted, fontSize: 11)),
          ]),
        );
      },
    );
  }
}

/// Décisions de l'équipe (statut et motif) pour un dossier.
class KycNotes extends ConsumerWidget {
  final String kycId;
  const KycNotes(this.kycId, {super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    return FutureBuilder<Rows>(
      future: sb.from('kyc_reviews').select().eq('kyc_id', kycId),
      builder: (c, snap) {
        final rows = snap.data ?? [];
        if (rows.isEmpty) return const SizedBox.shrink();
        return Padding(padding: const EdgeInsets.only(top: 6), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final r in rows) Text('Décision: ${kycStatusLabel(s(r['decision']))}${s(r['note']).isEmpty ? '' : ' - ${r['note']}'}', style: TextStyle(color: p.muted, fontSize: 12)),
        ]));
      },
    );
  }
}
