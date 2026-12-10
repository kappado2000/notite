import '../data/notes_store.dart';
import '../models/secret_item.dart';
import 'tasks.dart';

enum AgendaKind { task, reminder, secret }

/// Ceva cu dată: sarcină, memento sau expirare din Parole.
class AgendaEntry {
  const AgendaEntry({
    required this.day,
    required this.title,
    required this.kind,
    this.detail = '',
    this.noteId,
    this.secret,
  });

  final DateTime day;
  final String title;
  final String detail;
  final AgendaKind kind;
  final String? noteId;
  final SecretItem? secret;
}

DateTime dayOf(DateTime d) => DateTime(d.year, d.month, d.day);

/// Tot ce are dată, în ordine. Expirările din Parole intră doar cu
/// [withSecrets] (după ce utilizatorul a confirmat că e el).
List<AgendaEntry> agenda(NotesStore store, {bool withSecrets = false}) {
  final out = <AgendaEntry>[
    for (final t in allTasks(store))
      if (!t.done && t.due != null)
        AgendaEntry(
          day: t.due!,
          title: t.title,
          detail: t.note.displayTitle,
          kind: AgendaKind.task,
          noteId: t.note.id,
        ),
    for (final n in store.reminderNotes)
      if (!n.reminderDone)
        AgendaEntry(
          day: dayOf(n.reminderAt!),
          title: n.displayTitle,
          detail: 'Memento',
          kind: AgendaKind.reminder,
          noteId: n.id,
        ),
    if (withSecrets)
      for (final i in store.allSecrets)
        if (i.expiresOn case final date?)
          AgendaEntry(
            day: dayOf(date),
            title: i.displayTitle,
            detail: switch (i.type) {
              SecretType.card => 'Card care expiră',
              SecretType.identity => 'Act care expiră',
              SecretType.subscription => 'Reînnoire abonament',
              _ => 'Expiră',
            },
            kind: AgendaKind.secret,
            secret: i,
          ),
  ];
  out.sort((a, b) => a.day.compareTo(b.day));
  return out;
}
