import 'package:flutter/material.dart';

import '../../services/secrets_transfer.dart';

/// Ce a ales cel care primește: indicii din [TransferResult.updates] și din
/// [TransferResult.items].
class ImportChoice {
  ImportChoice(this.updates, this.news);
  final Set<int> updates;
  final Set<int> news;
}

/// „Parole primite”: conturile la care expeditorul a schimbat parola și
/// conturile noi, toate bifate; le poți debifa pe cele pe care nu le vrei.
Future<ImportChoice?> askImportChoice(BuildContext context, TransferResult r) {
  final updates = {for (var n = 0; n < r.updates.length; n++) n};
  final news = {for (var n = 0; n < r.items.length; n++) n};
  return showDialog<ImportChoice>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) {
        final total = updates.length + news.length;
        final textTheme = Theme.of(ctx).textTheme;
        return AlertDialog(
          icon: const Icon(Icons.download_done_outlined),
          title: const Text('Parole primite'),
          content: SizedBox(
            width: double.maxFinite,
            child: ListView(
              shrinkWrap: true,
              children: [
                if (r.updates.isNotEmpty) ...[
                  Text(
                    'Parole schimbate (${r.updates.length})',
                    style: textTheme.titleSmall,
                  ),
                  Text(
                    'Au deja la tine; parola nouă o înlocuiește pe cea veche, '
                    'iar cea veche rămâne la „Parole anterioare”.',
                    style: textTheme.bodySmall,
                  ),
                  for (var n = 0; n < r.updates.length; n++)
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      value: updates.contains(n),
                      title: Text(r.updates[n].existing.displayTitle),
                      subtitle: r.updates[n].existing.username.isEmpty
                          ? null
                          : Text(r.updates[n].existing.username),
                      onChanged: (v) => setS(
                        () => v == true ? updates.add(n) : updates.remove(n),
                      ),
                    ),
                  const SizedBox(height: 8),
                ],
                if (r.items.isNotEmpty) ...[
                  Text(
                    'Conturi noi (${r.items.length})',
                    style: textTheme.titleSmall,
                  ),
                  for (var n = 0; n < r.items.length; n++)
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      value: news.contains(n),
                      title: Text(r.items[n].displayTitle),
                      subtitle: r.items[n].username.isEmpty
                          ? null
                          : Text(r.items[n].username),
                      onChanged: (v) =>
                          setS(() => v == true ? news.add(n) : news.remove(n)),
                    ),
                ],
                if (r.skipped > 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      '${r.skipped} erau deja la tine, neschimbate.',
                      style: textTheme.bodySmall,
                    ),
                  ),
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text('După import, șterge fișierul primit.'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Anulează'),
            ),
            FilledButton(
              onPressed: total == 0
                  ? null
                  : () => Navigator.pop(ctx, ImportChoice(updates, news)),
              child: Text('Importă $total'),
            ),
          ],
        );
      },
    ),
  );
}
