import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:notite/data/notes_store.dart';
import 'package:notite/services/agenda.dart';
import 'package:notite/services/tasks.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late NotesStore store;

  setUp(() async {
    await initializeDateFormatting('ro');
    FlutterSecureStorage.setMockInitialValues({});
    dir = await Directory.systemTemp.createTemp('notite_tasks');
    Hive.init(dir.path);
    await Hive.openBox('settings');
    store = NotesStore('tasks');
    await store.init();
  });

  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  test('termenul și „!” se citesc din rând', () {
    final p = parseTaskLine('Plătește RCA @05.01.2027 !');
    expect(
      (p.title, p.due, p.important),
      ('Plătește RCA', DateTime(2027, 1, 5), true),
    );
    // dată imposibilă și „!” lipit de cuvânt: rămân text
    final q = parseTaskLine('Sună! @31.02.2027');
    expect((q.title, q.due, q.important), ('Sună! @31.02.2027', null, false));
  });

  test('bifare și termen: restul notiței rămâne neatins', () async {
    final note = await store.createNote();
    note.contentJson = jsonEncode([
      {'insert': 'Titlu de rând\nPrimul'},
      {
        'insert': '\n',
        'attributes': {'list': 'unchecked'},
      },
      {
        'insert': 'Al doilea',
        'attributes': {'bold': true},
      },
      {
        'insert': '\n',
        'attributes': {'list': 'unchecked'},
      },
      {'insert': 'final\n'},
    ]);
    await store.saveNote(note);

    var tasks = tasksOf(note);
    expect(tasks.map((t) => t.title), ['Primul', 'Al doilea']);

    await updateTask(store, tasks[1], due: DateTime(2027, 3, 1));
    tasks = tasksOf(note);
    expect(tasks[1].raw, 'Al doilea @01.03.2027');
    await updateTask(store, tasks[1], important: true, done: true);
    tasks = tasksOf(note);
    expect(tasks[1].raw, 'Al doilea @01.03.2027 !');
    expect(tasks[1].done, isTrue);
    expect(note.contentJson, contains('"bold":true'));
    final old = tasks[1];
    await updateTask(store, old, clearDue: true, important: false);
    expect(tasksOf(note)[1].raw, 'Al doilea');
    expect(note.plainText, 'Titlu de rând\nPrimul\nAl doilea\nfinal\n');

    // rând schimbat între timp: nu se scrie peste el
    expect(await updateTask(store, old, done: false), isFalse);
  });

  test('sarcinile noi intră în notița „Sarcini” și în agendă', () async {
    await addTask(store, 'ITP', due: DateTime(2027, 2, 2));
    await addTask(store, 'Ulei');
    final all = allTasks(store);
    expect(all.map((t) => t.title), ['ITP', 'Ulei']);
    expect(all.map((t) => t.note.id).toSet(), hasLength(1));
    expect(all.first.note.title, 'Sarcini');
    expect(agenda(store).map((e) => e.title), ['ITP']);
  });
}
