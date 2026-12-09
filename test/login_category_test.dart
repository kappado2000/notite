import 'package:flutter_test/flutter_test.dart';
import 'package:notite/models/secret_item.dart';
import 'package:notite/services/secret_helpers.dart';

SecretItem _acc(String title, String url) =>
    SecretItem(
        id: 'x',
        type: SecretType.login,
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      )
      ..title = title
      ..url = url;

void main() {
  test('calea sau un email în câmpul Site nu fac contul „Email”', () {
    for (final (t, u) in [
      ('Vama', 'test@gmail.com'),
      ('Ariston', 'https://www.ariston.com/ro/login?email=1'),
      ('Inspectia Muncii', 'https://www.inspectiamuncii.ro/posta'),
      ('Vama', 'https://www.customs.ro/contact/e-mail'),
    ]) {
      expect(
        autoLoginCategory(_acc(t, u)),
        isNot(LoginCategory.email),
        reason: '$t | $u',
      );
    }
  });

  test('conturile de email adevărate rămân la Email', () {
    for (final (t, u) in [
      ('Gmail', 'https://mail.google.com'),
      ('Yahoo Mail', 'https://mail.yahoo.com'),
      ('Webmail firmă', 'https://webmail.exemplu.ro'),
      ('Proton', 'https://proton.me'),
    ]) {
      expect(
        autoLoginCategory(_acc(t, u)),
        LoginCategory.email,
        reason: '$t | $u',
      );
    }
  });

  test('alegerea manuală bate grupul automat', () {
    final a = _acc('Gmail', 'https://mail.google.com')
      ..category = LoginCategory.other.name;
    expect(loginCategory(a), LoginCategory.other);
  });
}
