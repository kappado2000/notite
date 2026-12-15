// Punct de intrare DOAR pentru previzualizarea interfeței, fără cont și
// fără cloud:  flutter run -t lib/preview_main.dart -d web-server
// Aplicația reală pornește din lib/main.dart.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:hive_flutter/hive_flutter.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';

import 'app.dart';
import 'data/app_settings.dart';
import 'data/notes_store.dart';
import 'models/secret_item.dart';
import 'screens/shell.dart';
import 'services/card_art.dart';
import 'services/note_pdf.dart';
import 'session.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('ro');
  await Hive.initFlutter('notite_preview');
  final settings = AppSettings(await Hive.openBox('settings'));
  final store = NotesStore('preview');
  await store.init();
  if (store.activeNotes.isEmpty) await _seedDemo(store);
  final session = Session(
    uid: 'preview',
    email: 'previzualizare@notite.app',
    store: store,
    preview: true,
  );
  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: settings),
        ChangeNotifierProvider.value(value: session),
        ChangeNotifierProvider.value(value: store),
      ],
      child: Builder(
        builder: (context) =>
            notiteMaterialApp(context, home: const AppShell()),
      ),
    ),
  );
}

/// Date demonstrative pentru previzualizare (doar la primul start).
/// Imagine de test pentru card (în aplicație o pui tu, ex. din Google Pay).
Future<String> _demoCardArt() async {
  final im = img.Image(width: 640, height: 404);
  for (var y = 0; y < im.height; y++) {
    for (var x = 0; x < im.width; x++) {
      final t = (x + y) / (im.width + im.height);
      im.setPixelRgb(
        x,
        y,
        (20 + 60 * t).round(),
        (40 + 90 * t).round(),
        (110 + 120 * t).round(),
      );
    }
  }
  img.fillCircle(
    im,
    x: 520,
    y: 330,
    radius: 52,
    color: img.ColorRgb8(235, 0, 27),
  );
  img.fillCircle(
    im,
    x: 580,
    y: 330,
    radius: 52,
    color: img.ColorRgb8(247, 158, 27),
  );
  img.fillRect(
    im,
    x1: 50,
    y1: 60,
    x2: 140,
    y2: 120,
    color: img.ColorRgb8(220, 190, 110),
  );
  return (await CardArt.fromBytes(img.encodePng(im))) ?? '';
}

Future<void> _seedDemo(NotesStore store) async {
  final work = await store.createNotebook('Muncă', emoji: '💼');
  final home = await store.createNotebook('Acasă', emoji: '🏠');
  final ideas = await store.createNotebook('Idei', emoji: '💡');
  final first = store.notebooks.firstWhere(
    (n) => n.name == 'Primul meu carnet',
  );
  await store.updateNotebook(
    first,
    name: 'Personal',
    emoji: '🌱',
    color: first.color,
  );

  Future<void> note(
    String nb,
    String title,
    List<Map<String, dynamic>> delta, {
    List<String> tags = const [],
    bool pinned = false,
    DateTime? reminder,
  }) async {
    final n = await store.createNote(notebookId: nb);
    n
      ..title = title
      ..contentJson = jsonEncode(delta)
      ..plainText = delta.map((op) => op['insert']).join()
      ..tags = [...tags]
      ..pinned = pinned
      ..reminderAt = reminder;
    await store.saveNote(n);
  }

  Map<String, dynamic> t(String s) => {'insert': s};
  Map<String, dynamic> check(bool done) => {
    'insert': '\n',
    'attributes': {'list': done ? 'checked' : 'unchecked'},
  };

  await note(
    home.id,
    'Lista de cumpărături',
    [
      t('Pâine'),
      check(true),
      t('Lapte'),
      check(false),
      t('Ouă'),
      check(false),
      t('Cafea'),
      check(false),
    ],
    tags: ['cumpărături'],
    pinned: true,
  );
  await note(
    work.id,
    'Ședință proiect — vineri',
    [
      t(
        'Puncte de discutat: buget Q4, termenul pentru faza 2 și '
        'echipa de testare.\n',
      ),
    ],
    tags: ['proiect', 'ședințe'],
    reminder: DateTime.now().add(const Duration(days: 1, hours: 2)),
  );
  await note(
    ideas.id,
    'Vacanță la munte',
    [
      t(
        'Cabane de verificat în Bran și Sinaia. De rezervat până la '
        'sfârșitul lunii.\n',
      ),
    ],
    tags: ['vacanță'],
  );
  await note(
    first.id,
    'Rețetă de clătite',
    [
      t(
        '2 ouă, 250 ml lapte, 150 g făină, un praf de sare. Se lasă '
        'compoziția 15 minute la odihnit.\n',
      ),
    ],
    tags: ['rețete'],
  );
  await note(
    work.id,
    'Raport lunar',
    [
      t(
        'Vânzările au crescut cu 12% față de luna trecută. De pregătit '
        'graficele pentru prezentare.\n',
      ),
    ],
    tags: ['proiect'],
  );

  // două bonuri împărțite (pentru „Totaluri bonuri”)
  String day(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year}';
  final today = DateTime.now();
  final earlier = today.subtract(const Duration(days: 3));
  await note(
    first.id,
    'Bon · Restaurant Exemplu · ${day(today)}',
    [
      t(
        'Restaurant Exemplu · ${day(today)}\n'
        'Eu: 45,50 lei\n  1 × Pizza — 35,00 lei\n  1 × Apă — 10,50 lei\n\n'
        'Ana: 62,00 lei\n  2 × Paste — 62,00 lei\n\n'
        'Total bon: 107,50 lei\n',
      ),
    ],
    tags: ['bonuri'],
  );
  await note(
    first.id,
    'Bon · Cafenea · ${day(earlier)}',
    [
      t(
        'Cafenea · ${day(earlier)}\n'
        'Eu: 14,00 lei\n  1 × Cafea — 14,00 lei\n\n'
        'Ion: 18,00 lei\n  1 × Ceai — 18,00 lei\n\n'
        'Total bon: 32,00 lei\n',
      ),
    ],
    tags: ['bonuri'],
  );

  final gmail = store.newSecret(SecretType.login)
    ..title = 'Gmail'
    ..username = 'exemplu@gmail.com'
    ..password = 'K7#pQ2!vX9mL4@tR'
    ..url = 'mail.google.com'
    ..totp = 'JBSWY3DPEHPK3PXP';
  final gmail2 = store.newSecret(SecretType.login)
    ..title = 'Gmail serviciu'
    ..username = '0711000111'
    ..password = 'Munte-Soare-2026!'
    ..url = 'https://accounts.google.com'
    ..totp = 'JBSWY3DPEHPK3PXQ';
  final bank = store.newSecret(SecretType.login)
    ..title = 'Banca'
    ..url = 'https://www.example.com/login'
    ..username = 'ion.popescu'
    ..password = 'parola123';
  final wifi = store.newSecret(SecretType.wifi)
    ..title = 'Wi-Fi acasă'
    ..username = 'Acasa-5G'
    ..password = 'soare-munte-42';
  final card = store.newSecret(SecretType.card)
    ..title = 'Card salariu'
    ..cardHolder = 'ION POPESCU'
    ..cardNumber = '4111 1111 1111 1111'
    ..cardExpiry = '08/29'
    ..cardCvv = '123'
    ..cardArt = await _demoCardArt();
  final iban = store.newSecret(SecretType.bank)
    ..title = 'Cont salariu'
    ..holder = 'Ion Popescu'
    ..iban = 'RO66 BTRL 0000 1202 0012 3456'
    ..bankName = 'Banca Transilvania'
    ..swift = 'BTRLRO22';
  final ci = store.newSecret(SecretType.identity)
    ..lastName = 'POPESCU'
    ..firstName = 'ION'
    ..docSeries = 'RX'
    ..docNumber = '123456'
    ..address = 'Jud.CJ Mun.Cluj-Napoca, Str.Memorandumului nr.28'
    ..issuedBy = 'SPCLEP Cluj-Napoca'
    ..issueDate = DateTime(2016, 11, 20)
    ..expiryDate = DateTime.now().add(const Duration(days: 20));
  final netflix = store.newSecret(SecretType.subscription)
    ..title = 'Netflix'
    ..url = 'netflix.com'
    ..username = 'exemplu@gmail.com'
    ..password = 'Netflix-ceai-tren47'
    ..price = '59.99'
    ..renewalDate = DateTime.now().add(const Duration(days: 9));
  final spotify = store.newSecret(SecretType.subscription)
    ..title = 'Spotify'
    ..price = '120'
    ..currency = 'EUR'
    ..period = BillingPeriod.yearly;
  final codes = store.newSecret(SecretType.note)
    ..title = 'Coduri de rezervă Google'
    ..notes = '1234 5678\n2345 6789\n3456 7890';
  for (final s in [
    gmail,
    gmail2,
    bank,
    wifi,
    card,
    iban,
    ci,
    netflix,
    spotify,
    codes,
  ]) {
    await store.saveSecret(s);
  }

  // Un PDF atașat, ca să se poată încerca semnarea.
  final meeting = store.activeNotes.firstWhere(
    (n) => n.title.startsWith('Ședință'),
  );
  await store.addAttachment(
    noteId: meeting.id,
    name: 'Contract demo.pdf',
    bytes: await notesToPdf([meeting], store, title: 'Contract demo'),
    mime: 'application/pdf',
  );
}
