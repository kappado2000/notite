import 'package:flutter_test/flutter_test.dart';
import 'package:notite/services/sensitive_data.dart';

/// Doar numere de card de test.
String masked(String text) {
  final spans = [for (final h in findSensitive(text)) ...h.spans]
    ..sort((a, b) => b.start.compareTo(a.start));
  var out = text;
  for (final s in spans) {
    out = out.replaceRange(s.start, s.end, s.mask);
  }
  return out;
}

void main() {
  test('două carduri pe rânduri, cu expirare și CVV', () {
    const text =
        'Banca A Visa\n4111 1111 1111 1111\n04/27\n123\n'
        'Banca B 5555555555554444 08/28 456\n';
    final hits = findSensitive(text);
    expect(hits.map((h) => h.label), ['Banca A Visa', 'Banca B']);
    expect(hits[0].cardNumber, '4111 1111 1111 1111');
    expect(hits[0].expiry, '04/27');
    expect(hits[0].cvv, '123');
    expect(hits[1].expiry, '08/28');
    expect(hits[1].cvv, '456');
    expect(masked(text), contains('Banca B •••• 4444 ••/•• •••'));
    expect(masked(text), isNot(contains('1111 1111')));
  });

  test('CVV numit și an cu 4 cifre', () {
    final h = findSensitive('4111111111111111 exp 12/2029 CVV: 987').single;
    expect((h.expiry, h.cvv), ('12/29', '987'));
  });

  test('parolă cu utilizator', () {
    const text = 'user: ion@exemplu.ro\nParola: Secret#12\n';
    final h = findSensitive(text).single;
    expect((h.username, h.password), ('ion@exemplu.ro', 'Secret#12'));
    expect(masked(text), 'user: ion@exemplu.ro\nParola: ••••••\n');
  });

  test('nu ia IBAN, telefon, sume sau numere greșite', () {
    expect(
      findSensitive(
        'IBAN RO49AAAA1B31007593840000\n'
        'RO49 AAAA 1B31 0075 9384 0000\n'
        'tel 0722 123 456\n4111 1111 1111 1112\n25.05-206; 09.07-51\n'
        'parola routerului e pe cutie',
      ),
      isEmpty,
    );
  });

  test('textul deja ascuns nu mai e semnalat', () {
    const text = 'Banca A •••• 1111 ••/•• •••\nParola: ••••••';
    expect(findSensitive(text), isEmpty);
  });
}
