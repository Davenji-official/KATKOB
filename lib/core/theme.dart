import 'package:flutter/material.dart';

enum KStyle { or, lime, menthe, azur, violet, nuit, perle }

class KPalette {
  final String label;
  final bool dark;
  final Color bg, surface, surface2, primary, onPrimary, accent, text, muted, positive, negative;
  final List<Color> card;
  final Color cardText;
  const KPalette(this.label, this.dark, this.bg, this.surface, this.surface2, this.primary, this.onPrimary, this.accent, this.text, this.muted,
      this.positive, this.negative, this.card, this.cardText);
}

// Chaque palette reprend l'un des six designs de référence.
const palettes = <KStyle, KPalette>{
  // Design 1 — or & brun
  KStyle.or: KPalette('Or & Brun', true, Color(0xFF17120C), Color(0xFF2A2118), Color(0xFF3A2D20), Color(0xFFFFE680), Color(0xFF1B1405), Color(0xFF8B6F47),
      Color(0xFFFFFFFF), Color(0xFFB8A98F), Color(0xFF9BE37A), Color(0xFFFF7A6B), [Color(0xFFEDE8DE), Color(0xFF9D9486), Color(0xFFF7F3EA)], Color(0xFF1B1405)),
  // Design 2 — lime néon sur nuit
  KStyle.lime: KPalette('Lime Néon', true, Color(0xFF070B16), Color(0xFF161B27), Color(0xFF222838), Color(0xFFC6FF00), Color(0xFF0B1200), Color(0xFF6EDB3A),
      Color(0xFFFFFFFF), Color(0xFF8E96A8), Color(0xFFB6F23B), Color(0xFFFF4D8D), [Color(0xFFD4F76B), Color(0xFF7CD13C), Color(0xFFE9FF93)], Color(0xFF0B1200)),
  // Design 3 — menthe claire, carte noire
  KStyle.menthe: KPalette('Menthe', false, Color(0xFFD5E5D3), Color(0xFFFFFFFF), Color(0xFFEEF5EC), Color(0xFF9BEA6B), Color(0xFF0E1A08), Color(0xFF111111),
      Color(0xFF111111), Color(0xFF5E6B5C), Color(0xFF2E9E2E), Color(0xFFD94B3C), [Color(0xFF222222), Color(0xFF050505)], Color(0xFFFFFFFF)),
  // Design 4 — bleu verre
  KStyle.azur: KPalette('Azur Verre', true, Color(0xFF0B1230), Color(0xFF16204A), Color(0xFF1F2B5E), Color(0xFF2F6BFF), Color(0xFFFFFFFF), Color(0xFF9CC3FF),
      Color(0xFFFFFFFF), Color(0xFF9AA8D6), Color(0xFF6FE0A0), Color(0xFFFF7A8A), [Color(0xFF9CC0FF), Color(0xFF4C7DF0), Color(0xFFC6DAFF)], Color(0xFF0B1230)),
  // Design 6 — violet doux
  KStyle.violet: KPalette('Violet Doux', false, Color(0xFFF1ECFF), Color(0xFFFFFFFF), Color(0xFFEDE7FB), Color(0xFF5B3FD0), Color(0xFFFFFFFF), Color(0xFFFFB347),
      Color(0xFF1B1533), Color(0xFF7A7396), Color(0xFF2FA26B), Color(0xFFE0526B), [Color(0xFF7C5CE8), Color(0xFF4527B8)], Color(0xFFFFFFFF)),
  // Design 5 — nuit pourpre (cartes violette et jaune)
  KStyle.nuit: KPalette('Nuit Pourpre', true, Color(0xFF050505), Color(0xFF141414), Color(0xFF232323), Color(0xFFFFFFFF), Color(0xFF000000), Color(0xFFFFD45E),
      Color(0xFFFFFFFF), Color(0xFF8A8A8A), Color(0xFF7BE495), Color(0xFFFF6B6B), [Color(0xFFB04DE0), Color(0xFF8A2FC0)], Color(0xFFFFFFFF)),
  // Design 5 — version claire
  KStyle.perle: KPalette('Perle', false, Color(0xFFF2F2F2), Color(0xFFFFFFFF), Color(0xFFEAEAEA), Color(0xFF000000), Color(0xFFFFFFFF), Color(0xFFA23FD6),
      Color(0xFF0B0B0B), Color(0xFF777777), Color(0xFF1F9D55), Color(0xFFD64545), [Color(0xFFB04DE0), Color(0xFF8A2FC0)], Color(0xFFFFFFFF)),
};

ThemeData buildTheme(KPalette p) {
  final b = p.dark ? Brightness.dark : Brightness.light;
  return ThemeData(
    useMaterial3: true,
    brightness: b,
    scaffoldBackgroundColor: p.bg,
    colorScheme: ColorScheme(
      brightness: b, primary: p.primary, onPrimary: p.onPrimary, secondary: p.accent, onSecondary: p.onPrimary,
      error: p.negative, onError: Colors.white, surface: p.surface, onSurface: p.text,
    ),
    fontFamily: null,
  );
}
