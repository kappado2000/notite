import 'package:flutter_test/flutter_test.dart';
import 'package:notite/models/secret_item.dart';
import 'package:notite/services/secrets_transfer.dart';

SecretItem login(String id, String title, String user, String pass) =>
    SecretItem(
        id: id,
        type: SecretType.login,
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      )
      ..title = title
      ..url = 'https://$title.ro'
      ..username = user
      ..password = pass;

void main() {
  test('parolele trimise se deschid doar cu parola de transfer', () async {
    final bytes = await SecretsTransfer.build([
      login('1', 'netflix', 'ea@test.ro', 'parola-secreta'),
    ], 'transfer-123');
    expect(String.fromCharCodes(bytes).contains('parola-secreta'), isFalse);
    await expectLater(
      () => SecretsTransfer.read(bytes, 'gresita', existing: const []),
      throwsA(isA<FormatException>()),
    );
    final r = await SecretsTransfer.read(
      bytes,
      'transfer-123',
      existing: const [],
    );
    expect(r.items, hasLength(1));
    expect(r.items.first.password, 'parola-secreta');
    expect(r.items.first.id, isNot('1')); // id nou în contul ei
    expect(r.skipped, 0);
  });

  test('ce are deja nu se dublează; coșul nu se transferă', () async {
    final trashed = login('3', 'hbo', 'ea@test.ro', 'x')
      ..deletedAt = DateTime(2026, 2);
    final bytes = await SecretsTransfer.build([
      login('1', 'netflix', 'ea@test.ro', 'a'),
      login('2', 'digi', 'ea@test.ro', 'b'),
      trashed,
    ], 'transfer-123');
    final r = await SecretsTransfer.read(
      bytes,
      'transfer-123',
      existing: [login('9', 'Netflix', 'EA@test.ro', 'alta')],
    );
    expect(r.items.map((i) => i.title), contains('digi'));
    expect(r.skipped, greaterThanOrEqualTo(1)); // netflix existent
    expect(r.items.map((i) => i.title), isNot(contains('hbo')));
  });
}
