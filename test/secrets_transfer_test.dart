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
      existing: [login('9', 'Netflix', 'EA@test.ro', 'a')], // aceeași parolă
    );
    expect(r.items.map((i) => i.title), contains('digi'));
    expect(r.skipped, 1); // netflix existent, neschimbat
    expect(r.updates, isEmpty);
    expect(r.items.map((i) => i.title), isNot(contains('hbo')));
  });

  test('cont existent cu parola schimbată = actualizare, nu dublură', () async {
    final bytes = await SecretsTransfer.build([
      login('1', 'netflix', 'ea@test.ro', 'parola-NOUA'),
      login('2', 'digi', 'ea@test.ro', 'b'),
    ], 'transfer-123');
    final mine = login('9', 'Netflix', 'EA@test.ro', 'veche');
    final r = await SecretsTransfer.read(
      bytes,
      'transfer-123',
      existing: [mine, login('8', 'digi', 'ea@test.ro', 'b')],
    );
    expect(r.items, isEmpty);
    expect(r.skipped, 1); // digi neschimbat
    expect(r.updates, hasLength(1));
    expect(r.updates.first.existing.id, '9');
    expect(r.updates.first.incoming.password, 'parola-NOUA');
    SecretsTransfer.applyUpdate(mine, r.updates.first.incoming);
    expect(mine.password, 'parola-NOUA');
  });

  test('un câmp gol în fișier nu șterge ce are deja', () async {
    final bytes = await SecretsTransfer.build([
      login('1', 'netflix', 'ea@test.ro', 'noua')..totp = '',
    ], 'transfer-123');
    final mine = login('9', 'netflix', 'ea@test.ro', 'veche')..totp = 'ABCD';
    final r = await SecretsTransfer.read(
      bytes,
      'transfer-123',
      existing: [mine],
    );
    SecretsTransfer.applyUpdate(mine, r.updates.single.incoming);
    expect(mine.password, 'noua');
    expect(mine.totp, 'ABCD');
  });

  test('ține minte ce i-ai trimis și vede ce s-a schimbat', () {
    final a = login('1', 'netflix', 'ea@test.ro', 'p1');
    final b = login('2', 'digi', 'ea@test.ro', 'p2');
    final c = login('3', 'hbo', 'ea@test.ro', 'p3');
    SecretsTransfer.markSent([a, b], 'Moni');
    expect(SecretsTransfer.statusFor(a, 'Moni'), SentStatus.same);
    expect(SecretsTransfer.statusFor(c, 'Moni'), SentStatus.never);
    expect(SecretsTransfer.statusFor(a, 'Tata'), SentStatus.never);
    a.password = 'p1-nou';
    expect(SecretsTransfer.statusFor(a, 'Moni'), SentStatus.changed);
    expect(SecretsTransfer.statusFor(b, 'Moni'), SentStatus.same);
    expect(SecretsTransfer.recipients([a, b, c]), ['Moni']);
  });

  test('amprenta nu conține parola, iar destinatarul rămâne după salvare', () {
    final a = login('1', 'netflix', 'ea@test.ro', 'parola-secreta');
    SecretsTransfer.markSent([a], 'Moni');
    expect(a.sentTo['Moni'], isNot(contains('parola-secreta')));
    final back = SecretItem.fromMap(a.toMap());
    expect(back.sentTo['Moni'], a.sentTo['Moni']);
    expect(SecretsTransfer.statusFor(back, 'Moni'), SentStatus.same);
  });

  test('destinatarii nu ajung în fișierul altcuiva', () async {
    final a = login('1', 'netflix', 'ea@test.ro', 'p1');
    SecretsTransfer.markSent([a], 'Moni');
    final bytes = await SecretsTransfer.build([a], 'transfer-123');
    final r = await SecretsTransfer.read(
      bytes,
      'transfer-123',
      existing: const [],
    );
    expect(r.items.single.sentTo, isEmpty);
  });
}
