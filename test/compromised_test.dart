import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:notite/models/secret_item.dart';
import 'package:notite/services/breach_check.dart';

SecretItem login(String id, String pass, {String url = 'https://exemplu.ro'}) =>
    SecretItem(
        id: id,
        type: SecretType.login,
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      )
      ..url = url
      ..password = pass;

void main() {
  test('numără conturile cu parola scursă, fără router și ignorate', () async {
    final hash = BreachCheck.sha1Hex('scursa-Test1');
    final client = MockClient(
      (r) async => http.Response(
        r.url.path.endsWith(hash.substring(0, 5))
            ? '${hash.substring(5)}:12'
            : '',
        200,
      ),
    );
    final found = await BreachCheck(client: client).compromisedAccounts([
      login('a', 'scursa-Test1'),
      login('b', 'scursa-Test1'),
      login('c', 'alta-Test2'),
      login('r', 'scursa-Test1', url: 'http://192.168.0.1'),
      login('i', 'scursa-Test1')..ignoreHealth = true,
    ]);
    expect(found.map((i) => i.id), ['a', 'b']);
  });
}
