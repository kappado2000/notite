import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:notite/data/notes_store.dart';
import 'package:notite/screens/calendar_screen.dart';
import 'package:notite/screens/deadlines_screen.dart';
import 'package:notite/screens/home_tab.dart';
import 'package:notite/screens/tasks_screen.dart';
import 'package:notite/services/tasks.dart';
import 'package:provider/provider.dart';

/// Pe un telefon îngust, ecranele nu depășesc lățimea (testul pică la orice
/// depășire) și butoanele de pe „Acasă” le deschid.
void main() {
  late Directory dir;
  late NotesStore store;

  Future<void> open(WidgetTester tester, Widget home) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await initializeDateFormatting('ro');
      FlutterSecureStorage.setMockInitialValues({});
      dir = await Directory.systemTemp.createTemp('notite_phone');
      Hive.init(dir.path);
      await Hive.openBox('settings');
      store = NotesStore('phone');
      await store.init();
      await addTask(
        store,
        'Un titlu de sarcină destul de lung pentru un telefon',
        due: DateTime.now(),
        important: true,
      );
    });
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: store,
        child: MaterialApp(home: home),
      ),
    );
    await tester.pump();
  }

  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  for (final (name, screen) in [
    ('Sarcini', const TasksScreen()),
    ('Calendar', const CalendarScreen()),
    ('Scadențe', const DeadlinesScreen()),
  ]) {
    testWidgets('$name încape pe telefon', (tester) async {
      await open(tester, screen);
      expect(find.text(name), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('butonul de pe Acasă deschide Sarcini', (tester) async {
    await open(
      tester,
      const Scaffold(
        body: Padding(padding: EdgeInsets.all(16), child: PlanCards()),
      ),
    );
    await tester.tap(find.text('Sarcini'));
    await tester.pumpAndSettle();
    expect(find.byType(TasksScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
