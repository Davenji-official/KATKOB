import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show FileOptions;
import '../../core/api.dart';
import '../../core/providers.dart';
import '../../shared/ambient_music.dart';
import '../../shared/audio_picker.dart';
import '../../shared/seasonal_data.dart';
import '../../shared/seasonal_fx.dart';
import '../../shared/ui.dart';
import '../wallet/coupon_screen.dart' show couponServices, couponScope;

final _couponsP = FutureProvider.autoDispose<List>((ref) async => (await rpc('admin_list_coupons')) as List);

// ---------- Admin: ambiance de saison + codes promo ----------
class AdminPromos extends ConsumerWidget {
  const AdminPromos({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(paletteProvider);
    final raw = ref.watch(settingsP).valueOrNull?['seasonal_theme'];
    final cfg = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
    final mode = s(cfg['mode']).isEmpty ? 'off' : s(cfg['mode']);
    final cur = s(cfg['event']).isEmpty ? 'noel' : s(cfg['event']);
    final active = ref.watch(seasonalEventProvider);

    Future<void> saveTheme(String m, String ev) async {
      final why = await promptDialog(context, 'Justification');
      if (why == null || why.isEmpty || !context.mounted) return;
      await guard(context, () async {
        await rpc('admin_set_setting', {'p_key': 'seasonal_theme', 'p_value': {'mode': m, 'event': ev}, 'p_reason': why});
        ref.invalidate(settingsP);
      }, ok: 'Ambiance enregistrée');
    }

    Future<void> upsert(Map<String, dynamic> c, {bool? active, String? why}) async {
      final reason = why ?? await promptDialog(context, 'Justification');
      if (reason == null || reason.isEmpty || !context.mounted) return;
      await guard(context, () async {
        await rpc('admin_upsert_coupon', {
          'p_code': c['code'], 'p_description': c['description'], 'p_percent': c['percent'],
          'p_applies_to': c['applies_to'], 'p_valid_days': c['valid_days'], 'p_ends_at': c['ends_at'],
          'p_max_activations': c['max_activations'], 'p_per_user': c['per_user_limit'], 'p_active': active ?? c['active'], 'p_reason': reason,
        });
        ref.invalidate(_couponsP);
      }, ok: 'Code promo enregistré');
    }

    Future<void> create() async {
      final code = await promptDialog(context, 'Code (3 à 20 caractères: lettres, chiffres, - ou _)', hint: 'NOEL2026');
      if (code == null || code.isEmpty || !context.mounted) return;
      final pct = await promptDialog(context, 'Réduction en % sur les frais (1 à 100)', type: const TextInputType.numberWithOptions(decimal: true));
      final pv = num.tryParse((pct ?? '').replaceAll(',', '.'));
      if (pv == null || pv <= 0 || pv > 100 || !context.mounted) { if (context.mounted) context.toast('Pourcentage invalide'); return; }
      final svc = await promptDialog(context, 'Services concernés: « tous » ou liste séparée par des virgules (${couponServices.keys.join(', ')})', hint: 'tous');
      if (svc == null || !context.mounted) return;
      final list = svc.trim().isEmpty || svc.trim().toLowerCase() == 'tous' ? null : svc.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
      final days = await promptDialog(context, 'Durée de la réduction après activation (jours)', hint: '30', type: TextInputType.number);
      if (days == null || !context.mounted) return;
      final maxA = await promptDialog(context, 'Nombre maximum d\'activations (vide = illimité)', type: TextInputType.number);
      if (maxA == null || !context.mounted) return;
      final why = await promptDialog(context, 'Justification');
      if (why == null || why.isEmpty || !context.mounted) return;
      await upsert({
        'code': code, 'description': null, 'percent': pv, 'applies_to': list, 'valid_days': int.tryParse(days) ?? 30,
        'ends_at': null, 'max_activations': int.tryParse(maxA), 'per_user_limit': 1, 'active': true,
      }, why: why);
    }

    return ListView(padding: const EdgeInsets.all(16), children: [
      const Section('Ambiance de saison'),
      Text('Change les couleurs principales de l\'application et affiche un bandeau de fête sur l\'accueil. « Auto » suit le calendrier (Noël, Réveillon, Nouvel an, Saint-Valentin, Fête du drapeau, Halloween, Thanksgiving, Black Friday, puis les saisons).', style: TextStyle(color: p.muted, fontSize: 12)),
      const SizedBox(height: 8),
      Chips(const ['off', 'auto', 'manual'], mode, (v) => saveTheme(v, cur), labelOf: (v) => v == 'off' ? 'Désactivée' : v == 'auto' ? 'Automatique' : 'Manuelle'),
      if (mode == 'manual') ...[
        const SizedBox(height: 8),
        Chips([for (final e in seasonalEvents) e.id], cur, (v) => saveTheme('manual', v), labelOf: (v) => seasonalById(v)?.label ?? v),
      ],
      const SizedBox(height: 6),
      Text(active == null ? 'Ambiance active en ce moment: aucune.' : 'Ambiance active en ce moment: ${active.label}', style: TextStyle(color: p.text, fontWeight: FontWeight.w700)),
      const SizedBox(height: 6),
      Text('Effets: guirlandes lumineuses sur les bords, décor suspendu, particules animées, scènes dans les coins et un passage spécial toutes les 5 minutes (Père Noël et ses rennes, sorcière, cupidon, lapin de Pâques) ou des feux d\'artifice. Les boutons et cartes reçoivent un ornement (neige, citrouille, cœur...). Chaque client peut couper les animations avec l\'icône étincelle du bandeau.', style: TextStyle(color: p.muted, fontSize: 12)),
      const SizedBox(height: 6),
      KButton('Voir le passage spécial maintenant', secondary: true, icon: Icons.play_arrow, onPressed: () => ref.read(fxPreviewProvider.notifier).state++),
      const SizedBox(height: 16),
      const _MusicManager(),
      const SizedBox(height: 16),
      const Section('Codes promo'),
      Text('Le client saisit le code (« + » puis Code promo). Il obtient ensuite une réduction en % sur les FRAIS, pour les services choisis, pendant la durée indiquée. Touchez un code pour l\'activer ou le désactiver.', style: TextStyle(color: p.muted, fontSize: 12)),
      const SizedBox(height: 8),
      KButton('Nouveau code promo', icon: Icons.add, onPressed: create),
      asyncBody(ref.watch(_couponsP), (rows) => Column(children: [
        if (rows.isEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text('Aucun code promo.', style: TextStyle(color: p.muted))),
        for (final r in rows) Padding(padding: const EdgeInsets.only(top: 8), child: KCard(
          onTap: () async {
            final c = Map<String, dynamic>.from(r as Map);
            final on = c['active'] == true;
            if (!await confirmDialog(context, on ? 'Désactiver ${c['code']} ?' : 'Activer ${c['code']} ?', on ? 'Les clients ne pourront plus l\'utiliser (les réductions déjà activées restent valables).' : 'Le code redeviendra utilisable.') || !context.mounted) return;
            await upsert(c, active: !on);
          },
          child: Row(children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${r['code']}  ·  -${r['percent']} %  ·  ${r['active'] == true ? 'actif' : 'désactivé'}', style: TextStyle(color: r['active'] == true ? p.text : p.muted, fontWeight: FontWeight.w800)),
              Text('${couponScope(r['applies_to'])} · ${r['valid_days']} jours · ${r['activations']}${r['max_activations'] == null ? '' : '/${r['max_activations']}'} activations', style: TextStyle(color: p.muted, fontSize: 12)),
            ])),
            Icon(r['active'] == true ? Icons.toggle_on : Icons.toggle_off, color: r['active'] == true ? p.positive : p.muted, size: 32),
          ]),
        )),
      ])),
    ]);
  }
}


// ---------- Musiques d'ambiance: ajout depuis l'appareil, écoute, activation, volume, suppression ----------
class _MusicManager extends ConsumerStatefulWidget {
  const _MusicManager();
  @override
  ConsumerState<_MusicManager> createState() => _MusicManagerState();
}

class _MusicManagerState extends ConsumerState<_MusicManager> {
  String ev = 'noel';
  bool busy = false;
  String? playing;
  final AmbientAudio _prev = createAmbientAudio();
  late Future<Rows> _f = _load();

  Future<Rows> _load() => sb.from('ambiance_music').select().eq('event_id', ev).order('created_at');
  void reload() {
    ref.invalidate(activeMusicProvider);
    setState(() { _f = _load(); });
  }

  Future<void> saveMode(String v) async {
    final why = await promptDialog(context, 'Justification');
    if (why == null || why.isEmpty || !mounted) return;
    final raw = ref.read(settingsP).valueOrNull?['music_playback'];
    final cfg = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
    cfg[ev] = v;
    await guard(context, () async {
      await rpc('admin_set_setting', {'p_key': 'music_playback', 'p_value': cfg, 'p_reason': why});
      ref.invalidate(settingsP);
    }, ok: 'Mode de lecture enregistré');
  }

  @override
  void dispose() {
    _prev.stop();
    super.dispose();
  }

  Future<void> add() async {
    if (!audioPickerSupported) { context.toast('Ajout de musique: ouvrez le panneau d\'administration depuis le site web (navigateur)'); return; }
    final picked = await pickAudioFile();
    if (picked == null || !mounted) return;
    if (picked.bytes.length > 15 * 1024 * 1024) { context.toast('Fichier trop lourd (15 Mo maximum)'); return; }
    final title = await promptDialog(context, 'Titre de la musique', hint: picked.name);
    if (title == null || !mounted) return;
    final ext = picked.name.contains('.') ? picked.name.split('.').last.toLowerCase() : 'mp3';
    const mimes = {'mp3': 'audio/mpeg', 'm4a': 'audio/mp4', 'aac': 'audio/aac', 'ogg': 'audio/ogg', 'oga': 'audio/ogg', 'wav': 'audio/wav', 'webm': 'audio/webm'};
    final mime = picked.mime.startsWith('audio/') ? picked.mime : (mimes[ext] ?? 'audio/mpeg');
    final safe = picked.name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9._-]'), '_');
    final path = 'music/$ev/${DateTime.now().millisecondsSinceEpoch}_$safe';
    setState(() => busy = true);
    final ok = await guard(context, () async {
      await sb.storage.from('ambiance-audio').uploadBinary(path, picked.bytes, fileOptions: FileOptions(contentType: mime, upsert: false));
      await rpc('admin_add_music', {'p_event': ev, 'p_title': title.isEmpty ? picked.name : title, 'p_path': path, 'p_volume': 0.5});
    }, ok: 'Musique ajoutée');
    if (mounted) { setState(() => busy = false); if (ok) reload(); }
  }

  @override
  Widget build(BuildContext context) {
    final p = ref.watch(paletteProvider);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Section('Musique d\'ambiance'),
      Text('Ajoutez autant de fichiers audio que vous voulez (MP3, M4A, OGG, WAV; 15 Mo maximum chacun) pour une ambiance. Ils passent en continu pour tous les clients sur le site web pendant que l\'ambiance est active, avec des fondus doux entre les pistes. Chaque client reprend là où il s\'était arrêté, la musique se met en pause quand il quitte l\'application ou éteint l\'écran, et il peut la couper avec l\'icône note du bandeau. Le son démarre au premier toucher de l\'écran (règle des navigateurs).', style: TextStyle(color: p.muted, fontSize: 12)),
      const SizedBox(height: 8),
      Chips([for (final e in seasonalEvents) e.id], ev, (v) { _prev.stop(); setState(() { ev = v; playing = null; _f = _load(); }); }, labelOf: (v) => seasonalById(v)?.label ?? v),
      const SizedBox(height: 8),
      Text('Ordre de lecture des pistes actives de cette ambiance', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 13)),
      Chips(const ['order', 'random'], (ref.watch(settingsP).valueOrNull?['music_playback'] is Map && '${(ref.watch(settingsP).valueOrNull?['music_playback'] as Map)[ev]}' == 'random') ? 'random' : 'order', saveMode, labelOf: (v) => v == 'order' ? 'Dans l\'ordre d\'ajout' : 'Au hasard'),
      const SizedBox(height: 8),
      KButton('Ajouter une musique depuis mon appareil', icon: Icons.upload_file, loading: busy, onPressed: add),
      FutureBuilder<Rows>(future: _f, builder: (c, snap) {
        if (snap.connectionState != ConnectionState.done) return const Padding(padding: EdgeInsets.all(12), child: Center(child: CircularProgressIndicator()));
        final rows = snap.data ?? [];
        if (rows.isEmpty) return Padding(padding: const EdgeInsets.only(top: 8), child: Text('Aucune musique pour cette ambiance.', style: TextStyle(color: p.muted)));
        return Column(children: [
          for (final r in rows) Padding(padding: const EdgeInsets.only(top: 8), child: KCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${r['title']}', style: TextStyle(color: p.text, fontWeight: FontWeight.w800)),
            Text('${r['active'] == true ? 'Active' : 'Désactivée'} · volume ${(n(r['volume']) * 100).round()} %', style: TextStyle(color: r['active'] == true ? p.positive : p.muted, fontSize: 12)),
            Wrap(spacing: 2, children: [
              TextButton.icon(
                icon: Icon(playing == s(r['id']) ? Icons.stop : Icons.play_arrow, size: 18),
                label: Text(playing == s(r['id']) ? 'Arrêter' : 'Écouter'),
                onPressed: () {
                  if (playing == s(r['id'])) { _prev.stop(); setState(() => playing = null); }
                  else { _prev.play(musicUrl(s(r['storage_path'])), n(r['volume']).toDouble()); setState(() => playing = s(r['id'])); }
                },
              ),
              TextButton(
                child: Text(r['active'] == true ? 'Désactiver' : 'Activer'),
                onPressed: () async {
                  final ok = await guard(context, () async { await rpc('admin_set_music', {'p_id': r['id'], 'p_active': r['active'] != true, 'p_volume': null, 'p_title': null}); }, ok: 'Mis à jour');
                  if (ok && mounted) reload();
                },
              ),
              TextButton(
                child: const Text('Volume'),
                onPressed: () async {
                  final v = await promptDialog(context, 'Volume de 0 à 100', hint: '${(n(r['volume']) * 100).round()}', type: TextInputType.number);
                  final pv = num.tryParse(v ?? '');
                  if (pv == null || pv < 0 || pv > 100 || !mounted) return;
                  final ok = await guard(context, () async { await rpc('admin_set_music', {'p_id': r['id'], 'p_active': null, 'p_volume': pv / 100, 'p_title': null}); }, ok: 'Volume enregistré');
                  if (ok && mounted) reload();
                },
              ),
              TextButton(
                child: Text('Supprimer', style: TextStyle(color: p.negative)),
                onPressed: () async {
                  if (!await confirmDialog(context, 'Supprimer cette musique ?', 'Le fichier sera effacé définitivement.') || !mounted) return;
                  if (playing == s(r['id'])) { _prev.stop(); playing = null; }
                  final ok = await guard(context, () async {
                    final path = '${await rpc('admin_delete_music', {'p_id': r['id']})}';
                    if (path.isNotEmpty && path != 'null') { await sb.storage.from('ambiance-audio').remove([path]); }
                  }, ok: 'Musique supprimée');
                  if (ok && mounted) reload();
                },
              ),
            ]),
          ]))),
        ]);
      }),
    ]);
  }
}
