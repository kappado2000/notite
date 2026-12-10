import 'package:flutter_test/flutter_test.dart';
import 'package:notite/models/secret_item.dart';

SecretItem _card(String expiry, {bool cancelled = false}) => SecretItem(
  id: 'x',
  type: SecretType.card,
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
  cardExpiry: expiry,
  cancelled: cancelled,
);

void main() {
  test('card expirat sau anulat', () {
    expect(_card('01/20').isDeadCard, isTrue);
    expect(_card('12/99').isDeadCard, isFalse);
    expect(_card('12/99', cancelled: true).isDeadCard, isTrue);
    // anulat: fără termen, deci fără mementouri
    expect(_card('12/99', cancelled: true).expiresOn, isNull);
  });

  test('bifa „anulat” se păstrează la salvare', () {
    expect(_card('12/99', cancelled: true).copy().cancelled, isTrue);
  });
}
