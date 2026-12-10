import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:notite/data/notes_store.dart';
import 'package:notite/models/secret_item.dart';
import 'package:notite/services/sensitive_data.dart';
import 'package:notite/widgets/sensitive_banner.dart';

/// Mutarea în Parole: nimic nu se pierde și nimic nu se dublează.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;

  setUp(() async {
    await initializeDateFormatting('ro');
    FlutterSecureStorage.setMockInitialValues({});
    dir = await Directory.systemTemp.createTemp('notite_sens');
    Hive.init(dir.path);
    await Hive.openBox('settings');
  });

  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  test('card și parolă salvate; a doua oară nu se dublează', () async {
    final store = NotesStore('sens');
    await store.init();
    final hits = findSensitive(
      'Banca A\n4111 1111 1111 1111 04/27 123\n'
      'user: ion@exemplu.ro\nparola: Secret#12\n',
    );
    await saveSensitive(store, hits, 'Notița mea');
    await saveSensitive(store, hits, 'Notița mea');
    final all = store.allSecrets.toList();
    final card = all.singleWhere((i) => i.type == SecretType.card);
    expect(
      (card.title, card.cardNumber, card.cardExpiry, card.cardCvv),
      ('Banca A', '4111 1111 1111 1111', '04/27', '123'),
    );
    final login = all.singleWhere((i) => i.type == SecretType.login);
    expect((login.username, login.password), ('ion@exemplu.ro', 'Secret#12'));

    // alt CVV pentru același număr: intrare nouă, nu se suprascrie
    await saveSensitive(
      store,
      findSensitive('4111 1111 1111 1111 04/27 999'),
      'Alta',
    );
    expect(
      store.allSecrets
          .where((i) => i.type == SecretType.card)
          .map((i) => i.cardCvv)
          .toSet(),
      {'123', '999'},
    );
  });
}
