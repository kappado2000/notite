import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../data/notes_store.dart';
import '../services/agenda.dart';
import '../widgets/agenda_list.dart';

/// Luna, cu sarcinile, mementourile și expirările pe zile.
class CalendarScreen extends StatefulWidget {
  const CalendarScreen({super.key});

  @override
  State<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends State<CalendarScreen> {
  DateTime _day = dayOf(DateTime.now());
  late DateTime _month = DateTime(_day.year, _day.month);
  bool _secrets = false;

  void _move(int by) => setState(() {
    _month = DateTime(_month.year, _month.month + by);
    _day = _month;
  });

  @override
  Widget build(BuildContext context) {
    final store = context.watch<NotesStore>();
    final scheme = Theme.of(context).colorScheme;
    final byDay = <DateTime, List<AgendaEntry>>{};
    for (final e in agenda(store, withSecrets: _secrets)) {
      (byDay[e.day] ??= []).add(e);
    }
    final today = dayOf(DateTime.now());
    // săptămâna începe luni
    final first = DateTime(_month.year, _month.month, 1 - (_month.weekday - 1));
    final title = DateFormat('LLLL yyyy', 'ro').format(_month);

    Widget cell(DateTime d) {
      final list = byDay[d] ?? const <AgendaEntry>[];
      final inMonth = d.month == _month.month;
      return Expanded(
        child: Padding(
          padding: const EdgeInsets.all(2),
          child: Material(
            color: d == _day
                ? scheme.primaryContainer
                : scheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(10),
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () => setState(() {
                _day = d;
                _month = DateTime(d.year, d.month);
              }),
              child: Container(
                height: 64,
                padding: const EdgeInsets.all(4),
                decoration: d == today
                    ? BoxDecoration(
                        border: Border.all(color: scheme.primary, width: 2),
                        borderRadius: BorderRadius.circular(10),
                      )
                    : null,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${d.day}',
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(
                        fontWeight: d == today ? FontWeight.w700 : null,
                        color: inMonth
                            ? scheme.onSurface
                            : scheme.onSurface.withValues(alpha: 0.35),
                      ),
                    ),
                    const Spacer(),
                    if (list.isNotEmpty)
                      Text(
                        list.length == 1
                            ? list.first.title
                            : '${list.length} lucruri',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          color: d.isBefore(today)
                              ? scheme.error
                              : scheme.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    final selected = byDay[_day] ?? const <AgendaEntry>[];
    return Scaffold(
      appBar: AppBar(title: const Text('Calendar')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 960),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 100),
            children: [
              Row(
                children: [
                  IconButton(
                    tooltip: 'Luna trecută',
                    icon: const Icon(Icons.chevron_left),
                    onPressed: () => _move(-1),
                  ),
                  Expanded(
                    child: Text(
                      '${title[0].toUpperCase()}${title.substring(1)}',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Luna următoare',
                    icon: const Icon(Icons.chevron_right),
                    onPressed: () => _move(1),
                  ),
                ],
              ),
              Row(
                children: [
                  for (final n in ['Lu', 'Ma', 'Mi', 'Jo', 'Vi', 'Sâ', 'Du'])
                    Expanded(
                      child: Text(
                        n,
                        textAlign: TextAlign.center,
                        style: TextStyle(color: scheme.onSurfaceVariant),
                      ),
                    ),
                ],
              ),
              for (var w = 0; w < 6; w++)
                Row(
                  children: [
                    for (var i = 0; i < 7; i++)
                      cell(
                        DateTime(
                          first.year,
                          first.month,
                          first.day + w * 7 + i,
                        ),
                      ),
                  ],
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 16, 8, 4),
                child: Text(
                  formatDay(_day),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              if (selected.isEmpty)
                const ListTile(title: Text('Nimic în ziua asta.')),
              for (final e in selected) AgendaTile(e),
              const SizedBox(height: 8),
              Center(
                child: SecretsReveal(
                  shown: _secrets,
                  onShow: () => setState(() => _secrets = true),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
