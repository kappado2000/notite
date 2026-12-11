import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/notes_store.dart';
import '../services/agenda.dart';
import '../services/tasks.dart';
import '../widgets/agenda_list.dart';
import '../widgets/note_actions.dart';

/// Toate rândurile de bifat din notițe, la un loc.
class TasksScreen extends StatefulWidget {
  const TasksScreen({super.key});

  @override
  State<TasksScreen> createState() => _TasksScreenState();
}

class _TasksScreenState extends State<TasksScreen> {
  final _new = TextEditingController();
  DateTime? _due;
  bool _important = false;
  bool _showDone = false;

  @override
  void dispose() {
    _new.dispose();
    super.dispose();
  }

  Future<DateTime?> _pickDate(DateTime? current) => showDatePicker(
    context: context,
    initialDate: current ?? DateTime.now(),
    firstDate: DateTime(2020),
    lastDate: DateTime(2100),
  );

  Future<void> _chooseDue() async {
    final d = await _pickDate(_due);
    if (d != null) setState(() => _due = d);
  }

  Future<void> _add() async {
    final title = _new.text.trim();
    if (title.isEmpty) return;
    final store = context.read<NotesStore>();
    final due = _due;
    final important = _important;
    _new.clear();
    setState(() {
      _due = null;
      _important = false;
    });
    await addTask(store, title, due: due, important: important);
  }

  Future<void> _change(Future<bool> Function() run) async {
    if (!await run() && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Notița s-a schimbat; încearcă din nou.')),
      );
    }
  }

  Widget _tile(NoteTask t) {
    final store = context.read<NotesStore>();
    final scheme = Theme.of(context).colorScheme;
    final overdue =
        !t.done && t.due != null && t.due!.isBefore(dayOf(DateTime.now()));
    return ListTile(
      leading: Checkbox(
        value: t.done,
        onChanged: (v) => _change(() => updateTask(store, t, done: v)),
      ),
      title: Text(
        t.title,
        style: t.done
            ? TextStyle(
                decoration: TextDecoration.lineThrough,
                color: scheme.onSurfaceVariant,
              )
            : null,
      ),
      subtitle: Text.rich(
        TextSpan(
          children: [
            if (t.due != null)
              TextSpan(
                text: '${formatDay(t.due!)} · ',
                style: overdue
                    ? TextStyle(
                        color: scheme.error,
                        fontWeight: FontWeight.w600,
                      )
                    : null,
              ),
            TextSpan(text: t.note.displayTitle),
          ],
        ),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: 'Termen',
            icon: Icon(
              t.due == null ? Icons.event_outlined : Icons.event,
              size: 20,
            ),
            onPressed: () async {
              final d = await _pickDate(t.due);
              if (d != null) _change(() => updateTask(store, t, due: d));
            },
          ),
          if (t.due != null)
            IconButton(
              tooltip: 'Fără termen',
              icon: const Icon(Icons.event_busy_outlined, size: 20),
              onPressed: () =>
                  _change(() => updateTask(store, t, clearDue: true)),
            ),
          IconButton(
            tooltip: 'Important',
            icon: Icon(
              t.important ? Icons.flag : Icons.outlined_flag,
              size: 20,
              color: t.important ? scheme.error : null,
            ),
            onPressed: () =>
                _change(() => updateTask(store, t, important: !t.important)),
          ),
        ],
      ),
      onTap: () => openNote(context, t.note),
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<NotesStore>();
    final tasks = allTasks(store);
    final today = dayOf(DateTime.now());
    final open = tasks.where((t) => !t.done).toList();
    final done = tasks.where((t) => t.done).toList();
    final groups = <String, List<NoteTask>>{
      'Întârziate': [
        for (final t in open)
          if (t.due != null && t.due!.isBefore(today)) t,
      ],
      'Astăzi': [
        for (final t in open)
          if (t.due == today) t,
      ],
      'Urmează': [
        for (final t in open)
          if (t.due != null && t.due!.isAfter(today)) t,
      ],
      'Fără termen': [
        for (final t in open)
          if (t.due == null) t,
      ],
    };
    return Scaffold(
      appBar: AppBar(title: const Text('Sarcini')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 860),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 100),
            children: [
              TextField(
                controller: _new,
                textCapitalization: TextCapitalization.sentences,
                onSubmitted: (_) => _add(),
                decoration: InputDecoration(
                  hintText: 'Sarcină nouă…',
                  prefixIcon: const Icon(Icons.add_task),
                  suffixIcon: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (MediaQuery.sizeOf(context).width < 600 &&
                          _due == null)
                        IconButton(
                          tooltip: 'Termen',
                          icon: const Icon(Icons.event_outlined),
                          onPressed: _chooseDue,
                        )
                      else
                        TextButton.icon(
                          icon: const Icon(Icons.event_outlined, size: 18),
                          label: Text(
                            _due == null ? 'Termen' : formatDay(_due!),
                          ),
                          onPressed: _chooseDue,
                        ),
                      IconButton(
                        tooltip: 'Important',
                        icon: Icon(
                          _important ? Icons.flag : Icons.outlined_flag,
                        ),
                        onPressed: () =>
                            setState(() => _important = !_important),
                      ),
                      IconButton(
                        tooltip: 'Adaugă',
                        icon: const Icon(Icons.check),
                        onPressed: _add,
                      ),
                    ],
                  ),
                ),
              ),
              if (open.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(32),
                  child: Text(
                    'Nimic de făcut. Rândurile de bifat din orice notiță '
                    'apar aici.',
                    textAlign: TextAlign.center,
                  ),
                ),
              for (final MapEntry(:key, :value) in groups.entries)
                if (value.isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 18, 16, 4),
                    child: Text(
                      '$key (${value.length})',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                  for (final t in value) _tile(t),
                ],
              if (done.isNotEmpty) ...[
                const SizedBox(height: 12),
                TextButton.icon(
                  icon: Icon(_showDone ? Icons.expand_less : Icons.expand_more),
                  label: Text('Făcute (${done.length})'),
                  onPressed: () => setState(() => _showDone = !_showDone),
                ),
                if (_showDone)
                  for (final t in done) _tile(t),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
