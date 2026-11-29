import 'package:flutter_test/flutter_test.dart';
import 'package:katkob/core/api.dart';

void main() {
  test('money formate HTG et USD', () {
    expect(money(1234.5, 'USD'), r'$1,234.50');
    expect(money(10, 'HTG'), 'G 10.00');
  });
  test('n convertit proprement', () {
    expect(n('12.5'), 12.5);
    expect(n(null), 0);
  });
}
