import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/notes_store.dart';
import '../services/agenda.dart';
import '../widgets/agenda_list.dart';

/// Ce expiră sau are termen: acte, carduri, abonamente, sarcini, mementouri.
class DeadlinesScreen extends StatefulWidget {
  const DeadlinesScreen({super.key});

  @override
  State<DeadlinesScreen> createState() => _DeadlinesScreenState();
}

class _DeadlinesScreenState extends State<DeadlinesScreen> {
  bool _secrets = false;

  @override
  Widget build(BuildContext context) {
    final store = context.watch<NotesStore>();
    final entries = agenda(store, withSecrets: _secrets);
    final today = dayOf(DateTime.now());
    int days(AgendaEntry e) => e.day.difference(today).inDays;
    final groups = <String, List<AgendaEntry>>{
      'Depășite': entries.where((e) => days(e) < 0).toList(),
      'În următoarele 30 de zile': entries
          .where((e) => days(e) >= 0 && days(e) <= 30)
          .toList(),
      'Mai târziu': entries.where((e) => days(e) > 30).toList(),
    };
    return Scaffold(
      appBar: AppBar(title: const Text('Scadențe')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 860),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 100),
            children: [
              Center(
                child: SecretsReveal(
                  shown: _secrets,
                  onShow: () => setState(() => _secrets = true),
                ),
              ),
              if (entries.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(32),
                  child: Text(
                    'Nicio scadență. Pune un termen la o sarcină (ex. RCA, '
                    'ITP) sau o dată de expirare la un act ori card din Parole.',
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
                  for (final e in value) AgendaTile(e),
                ],
            ],
          ),
        ),
      ),
    );
  }
}
