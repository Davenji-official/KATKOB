import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show OtpType;
import '../../core/api.dart';
import '../../core/providers.dart';
import '../../core/router.dart' show routerProvider;
import '../../shared/ambient_music.dart' show sessionGet, sessionSet, sessionRemove;
import '../../shared/ui.dart';

// =====================================================================================================
//  PRISE DE CONTRÔLE D'UN COMPTE (administrateur)
//  L'administrateur se connecte « comme le client »: toutes ses actions sont de vraies opérations du client.
//  Garde-fous: justification obligatoire et journal d'audit, refus pour les comptes administrateurs,
//  durée limitée à 30 minutes, bannière rouge toujours visible avec le bouton « Quitter ».
//  L'état (session administrateur mise de côté) est gardé dans la mémoire de session du navigateur.
// =====================================================================================================

final impersonationProvider = StateProvider<Map<String, dynamic>?>((ref) {
  final raw = sessionGet('imp_state');
  if (raw == null) return null;
  try { return Map<String, dynamic>.from(jsonDecode(raw) as Map); } catch (_) { return null; }
});

Future<void> startImpersonation(BuildContext context, WidgetRef ref, String userId, String name) async {
  final reason = await promptDialog(context, 'Justification de la prise de contrôle (obligatoire, enregistrée dans le journal)');
  if (reason == null || reason.trim().isEmpty || !context.mounted) return;
  final ok = await confirmDialog(context, 'Prendre le contrôle de ce compte ?',
      'Vous allez agir exactement comme $name : paiements, retraits, envois... sont de vraies opérations de ce client. L\'accès dure 30 minutes au maximum, une bannière rouge reste affichée, et tout est enregistré dans le journal.');
  if (!ok || !context.mounted) return;
  await guard(context, () async {
    final sess = sb.auth.currentSession;
    if (sess == null) throw Exception('Session administrateur introuvable');
    final r = await callFn('admin-impersonate', {'user_id': userId, 'reason': reason.trim()});
    if (r['ok'] != true) throw Exception(s(r['message']));
    final st = <String, dynamic>{
      'admin_refresh': sess.refreshToken,
      'imp_id': r['imp_id'],
      'user_id': userId,
      'name': name,
      'ends_at': DateTime.now().add(Duration(minutes: n(r['minutes']).toInt())).toIso8601String(),
    };
    sessionSet('imp_state', jsonEncode(st));
    await sb.auth.verifyOTP(tokenHash: s(r['token_hash']), type: OtpType.magiclink);
    ref.read(impersonationProvider.notifier).state = st;
    refreshAll(ref);
    ref.read(routerProvider).go('/');
  }, ok: 'Vous contrôlez maintenant le compte de $name');
}

Future<void> stopImpersonation(WidgetRef ref, {String? message}) async {
  final st = ref.read(impersonationProvider);
  if (st == null) return;
  var restored = true;
  try {
    await sb.auth.setSession(s(st['admin_refresh']));
  } catch (_) {
    restored = false;
    try { await sb.auth.signOut(); } catch (_) {}
  }
  if (restored) { try { await rpc('admin_impersonation_end', {'p_id': st['imp_id']}); } catch (_) {} }
  sessionRemove('imp_state');
  ref.read(impersonationProvider.notifier).state = null;
  refreshAll(ref);
  ref.read(routerProvider).go('/');
}

/// Entoure toute l'application: affiche la bannière rouge pendant une prise de contrôle.
/// Structure constante (le contenu garde toujours la même place) pour ne jamais perdre l'état de la navigation.
class ImpersonationFrame extends ConsumerStatefulWidget {
  final Widget child;
  const ImpersonationFrame({super.key, required this.child});
  @override
  ConsumerState<ImpersonationFrame> createState() => _ImpersonationFrameState();
}

class _ImpersonationFrameState extends ConsumerState<ImpersonationFrame> {
  Timer? _t;
  bool _stopping = false;

  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(seconds: 1), (_) async {
      final st = ref.read(impersonationProvider);
      if (st == null || !mounted) return;
      final end = DateTime.tryParse(s(st['ends_at']));
      if (end != null && DateTime.now().isAfter(end) && !_stopping) {
        _stopping = true;
        await stopImpersonation(ref);
        _stopping = false;
      } else {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final m = ref.watch(impersonationProvider);
    final active = m != null;
    final end = m == null ? null : DateTime.tryParse(s(m['ends_at']));
    final left = end == null ? Duration.zero : end.difference(DateTime.now());
    final mm = left.inMinutes.clamp(0, 99).toString().padLeft(2, '0');
    final ss = (left.inSeconds % 60).clamp(0, 59).toString().padLeft(2, '0');
    return Stack(fit: StackFit.expand, children: [
      Padding(
        padding: EdgeInsets.only(top: active ? 36.0 + MediaQuery.of(context).padding.top : 0.0),
        child: MediaQuery.removePadding(context: context, removeTop: active, child: widget.child),
      ),
      if (m != null) Positioned(top: 0, left: 0, right: 0, child: Material(
        color: const Color(0xFFB71C1C),
        child: SafeArea(bottom: false, child: SizedBox(height: 36, child: Row(children: [
          const SizedBox(width: 12),
          const Icon(Icons.admin_panel_settings, color: Colors.white, size: 18),
          const SizedBox(width: 8),
          Expanded(child: Text('Contrôle du compte de ${s(m['name'])} · $mm:$ss', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13))),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: Colors.white),
            onPressed: () => stopImpersonation(ref),
            child: const Text('QUITTER', style: TextStyle(fontWeight: FontWeight.w800)),
          ),
        ]))),
      )),
    ]);
  }
}
