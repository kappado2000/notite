import 'package:flutter/material.dart';

import '../data/notes_store.dart';
import '../models/secret_item.dart';
import '../services/sensitive_data.dart';

/// Anunțul din notiță: „conține un card” + mutare în Parole.
class SensitiveBanner extends StatelessWidget {
  const SensitiveBanner({
    super.key,
    required this.hits,
    required this.onMove,
    required this.onIgnore,
  });

  final List<SensitiveHit> hits;
  final VoidCallback onMove;
  final VoidCallback onIgnore;

  String get _what {
    final cards = hits.where((h) => h.kind == SensitiveKind.card).length;
    final passwords = hits.length - cards;
    return [
      if (cards == 1) 'un card bancar',
      if (cards > 1) '$cards carduri bancare',
      if (passwords == 1) 'o parolă',
      if (passwords > 1) '$passwords parole',
    ].join(' și ');
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 4),
      decoration: BoxDecoration(
        color: scheme.tertiaryContainer,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.shield_outlined, color: scheme.onTertiaryContainer),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Notița conține $_what la vedere.',
                  style: TextStyle(color: scheme.onTertiaryContainer),
                ),
              ),
            ],
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(onPressed: onIgnore, child: const Text('Ignoră')),
              const SizedBox(width: 4),
              FilledButton(
                onPressed: onMove,
                child: const Text('Mută în Parole'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Ce se mută și dacă se ascunde în notiță. Null = renunțat.
Future<({List<SensitiveHit> hits, bool mask})?> chooseSensitive(
  BuildContext context,
  List<SensitiveHit> hits,
) {
  final chosen = {...hits};
  var mask = true;
  return showModalBottomSheet<({List<SensitiveHit> hits, bool mask})>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text(
                  'Mută în Parole',
                  style: Theme.of(ctx).textTheme.titleLarge,
                ),
              ),
              for (final h in hits)
                CheckboxListTile(
                  value: chosen.contains(h),
                  secondary: Icon(
                    h.kind == SensitiveKind.card
                        ? Icons.credit_card
                        : Icons.key_outlined,
                  ),
                  title: Text(h.summary),
                  onChanged: (v) => setState(
                    () => v == true ? chosen.add(h) : chosen.remove(h),
                  ),
                ),
              const Divider(),
              SwitchListTile(
                value: mask,
                title: const Text('Ascunde în notiță'),
                subtitle: const Text(
                  'Rămân doar ultimele 4 cifre; restul se vede în Parole.',
                ),
                onChanged: (v) => setState(() => mask = v),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: chosen.isEmpty
                        ? null
                        : () => Navigator.pop(ctx, (
                            hits: [
                              for (final h in hits)
                                if (chosen.contains(h)) h,
                            ],
                            mask: mask,
                          )),
                    child: const Text('Mută'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Salvează în Parole. Ce există deja nu se dublează (se completează doar
/// câmpurile goale); date diferite ajung într-o intrare nouă.
Future<void> saveSensitive(
  NotesStore store,
  List<SensitiveHit> hits,
  String noteTitle,
) async {
  bool fits(String have, String found) =>
      found.isEmpty || have.isEmpty || have == found;
  for (final h in hits) {
    final from = 'Mutat din notița „$noteTitle”.';
    if (h.kind == SensitiveKind.card) {
      final digits = h.cardNumber.replaceAll(' ', '');
      final old = store.allSecrets
          .where(
            (i) =>
                i.type == SecretType.card &&
                i.cardNumber.replaceAll(RegExp(r'\D'), '') == digits &&
                fits(i.cardExpiry, h.expiry) &&
                fits(i.cardCvv, h.cvv),
          )
          .firstOrNull;
      final item = old ?? store.newSecret(SecretType.card);
      if (old == null) {
        item
          ..title = h.label.isNotEmpty ? h.label : noteTitle
          ..cardNumber = h.cardNumber
          ..notes = from;
      }
      if (item.cardExpiry.isEmpty) item.cardExpiry = h.expiry;
      if (item.cardCvv.isEmpty) item.cardCvv = h.cvv;
      await store.saveSecret(item);
    } else {
      final exists = store.allSecrets.any(
        (i) =>
            i.type == SecretType.login &&
            i.password == h.password &&
            i.username == h.username,
      );
      if (exists) continue;
      await store.saveSecret(
        store.newSecret(SecretType.login)
          ..title = noteTitle
          ..username = h.username
          ..password = h.password
          ..notes = from,
      );
    }
  }
}
