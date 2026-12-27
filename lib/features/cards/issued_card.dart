import 'dart:ui' show ImageFilter;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/providers.dart';
import 'card_flip.dart';
import 'package:flutter/services.dart';

/// Carte Visa émise par le partenaire: dessin sobre et neutre (le design KATKOB reste réservé au portefeuille interne).
/// Les informations sensibles (numéro complet, CVV, expiration) n'apparaissent que si [details] est fourni
/// (affichage temporaire commandé par l'utilisateur, jamais stocké).
class IssuedVisaCard extends ConsumerWidget {
  final String holder, last4, expiryMonth, expiryYear, status, currency;
  final num balance;
  final bool confirmed;
  final Map<String, dynamic>? details;
  final VoidCallback? onToggle;
  const IssuedVisaCard({
    super.key,
    required this.holder,
    required this.last4,
    required this.expiryMonth,
    required this.expiryYear,
    required this.status,
    required this.currency,
    required this.balance,
    required this.confirmed,
    this.details,
    this.onToggle,
  });

  String _group(String raw) => raw.replaceAll(RegExp(r'\s'), '').replaceAllMapped(RegExp(r'.{1,4}'), (m) => '${m[0]} ').trim();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final event = ref.watch(seasonalEventProvider);
    final shown = details != null;
    final active = status == 'active';
    final y = expiryYear.length > 2 ? expiryYear.substring(expiryYear.length - 2) : expiryYear;
    final exp = shown && (details!['expiry'] ?? '').toString().isNotEmpty
        ? details!['expiry'].toString()
        : (expiryMonth.isEmpty ? '••/••' : '${expiryMonth.padLeft(2, '0')}/$y');
    final number = shown ? _group((details!['number'] ?? '').toString()) : '•••• •••• •••• ${last4.isEmpty ? '••••' : last4}';
    const white = Colors.white;
    final front = Container(
      height: 222,
      clipBehavior: Clip.antiAlias,
      decoration: cardSkin(event),
      child: CustomPaint(painter: CardPattern(event), child: Padding(padding: const EdgeInsets.all(18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(width: 38, height: 28, decoration: BoxDecoration(borderRadius: BorderRadius.circular(6), gradient: const LinearGradient(colors: [Color(0xFFE6C77A), Color(0xFFB8924A)]))),
          const SizedBox(width: 8),
          const Icon(Icons.contactless, color: white, size: 22),
          const Spacer(),
          if (!active) Container(
            margin: const EdgeInsets.only(right: 6),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(color: const Color(0x33FFFFFF), borderRadius: BorderRadius.circular(10)),
            child: Text(status.toUpperCase(), style: const TextStyle(color: white, fontSize: 10, fontWeight: FontWeight.w700)),
          ),
          const _EmbossedLogo(),
          IconButton(
            tooltip: shown ? 'Masquer les informations' : 'Afficher les informations',
            visualDensity: VisualDensity.compact,
            onPressed: onToggle,
            icon: Icon(shown ? Icons.visibility_off_outlined : Icons.visibility_outlined, color: white),
          ),
        ]),
        const Spacer(),
        Row(children: [
          Expanded(child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: shown
              ? SelectableText(number, style: const TextStyle(color: white, fontSize: 22, letterSpacing: 2, fontWeight: FontWeight.w600))
              : Text(number, style: const TextStyle(color: white, fontSize: 22, letterSpacing: 2, fontWeight: FontWeight.w600)))),
          if (shown) IconButton(
            tooltip: 'Copier le numéro',
            visualDensity: VisualDensity.compact,
            onPressed: () => Clipboard.setData(ClipboardData(text: (details!['number'] ?? '').toString().replaceAll(' ', ''))),
            icon: const Icon(Icons.copy, color: white, size: 18),
          ),
        ]),
        const SizedBox(height: 8),
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(holder.isEmpty ? 'TITULAIRE' : holder, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: white, fontSize: 13, letterSpacing: 1, fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Row(children: [
              Text('EXP $exp', style: const TextStyle(color: Color(0xCCFFFFFF), fontSize: 12)),
              if (shown) ...[const SizedBox(width: 14), Text('CVV ${(details!['cvv'] ?? '').toString()}', style: const TextStyle(color: Color(0xCCFFFFFF), fontSize: 12, fontWeight: FontWeight.w700))],
            ]),
            const SizedBox(height: 4),
            Text('${confirmed ? 'Solde' : 'Solde non confirmé'}: ${balance.toStringAsFixed(2)} $currency', style: const TextStyle(color: Color(0xAAFFFFFF), fontSize: 11)),
          ])),
          const Text('VISA', style: TextStyle(color: white, fontSize: 30, fontStyle: FontStyle.italic, fontWeight: FontWeight.w900, letterSpacing: 1)),
        ]),
      ]))),
    );
    return FlipCard(front: front, back: CardBack(event: event, holder: holder, last4: last4, cvv: shown ? (details!['cvv'] ?? '').toString() : ''));
  }
}

/// Logo intégré à la carte: ombre en relief et halo bleu, sans fond.
class _EmbossedLogo extends StatelessWidget {
  const _EmbossedLogo();
  Widget _tint(Color color, double blur) => ImageFiltered(
      imageFilter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
      child: Image.asset('assets/images/logo_carte.png', height: 46, color: color, colorBlendMode: BlendMode.srcIn));
  @override
  Widget build(BuildContext context) => Stack(clipBehavior: Clip.none, children: [
        _tint(const Color(0x9900B4FF), 9),
        Transform.translate(offset: const Offset(-1, -1), child: _tint(const Color(0x99FFFFFF), .6)),
        Transform.translate(offset: const Offset(2, 3), child: _tint(const Color(0xCC000000), 2.5)),
        Image.asset('assets/images/logo_carte.png', height: 46, filterQuality: FilterQuality.high),
      ]);
}
