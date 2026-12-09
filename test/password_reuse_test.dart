import 'package:flutter_test/flutter_test.dart';
import 'package:notite/models/secret_item.dart';
import 'package:notite/services/password_tools.dart';

var _n = 0;
SecretItem _login(String password, {String totp = ''}) {
  final now = DateTime.now();
  return SecretItem(
      id: 'id${_n++}',
      type: SecretType.login,
      createdAt: now,
      updatedAt: now,
    )
    ..password = password
    ..totp = totp;
}

void main() {
  const strong = 'Kx7!mQ2_pZ9-rT4.wB8a';
  const totp = 'JBSWY3DPEHPK3PXP';

  test('parolă complexă + 2FA pe toate conturile: nu e „repetată”', () {
    final r = PasswordReport.of([
      _login(strong, totp: totp),
      _login(strong, totp: totp),
    ]);
    expect(r.reused, isEmpty);
  });

  test('un cont fără 2FA: rămâne „repetată”', () {
    final r = PasswordReport.of([_login(strong, totp: totp), _login(strong)]);
    expect(r.reused, hasLength(1));
  });

  test('parolă doar „bună” (nu complexă): rămâne „repetată”', () {
    final r = PasswordReport.of([
      _login('Parolamea2024x', totp: totp),
      _login('Parolamea2024x', totp: totp),
    ]);
    expect(r.reused, hasLength(1));
  });
}
