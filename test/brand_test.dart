import 'package:flutter_test/flutter_test.dart';
import 'package:katkob/shared/brand.dart';

void main() {
  test('message d\'accueil selon l\'heure', () {
    expect(greetingFor(DateTime(2026, 1, 1, 9), 'Jean Dupont', 0, 'fr').title, 'Bonjour, Jean Dupont');
    expect(greetingFor(DateTime(2026, 1, 1, 13), 'Jean', 0, 'fr').title, 'Bon midi, Jean');
    expect(greetingFor(DateTime(2026, 1, 1, 15), 'Jean', 0, 'fr').title, 'Bon après-midi, Jean');
    expect(greetingFor(DateTime(2026, 1, 1, 20), 'Jean', 0, 'fr').title, 'Bonsoir, Jean');
    expect(greetingFor(DateTime(2026, 1, 1, 23), 'Jean', 0, 'fr').title, 'Bonne soirée, Jean');
    expect(greetingFor(DateTime(2026, 1, 1, 5), 'Jean', 0, 'fr').title, 'Très tôt aujourd\'hui, Jean');
  });
  test('message après une longue absence', () {
    expect(greetingFor(DateTime(2026, 1, 1, 9), 'Jean', 45, 'fr').title, 'Ça fait longtemps, Jean');
    expect(greetingFor(DateTime(2026, 1, 1, 9), 'Jean', 45, 'fr').subtitle, contains('45'));
    expect(greetingFor(DateTime(2026, 1, 1, 9), 'Jean', 8, 'en').title, 'Welcome back, Jean');
  });
}
