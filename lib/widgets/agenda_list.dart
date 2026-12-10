import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../data/notes_store.dart';
import '../screens/secrets/secret_detail_screen.dart';
import '../services/agenda.dart';
import 'identity_check.dart';
import 'note_actions.dart';

String formatDay(DateTime d) => DateFormat('d MMM yyyy', 'ro').format(d);

/// Rândul unei date din Calendar / Scadențe.
class AgendaTile extends StatelessWidget {
  const AgendaTile(this.entry, {super.key});

  final AgendaEntry entry;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final days = entry.day.difference(dayOf(DateTime.now())).inDays;
    final when = switch (days) {
      0 => 'azi',
      1 => 'mâine',
      -1 => 'ieri',
      < 0 => 'acum ${-days} zile',
      _ => 'în $days zile',
    };
    final color = days < 0
        ? scheme.error
        : days <= 30
        ? Colors.orange.shade800
        : scheme.primary;
    return ListTile(
      leading: Icon(switch (entry.kind) {
        AgendaKind.task => Icons.check_circle_outline,
        AgendaKind.reminder => Icons.alarm,
        AgendaKind.secret => Icons.shield_outlined,
      }, color: color),
      title: Text(entry.title),
      subtitle: Text(
        '${formatDay(entry.day)} · ${entry.detail}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Text(
        when,
        style: TextStyle(color: color, fontWeight: FontWeight.w600),
      ),
      onTap: () {
        final id = entry.noteId;
        if (id != null) {
          final note = context.read<NotesStore>().note(id);
          if (note != null) openNote(context, note);
        } else if (entry.secret case final item?) {
          Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => SecretDetailScreen(id: item.id)),
          );
        }
      },
    );
  }
}

/// Expirările din Parole apar abia după confirmarea identității.
class SecretsReveal extends StatelessWidget {
  const SecretsReveal({super.key, required this.shown, required this.onShow});

  final bool shown;
  final VoidCallback onShow;

  @override
  Widget build(BuildContext context) {
    if (shown) return const SizedBox.shrink();
    return OutlinedButton.icon(
      icon: const Icon(Icons.lock_outline, size: 18),
      label: const Text('Arată și expirările din Parole'),
      onPressed: () async {
        if (await confirmIdentity(
          context,
          reason: 'Arată expirările din Parole',
        )) {
          onShow();
        }
      },
    );
  }
}
