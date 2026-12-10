import 'dart:convert';

import 'package:flutter_quill/flutter_quill.dart';

import '../data/notes_store.dart';
import '../models/note.dart';
import '../widgets/attachment_image_embed.dart';

/// O sarcină = un rând de bifat dintr-o notiță. Termenul și importanța stau
/// chiar în textul rândului („Plătește RCA @15.01.2027 !”), așa că se văd,
/// se pot edita de mână și se sincronizează fără câmpuri noi.
class NoteTask {
  const NoteTask({
    required this.note,
    required this.line,
    required this.raw,
    required this.title,
    required this.done,
    this.due,
    this.important = false,
  });

  final Note note;

  /// Al câtelea rând din notiță e.
  final int line;

  /// Rândul întreg, cu tot cu termen și „!”.
  final String raw;
  final String title;
  final bool done;
  final DateTime? due;
  final bool important;
}

final _due = RegExp(r'(?:^|\s)@(\d{1,2})\.(\d{1,2})\.(\d{4})(?=\s|$)');
final _bang = RegExp(r'(?:^|\s)!(?=\s|$)');
final _tail = RegExp(r'(\s+(@\d{1,2}\.\d{1,2}\.\d{4}|!))+\s*$');

({String title, DateTime? due, bool important}) parseTaskLine(String raw) {
  DateTime? due;
  final m = _due.firstMatch(raw);
  if (m != null) {
    final d = DateTime(int.parse(m[3]!), int.parse(m[2]!), int.parse(m[1]!));
    // „31.02” nu e o dată: rămâne în text
    if (d.day == int.parse(m[1]!) && d.month == int.parse(m[2]!)) due = d;
  }
  var title = due == null ? raw : raw.replaceFirst(_due, ' ');
  final important = _bang.hasMatch(title);
  title = title.replaceAll(_bang, ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  return (title: title, due: due, important: important);
}

String composeTaskLine(String title, DateTime? due, bool important) => [
  title.trim(),
  if (due != null)
    '@${due.day.toString().padLeft(2, '0')}.'
        '${due.month.toString().padLeft(2, '0')}.${due.year}',
  if (important) '!',
].where((s) => s.isNotEmpty).join(' ');

/// Rândurile unui conținut Delta: text, poziția și felul listei.
List<({String text, int start, String? list})> _lines(Document doc) {
  final out = <({String text, int start, String? list})>[];
  final text = StringBuffer();
  var offset = 0;
  var start = 0;
  for (final op in doc.toDelta().toList()) {
    final data = op.data;
    if (data is! String) {
      text.write('￼');
      offset++;
      continue;
    }
    for (var i = 0; i < data.length; i++) {
      offset++;
      if (data[i] == '\n') {
        out.add((
          text: text.toString(),
          start: start,
          list: op.attributes?['list'] as String?,
        ));
        text.clear();
        start = offset;
      } else {
        text.write(data[i]);
      }
    }
  }
  return out;
}

Document? _document(Note note) {
  try {
    return Document.fromJson(jsonDecode(note.contentJson) as List);
  } catch (_) {
    return null;
  }
}

/// Sarcinile dintr-o notiță (rândurile goale nu se numără).
List<NoteTask> tasksOf(Note note) {
  final doc = _document(note);
  if (doc == null) return const [];
  final out = <NoteTask>[];
  final lines = _lines(doc);
  for (var i = 0; i < lines.length; i++) {
    final l = lines[i];
    if (l.list != 'checked' && l.list != 'unchecked') continue;
    final p = parseTaskLine(l.text);
    if (p.title.replaceAll('￼', '').isEmpty) continue;
    out.add(
      NoteTask(
        note: note,
        line: i,
        raw: l.text,
        title: p.title,
        done: l.list == 'checked',
        due: p.due,
        important: p.important,
      ),
    );
  }
  return out;
}

/// Toate sarcinile: notițele blocate și cele din coș nu sunt citite.
/// Întâi nefăcutele, după termen, apoi cele importante.
List<NoteTask> allTasks(NotesStore store) {
  final tasks = [
    for (final n in store.activeNotes)
      if (!n.locked) ...tasksOf(n),
  ];
  final far = DateTime(9999);
  tasks.sort((a, b) {
    if (a.done != b.done) return a.done ? 1 : -1;
    final d = (a.due ?? far).compareTo(b.due ?? far);
    if (d != 0) return d;
    if (a.important != b.important) return a.important ? -1 : 1;
    return 0;
  });
  return tasks;
}

/// Schimbă un rând de sarcină. False dacă notița s-a modificat între timp.
Future<bool> updateTask(
  NotesStore store,
  NoteTask task, {
  bool? done,
  DateTime? due,
  bool clearDue = false,
  bool? important,
}) async {
  final note = store.note(task.note.id);
  if (note == null) return false;
  final doc = _document(note);
  if (doc == null) return false;
  final lines = _lines(doc);
  if (task.line >= lines.length || lines[task.line].text != task.raw) {
    return false;
  }
  final start = lines[task.line].start;
  var length = task.raw.length;

  if (due != null || clearDue || important != null) {
    // doar coada cu termenul și „!” se rescrie, ca stilul textului să rămână
    final suffix = composeTaskLine(
      '',
      clearDue ? null : due ?? task.due,
      important ?? task.important,
    );
    final cut = _tail.firstMatch(task.raw)?.start ?? task.raw.length;
    if (length > cut) doc.delete(start + cut, length - cut);
    length = cut;
    if (suffix.isNotEmpty) {
      doc.insert(start + cut, ' $suffix');
      length += suffix.length + 1;
    }
  }
  if (done != null) {
    doc.format(
      start + length,
      1,
      done ? Attribute.checked : Attribute.unchecked,
    );
  }
  _write(note, doc);
  await store.saveNote(note);
  return true;
}

const kTasksNoteTitle = 'Sarcini';

/// Sarcină nouă: un rând de bifat în notița „Sarcini” (creată la nevoie).
Future<void> addTask(
  NotesStore store,
  String title, {
  DateTime? due,
  bool important = false,
}) async {
  final found = store.activeNotes
      .where((n) => !n.locked && n.title.trim() == kTasksNoteTitle)
      .firstOrNull;
  final note = found ?? await store.createNote();
  if (found == null) note.title = kTasksNoteTitle;
  final doc = _document(note) ?? Document();
  final line = composeTaskLine(title, due, important);
  var at = doc.length - 1;
  final lines = _lines(doc);
  // ultimul rând gol se folosește, altfel rând nou
  if (lines.isNotEmpty && lines.last.text.isNotEmpty) {
    doc.insert(at, '\n');
    at++;
  }
  doc.insert(at, line);
  doc.format(at + line.length, 1, Attribute.unchecked);
  _write(note, doc);
  await store.saveNote(note);
}

void _write(Note note, Document doc) {
  note
    ..contentJson = jsonEncode(doc.toDelta().toJson())
    ..plainText = doc.toPlainText(const [AttachmentImageEmbedBuilder()]);
}
