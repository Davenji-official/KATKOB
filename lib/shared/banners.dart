import 'banner_media.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/api.dart';
import '../core/providers.dart';
import 'ui.dart';

/// Bannières gérées depuis le panneau d'administration (accueil et/ou connexion, web et/ou mobile).
class BannerStrip extends ConsumerStatefulWidget {
  final String placement;
  const BannerStrip({super.key, required this.placement});
  @override
  ConsumerState<BannerStrip> createState() => _BannerState();
}
class _BannerState extends ConsumerState<BannerStrip> {
  final hidden = <String>{};
  @override
  Widget build(BuildContext context) {
    final p = ref.watch(paletteProvider);
    final list = ((ref.watch(brandingP).valueOrNull?['banners'] as List?) ?? []).cast<Map>().where((b) {
      final pl = s(b['placement']), pf = s(b['platform']);
      return (pl == widget.placement || pl == 'all') && (pf == 'all' || pf == (kIsWeb ? 'web' : 'mobile')) && !hidden.contains(s(b['id']));
    }).toList();
    if (list.isEmpty) return const SizedBox.shrink();
    Color c(String st) => st == 'promo' ? p.accent : st == 'success' ? p.positive : st == 'warning' ? p.negative : p.primary;
    return Column(children: [
      for (final b in list) Container(
        width: double.infinity, margin: const EdgeInsets.only(bottom: 10), padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
        decoration: BoxDecoration(color: c(s(b['style'])).withAlpha(34), borderRadius: BorderRadius.circular(18), border: Border.all(color: c(s(b['style'])).withAlpha(110))),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            BannerMedia(s(b['id']), key: ValueKey(s(b['id']))),
            Text(s(b['title']), style: TextStyle(color: p.text, fontWeight: FontWeight.w800)),
            if (s(b['body']).isNotEmpty) Padding(padding: const EdgeInsets.only(top: 2), child: Text(s(b['body']), style: TextStyle(color: p.muted, fontSize: 12.5))),
            if (s(b['cta_label']).isNotEmpty && s(b['cta_url']).isNotEmpty) TextButton(style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(0, 30)), onPressed: () => openUrl(s(b['cta_url'])), child: Text(s(b['cta_label']), style: TextStyle(color: c(s(b['style'])), fontWeight: FontWeight.w700))),
          ])),
          IconButton(visualDensity: VisualDensity.compact, onPressed: () => setState(() => hidden.add(s(b['id']))), icon: Icon(Icons.close, size: 18, color: p.muted)),
        ]),
      ),
    ]);
  }
}
