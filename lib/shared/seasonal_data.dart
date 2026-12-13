import 'package:flutter/material.dart';
import '../core/theme.dart';

/// Ambiance de saison: teinte des couleurs principales + bandeau d'accueil.
/// Mode (réglé dans Admin > Promos & ambiance): off | auto (selon la date) | manual (événement choisi).
class SeasonalEvent {
  final String id, label, emoji, greeting;
  final Color primary, onPrimary, accent;
  const SeasonalEvent(this.id, this.label, this.emoji, this.greeting, this.primary, this.onPrimary, this.accent);
}

const seasonalEvents = <SeasonalEvent>[
  SeasonalEvent('noel', 'Noël', '🎄', 'Joyeux Noël ! Que cette fête soit pleine de joie.', Color(0xFFE53935), Color(0xFFFFFFFF), Color(0xFF2E7D32)),
  SeasonalEvent('reveillon', 'Réveillon', '🥂', 'Bon réveillon et excellente fin d\'année !', Color(0xFFFFB300), Color(0xFF1B1405), Color(0xFF5E35B1)),
  SeasonalEvent('nouvel_an', 'Nouvel an', '🎆', 'Bonne et heureuse année !', Color(0xFF7C4DFF), Color(0xFFFFFFFF), Color(0xFFFFB300)),
  SeasonalEvent('saint_valentin', 'Saint-Valentin', '💝', 'Joyeuse Saint-Valentin !', Color(0xFFE91E63), Color(0xFFFFFFFF), Color(0xFFAD1457)),
  SeasonalEvent('drapeau', 'Fête du drapeau', '🇭🇹', 'Bonne fête du drapeau ! Vive Haïti !', Color(0xFF1E56D9), Color(0xFFFFFFFF), Color(0xFFD21034)),
  SeasonalEvent('halloween', 'Halloween', '🎃', 'Joyeux Halloween !', Color(0xFFFF6F00), Color(0xFF1B1405), Color(0xFF6A1B9A)),
  SeasonalEvent('thanksgiving', 'Thanksgiving', '🦃', 'Joyeux Thanksgiving !', Color(0xFFC2661F), Color(0xFFFFFFFF), Color(0xFFB26A00)),
  SeasonalEvent('black_friday', 'Black Friday', '🏷️', 'Black Friday : profitez des offres KATKOB !', Color(0xFFFF6D00), Color(0xFF1B1405), Color(0xFF616161)),
  SeasonalEvent('paques', 'Pâques', '', 'Joyeuses Pâques !', Color(0xFF8E24AA), Color(0xFFFFFFFF), Color(0xFFFFB300)),
  SeasonalEvent('printemps', 'Printemps', '🌸', 'Bon printemps !', Color(0xFF43A047), Color(0xFFFFFFFF), Color(0xFFF06292)),
  SeasonalEvent('ete', 'Été', '☀️', 'Bel été avec KATKOB !', Color(0xFFFFB300), Color(0xFF1B1405), Color(0xFF00ACC1)),
  SeasonalEvent('automne', 'Automne', '🍂', 'Bel automne !', Color(0xFFEF6C00), Color(0xFFFFFFFF), Color(0xFF8D6E63)),
  SeasonalEvent('tempete', 'Tempête / alerte météo', '', 'Alerte météo : restez prudents et à l\'abri.', Color(0xFF546E7A), Color(0xFFFFFFFF), Color(0xFFFFC107)),
  SeasonalEvent('catastrophe', 'Catastrophe / solidarité', '', 'Solidarité et recueillement. Nos pensées accompagnent les victimes.', Color(0xFF455A64), Color(0xFFFFFFFF), Color(0xFFB0BEC5)),
  SeasonalEvent('sport', 'Sport', '', 'C\'est le moment du sport : allez, allez !', Color(0xFF2E7D32), Color(0xFFFFFFFF), Color(0xFFFF6D00)),
  SeasonalEvent('champion', 'Champion', '', 'Champions ! Félicitations pour cette victoire !', Color(0xFFFFB300), Color(0xFF1B1405), Color(0xFF1565C0)),
  SeasonalEvent('mondial', 'Coupe du monde', '', 'Le Mondial est là ! Soutenez votre équipe !', Color(0xFF2E7D32), Color(0xFFFFFFFF), Color(0xFFFFC107)),
  SeasonalEvent('championnat', 'Championnat', '', 'Championnat en cours : que le meilleur gagne !', Color(0xFF1565C0), Color(0xFFFFFFFF), Color(0xFFE53935)),
  SeasonalEvent('hiver', 'Hiver', '❄️', 'Bon hiver !', Color(0xFF29B6F6), Color(0xFF06293D), Color(0xFF5C6BC0)),
];

SeasonalEvent? seasonalById(String id) {
  for (final e in seasonalEvents) { if (e.id == id) return e; }
  return null;
}

bool _inRange(DateTime d, int m1, int d1, int m2, int d2) {
  final x = d.month * 100 + d.day, a = m1 * 100 + d1, b = m2 * 100 + d2;
  return a <= b ? (x >= a && x <= b) : (x >= a || x <= b);
}

/// Événement automatique selon la date (les fêtes passent avant les saisons).
/// Dimanche de Pâques (algorithme de Meeus/Jones/Butcher).
DateTime easterSunday(int y) {
  final a = y % 19, b = y ~/ 100, c = y % 100, d = b ~/ 4, e = b % 4, f = (b + 8) ~/ 25, g = (b - f + 1) ~/ 3;
  final h = (19 * a + b - d - g + 15) % 30, i = c ~/ 4, k = c % 4, l = (32 + 2 * e + 2 * i - h - k) % 7, m = (a + 11 * h + 22 * l) ~/ 451;
  final month = (h + l - 7 * m + 114) ~/ 31, day = ((h + l - 7 * m + 114) % 31) + 1;
  return DateTime(y, month, day);
}

String? autoEventId(DateTime now) {
  final y = now.year;
  final day = DateTime(y, now.month, now.day);
  final easter = easterSunday(y);
  if (!day.isBefore(easter.subtract(const Duration(days: 6))) && !day.isAfter(easter.add(const Duration(days: 1)))) return 'paques';
  final firstThursday = 1 + ((4 - DateTime(y, 11, 1).weekday) % 7);
  final thanks = DateTime(y, 11, firstThursday + 21);
  if (!day.isBefore(thanks.subtract(const Duration(days: 3))) && !day.isAfter(thanks)) return 'thanksgiving';
  if (!day.isBefore(thanks.add(const Duration(days: 1))) && !day.isAfter(thanks.add(const Duration(days: 4)))) return 'black_friday';
  if (_inRange(now, 12, 20, 12, 26)) return 'noel';
  if (_inRange(now, 12, 27, 12, 31)) return 'reveillon';
  if (_inRange(now, 1, 1, 1, 7)) return 'nouvel_an';
  if (_inRange(now, 2, 7, 2, 14)) return 'saint_valentin';
  if (_inRange(now, 5, 14, 5, 18)) return 'drapeau';
  if (_inRange(now, 10, 25, 10, 31)) return 'halloween';
  if (_inRange(now, 3, 20, 6, 20)) return 'printemps';
  if (_inRange(now, 6, 21, 9, 22)) return 'ete';
  if (_inRange(now, 9, 23, 12, 19)) return 'automne';
  return 'hiver';
}

SeasonalEvent? resolveSeasonal(dynamic cfg, DateTime now) {
  final m = cfg is Map ? cfg : const {};
  final mode = '${m['mode'] ?? 'off'}';
  if (mode == 'manual') return seasonalById('${m['event'] ?? ''}');
  if (mode == 'auto') return seasonalById(autoEventId(now) ?? '');
  return null;
}

KPalette tintPalette(KPalette p, SeasonalEvent? e) => e == null
    ? p
    : KPalette(p.label, p.dark, p.bg, p.surface, p.surface2, e.primary, e.onPrimary, e.accent, p.text, p.muted, p.positive, p.negative, p.card, p.cardText);
