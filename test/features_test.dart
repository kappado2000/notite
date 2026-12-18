import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:notite/data/notes_store.dart';
import 'package:notite/models/note_template.dart';
import 'package:notite/models/notebook.dart';
import 'package:notite/services/ios_autofill.dart';
import 'package:notite/services/note_pdf.dart';
import 'package:notite/services/password_tools.dart';
import 'package:notite/models/secret_item.dart';
import 'package:notite/theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;

  Future<NotesStore> openStore(String uid) async {
    final s = NotesStore(uid);
    await s.init();
    return s;
  }

  setUp(() async {
    await initializeDateFormatting('ro');
    FlutterSecureStorage.setMockInitialValues({});
    dir = await Directory.systemTemp.createTemp('notite_feat');
    Hive.init(dir.path);
    await Hive.openBox('settings');
  });

  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  test('parola salvată de iOS găsește contul existent al site-ului', () async {
    final store = await openStore('salvare-ios');
    final yahoo = store.newSecret(SecretType.login)
      ..title = 'Yahoo'
      ..url = 'https://login.yahoo.com'
      ..username = 'dr_x@yahoo.com'
      ..password = 'veche';
    await store.addSecrets([yahoo]);
    SecretItem cand(String url, String user) =>
        store.newSecret(SecretType.login)
          ..url = url
          ..username = user
          ..password = 'noua';
    // alt subdomeniu, utilizatorul fără @yahoo.com: același cont
    expect(
      findSameAccount(
        store.allSecrets,
        cand('https://mail.yahoo.com', 'DR_X'),
      )?.id,
      yahoo.id,
    );
    // alt utilizator sau alt site: cont nou
    expect(
      findSameAccount(store.allSecrets, cand('https://yahoo.com', 'altcineva')),
      isNull,
    );
    expect(
      findSameAccount(
        store.allSecrets,
        cand('https://gmail.com', 'dr_x@yahoo.com'),
      ),
      isNull,
    );
    // fără utilizator nu ghicim
    expect(
      findSameAccount(store.allSecrets, cand('https://yahoo.com', '')),
      isNull,
    );
  });

  test('nume diferite puse de om și adrese diferite nu se unesc', () async {
    final store = await openStore('nume-diferite');
    SecretItem login(String title, String url, String user) =>
        store.newSecret(SecretType.login)
          ..title = title
          ..url = url
          ..username = user
          ..password = 'p';
    final cds = login('cds.exemplu.ro Adi', 'https://cds.exemplu.ro', 'adi');
    final site = login('exemplu.ro Adi', 'https://exemplu.ro', 'adi');
    await store.addSecrets([
      cds,
      site,
      login('Yahoo', 'https://yahoo.com', 'ion@yahoo.com'),
      login('Yahoo', 'https://yahoo.com', 'ion@yahoo.ro'),
    ]);
    expect(duplicateGroups(store.allSecrets), isEmpty);
    expect(
      findSameAccount(
        store.allSecrets,
        login('', 'https://cds.exemplu.ro/login', 'adi'),
      )?.id,
      cds.id,
    );
  });

  test('data bonului din titlu ordonează bonurile', () async {
    final store = await openStore('data-bon');
    final a = await store.createNote()
      ..title = 'Bon · Lidl · 03.11.2026';
    final b = await store.createNote()
      ..title = 'Bon · Kaufland · 14.11.2026';
    final c = await store.createNote()
      ..title = 'Fără dată';
    expect(NotesStore.docDate(a), DateTime(2026, 11, 3));
    expect(NotesStore.docDate(b), DateTime(2026, 11, 14));
    expect(NotesStore.docDate(c), c.createdAt);
  });

  test(
    'căutarea în parole: „tp” găsește TP-Link primul, nu orice https',
    () async {
      final store = await openStore('cautare-tp');
      SecretItem login(String title, String url) =>
          store.newSecret(SecretType.login)
            ..title = title
            ..url = url
            ..username = 'admin'
            ..password = 'x';
      await store.addSecrets([
        login('2invoice', 'https://www.2invoice.ro'),
        login('Router casă', 'http://192.168.0.1'),
        login('Contul TP-Link', 'https://tplinkcloud.com'),
        login('TP-Link Deco', 'https://tp-link.com'),
      ]);
      final r = store.searchSecrets('tp', store.allSecrets);
      expect(r.map((i) => i.title), ['TP-Link Deco', 'Contul TP-Link']);
    },
  );

  test('șabloanele produc documente valide pentru editor', () {
    for (final t in noteTemplates) {
      final doc = Document.fromJson(jsonDecode(t.contentJson()) as List);
      expect(doc.toPlainText().endsWith('\n'), isTrue, reason: t.name);
      expect(t.title(DateTime(2026, 10, 21)), isNotEmpty);
    }
    final shopping = noteTemplates.first;
    final doc = Document.fromJson(jsonDecode(shopping.contentJson()) as List);
    // nimic scris de fapt: doar texte-exemplu pe rânduri goale
    expect(doc.toPlainText().trim(), isEmpty);
    final block = doc.root.children.first as Block;
    final line = block.children.first as Line;
    expect(line.style.attributes['list']?.value, 'unchecked');
    expect(line.style.attributes[lineHintKey]?.value, 'Pâine');
    expect(lineHintOf(line), 'Pâine');
    // după ce scrii pe rând, exemplul nu mai e afișat
    doc.insert(0, 'Cafea');
    expect(lineHintOf(line), isNull);
  });

  test('exemplul dispare de pe rândul scris; Enter nu-l copiază', () {
    final c = QuillController(
      document: Document.fromJson(
        jsonDecode(noteTemplates.first.contentJson()) as List,
      ),
      selection: const TextSelection.collapsed(offset: 0),
    );
    c.replaceText(0, 0, 'Cafea', const TextSelection.collapsed(offset: 5));
    dropFilledHints(c.document);
    c.replaceText(5, 0, '\n', const TextSelection.collapsed(offset: 6));
    dropFilledHints(c.document);
    final lines = [
      for (final b in c.document.root.children)
        for (final l in (b as Block).children) l as Line,
    ];
    expect(lines[0].toPlainText(), 'Cafea\n');
    expect(lines[0].style.attributes.containsKey(lineHintKey), isFalse);
    // rândul nou, gol, nu primește „Pâine”
    expect(lines[1].length, 1);
    expect(lineHintOf(lines[1]), isNull);
    // celelalte exemple rămân
    expect(lineHintOf(lines[2]), 'Lapte');
    // textul notiței conține doar ce s-a scris
    expect(c.document.toPlainText().trim(), 'Cafea');
  });

  test('fiecare carnet nou are altă nuanță; nuanța aleasă rămâne', () async {
    final store = await openStore('tint');
    expect(NotesStore.tintCount, GroupTint.all.length);
    final made = [
      for (var i = 0; i < 4; i++) await store.createNotebook('C$i'),
    ];
    final tints = {for (final nb in store.allNotebooks) store.tintOf(nb)};
    expect(tints.length, store.allNotebooks.length);
    await store.updateNotebook(
      made.first,
      name: 'C0',
      emoji: made.first.emoji,
      color: 6,
    );
    expect(store.tintOf(made.first), 5);
  });

  test('intensitatea și scrisul carnetului se păstrează', () async {
    final store = await openStore('intens');
    final nb = await store.createNotebook('Bonuri');
    await store.updateNotebook(
      nb,
      name: 'Bonuri',
      emoji: nb.emoji,
      color: 5,
      intensity: 5,
      textMode: TintText.light.index,
    );
    final again = Notebook.fromMap(nb.toMap());
    expect((again.color, again.intensity, again.textMode), (5, 5, 2));
    final tint = store.notebookTint(nb);
    expect((tint.level, tint.text), (5, TintText.light));
    // carnetele vechi, fără câmpurile noi: intensitate implicită, scris automat
    final old = Notebook.fromMap(
      nb.toMap()
        ..remove('intensity')
        ..remove('textMode'),
    );
    expect((old.intensity, old.textMode), (1, 0));
  });

  test(
    'dublurile se unesc; conturile locale și ignorate nu sunt probleme',
    () async {
      final store = await openStore('dubluri');
      SecretItem login(String title, String url, String user, String pass) =>
          store.newSecret(SecretType.login)
            ..title = title
            ..url = url
            ..username = user
            ..password = pass;
      final a = login(
        'Adi',
        'https://www.exemplu.ro',
        'adi@test.ro',
        'parola1',
      );
      final b =
          login('Adi', 'https://exemplu.ro/login', 'ADI@test.ro', 'parola1')
            ..favorite = true
            ..notes = 'din LastPass';
      final c = login(
        'Adi',
        'https://exemplu.ro',
        'adi@test.ro',
        'alta-parola',
      );
      final router = login('Router', 'http://192.168.0.1', 'admin', 'admin');
      await store.addSecrets([a, b, c, router]);

      // c = același cont cu parola schimbată mai târziu
      c.passwordChangedAt = DateTime.now().add(const Duration(minutes: 5));
      await store.saveSecret(c);
      expect(duplicateGroups(store.allSecrets), hasLength(1));
      expect(await store.mergeDuplicateSecrets(), 2);
      final left = store.allSecrets
          .where((i) => i.username.toLowerCase() == 'adi@test.ro')
          .toList();
      expect(left, hasLength(1));
      // rămâne parola cea mai nouă; cea veche e în istoric
      expect(left.single.password, 'alta-parola');
      expect(left.single.passwordHistory.map((p) => p.password), ['parola1']);
      expect(left.single.favorite, isTrue);
      expect(left.single.notes, 'din LastPass');
      expect(store.allSecrets, hasLength(2));

      // același cont Yahoo sub mai multe adrese / forme ale utilizatorului
      final y1 = login('Yahoo', 'https://login.yahoo.com', 'dr_x', 'p1');
      final y2 = login('Yahoo Mail', 'https://mail.yahoo.com', 'DR_X', 'p2');
      final y3 = login('www.yahoo.com', '', 'dr_x@yahoo.com', 'p3');
      final other = login('Gmail', 'https://gmail.com', 'dr_x@yahoo.com', 'p4');
      await store.addSecrets([y1, y2, y3, other]);
      expect(await store.mergeDuplicateSecrets(), 2);
      expect(store.allSecrets, hasLength(4));
      store.allSecrets.firstWhere((i) => i.id == other.id); // neatins

      // account.pdf24.org fără utilizator + pdf24.org cu utilizator = unul
      final p1 = login('pdf24.org', 'https://pdf24.org', 'ion@test.ro', 'v1');
      final p2 = login('account', 'https://account.pdf24.org', '', 'v2')
        ..passwordChangedAt = DateTime.now().add(const Duration(hours: 1));
      await store.addSecrets([p1, p2]);
      expect(await store.mergeDuplicateSecrets(), 1);
      final pdf = store.allSecrets.where((i) => siteBase(i) == 'pdf24').single;
      expect((pdf.username, pdf.password), ('ion@test.ro', 'v2'));

      // o intrare pusă de mână cu nume propriu, fără utilizator, NU se
      // topește în contul site-ului
      final a1 = login(
        'Apple',
        'https://appleid.apple.com',
        'x@exemplu.ro',
        'a1',
      );
      final a2 = login('Apple Adi', 'https://www.icloud.com', '', 'a2');
      final a3 = login('Apple Adi', '', '', 'a3');
      await store.addSecrets([a1, a2, a3]);
      expect(await store.mergeDuplicateSecrets(), 0);
      expect(hasOwnTitle(a2), isTrue);
      expect(hasOwnTitle(a1), isFalse); // „Apple” = numele site-ului
      // același cont (același utilizator) se unește, dar numele dat de om
      // cel mai recent rămâne
      final m1 = login(
        'mail.exemplu.ro',
        'https://mail.exemplu.ro',
        'ion',
        'm1',
      );
      final m2 = login('Mailul meu', 'https://exemplu.ro', 'ion', 'm2');
      await store.addSecrets([m1, m2]);
      expect(await store.mergeDuplicateSecrets(), 1);
      final m = store.allSecrets
          .where((i) => siteBase(i) == 'exemplu' && i.username == 'ion')
          .single;
      expect(m.title, 'Mailul meu');

      // routerul (rețeaua de acasă) nu se numără, deși parola e slabă
      expect(isLocalAccount(router), isTrue);
      final report = PasswordReport.of(store.allSecrets);
      expect(report.weak.any((i) => i.id == router.id), isFalse);

      // un cont ignorat iese din verificare
      final weak = store.allSecrets.firstWhere(
        (i) => i.password == 'alta-parola',
      );
      expect(PasswordReport.of(store.allSecrets).weak, contains(weak));
      weak.ignoreHealth = true;
      await store.saveSecret(weak);
      expect(PasswordReport.of(store.allSecrets).weak, isNot(contains(weak)));
      expect(SecretItem.fromMap(weak.toMap()).ignoreHealth, isTrue);
    },
  );

  test('iOS AutoFill primește doar conturile cu parolă, cu site-ul', () async {
    final store = await openStore('autofill');
    await store.addSecrets([
      store.newSecret(SecretType.login)
        ..title = 'eMAG'
        ..url = 'https://www.emag.ro/user/login'
        ..username = 'ion@test.ro'
        ..password = 'p1',
      store.newSecret(SecretType.login)
        ..title = 'Netflix'
        ..username = 'ion@test.ro'
        ..password = 'p2',
      store.newSecret(SecretType.login)..title = 'Fără parolă',
      store.newSecret(SecretType.card)
        ..cardNumber = '4111111111111111'
        ..cardCvv = '123',
    ]);
    final l = IosAutofill.loginsFor(store.allSecrets);
    expect(l, hasLength(2));
    final hosts = {for (final x in l) x['title']: x['host']};
    expect(hosts['eMAG'], 'emag.ro');
    expect(hosts['Netflix'], 'netflix.com'); // din numele recunoscut
    // cardurile nu ajung la completarea de parole
    expect(l.any((x) => x.values.contains('123')), isFalse);
  });

  test('parola nouă în curs nu se pierde și se închide la salvare', () async {
    final store = await openStore('pending');
    final i = store.newSecret(SecretType.login)
      ..title = 'Site'
      ..username = 'ana@test.ro'
      ..password = 'veche-1';
    await store.addSecrets([i]);
    // copiată / site deschis → ținută minte (sincronizată criptat)
    await store.saveSecret(i.copy()..pendingPassword = 'Noua#Parola-2026');
    final reloaded = SecretItem.fromMap(store.allSecrets.single.toMap());
    expect(reloaded.pendingPassword, 'Noua#Parola-2026');
    expect(reloaded.password, 'veche-1');
    // userul o salvează (sau o lipește manual): schimbarea se încheie
    final updated = store.allSecrets.single.copy()
      ..password = 'Noua#Parola-2026';
    await store.saveSecret(updated);
    expect(store.allSecrets.single.pendingPassword, isEmpty);
    expect(store.allSecrets.single.passwordHistory.first.password, 'veche-1');
  });

  test('notița blocată nu se găsește după conținut, doar după titlu', () async {
    final store = await openStore('u1');
    final n = await store.createNote();
    n
      ..title = 'Conturi bancare'
      ..plainText = 'IBAN RO49AAAA1B31007593840000';
    await store.saveNote(n);
    expect(store.search('RO49AAAA', store.activeNotes), hasLength(1));
    await store.setLocked(n, true);
    expect(store.search('RO49AAAA', store.activeNotes), isEmpty);
    expect(store.search('bancare', store.activeNotes), hasLength(1));
  });

  test('backup: export → restaurare completă, fără dubluri', () async {
    final a = await openStore('sursa');
    final nb = await a.createNotebook('Muncă');
    final n = await a.createNote(notebookId: nb.id);
    n
      ..title = 'Ședință'
      ..tags = ['proiect']
      ..plainText = 'Buget Q4';
    await a.saveNote(n);
    await a.addAttachment(
      noteId: n.id,
      name: 'contract.pdf',
      bytes: Uint8List.fromList([1, 2, 3, 4]),
    );
    final backup = jsonDecode(jsonEncode(a.exportBackup()));

    final b = await openStore('destinatie');
    final r = await b.importBackup(backup as Map<String, dynamic>);
    expect(r.notes, 1);
    expect(r.attachments, 1);
    final restored = b.note(n.id)!;
    expect(restored.title, 'Ședință');
    expect(restored.tags, ['proiect']);
    expect(b.notebook(restored.notebookId)!.name, 'Muncă');
    final att = b.attachmentsOf(n.id).single;
    expect(b.bytesOf(att.id), [1, 2, 3, 4]);

    final again = await b.importBackup(backup);
    expect((again.notes, again.attachments, again.notebooks), (0, 0, 0));
  });

  test('backup invalid e refuzat', () async {
    final s = await openStore('u2');
    expect(
      () => s.importBackup({'format': 'altceva'}),
      throwsA(isA<FormatException>()),
    );
  });

  test('export PDF: valid, cu formatare și diacritice', () async {
    final store = await openStore('u3');
    final n = await store.createNote();
    n
      ..title = 'Țară și șosea'
      ..contentJson = jsonEncode([
        {'insert': 'Titlu'},
        {
          'insert': '\n',
          'attributes': {'header': 2},
        },
        {
          'insert': 'îngroșat',
          'attributes': {'bold': true},
        },
        {'insert': ' normal\nPunct'},
        {
          'insert': '\n',
          'attributes': {'list': 'bullet'},
        },
        {'insert': 'Făcut'},
        {
          'insert': '\n',
          'attributes': {'list': 'checked'},
        },
      ]);
    await store.saveNote(n);
    final widgets = noteWidgets(n, store);
    // antet (titlu, spațiu, detalii, separator) + exact 4 rânduri de conținut
    expect(widgets.skip(4).length, 4);
    final pdf = await notesToPdf([n], store, title: 'Test');
    expect(latin1.decode(pdf.sublist(0, 5)), '%PDF-');
    expect(pdf.length, greaterThan(1000));
  });
}
