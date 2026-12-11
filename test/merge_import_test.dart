import 'package:flutter_test/flutter_test.dart';
import 'package:notite/models/secret_item.dart';
import 'package:notite/services/password_tools.dart';

SecretItem login(
  String id,
  String pass,
  DateTime created, [
  DateTime? changed,
]) =>
    SecretItem(
        id: id,
        type: SecretType.login,
        createdAt: created,
        updatedAt: created,
        passwordChangedAt: changed,
      )
      ..url = 'https://exemplu.ro'
      ..username = 'ion@test.ro'
      ..password = pass;

void main() {
  test('parola schimbată în Notițe bate una importată mai târziu', () {
    final mine = login('a', 'noua', DateTime(2025), DateTime(2026, 1));
    final imported = login('b', 'veche', DateTime(2026, 6));
    final r = mergeDuplicates([imported, mine]);
    expect(r.keep.password, 'noua');
    expect(r.keep.passwordHistory.map((p) => p.password), ['veche']);
  });

  test('între două neschimbate rămâne cea mai nouă', () {
    final r = mergeDuplicates([
      login('a', 'p1', DateTime(2025)),
      login('b', 'p2', DateTime(2026)),
    ]);
    expect(r.keep.password, 'p2');
  });
}
