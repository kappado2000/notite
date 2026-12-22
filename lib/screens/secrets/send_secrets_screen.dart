import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/notes_store.dart';
import '../../models/secret_item.dart';
import '../../services/file_opener.dart';
import '../../services/secrets_transfer.dart';
import '../../widgets/pickers.dart';

/// Parola de transfer: scrisă de două ori, minim [SecretsTransfer.minPasswordLength].
Future<String?> askTransferPassword(
  BuildContext context, {
  required String title,
  required String text,
  bool confirm = false,
}) {
  final a = TextEditingController();
  final b = TextEditingController();
  String? err;
  var visible = false;
  return showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) {
        final eye = IconButton(
          icon: Icon(visible ? Icons.visibility_off : Icons.visibility),
          tooltip: visible ? 'Ascunde parola' : 'Arată parola',
          onPressed: () => setS(() => visible = !visible),
        );
        return AlertDialog(
          icon: const Icon(Icons.vpn_key_outlined),
          title: Text(title),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(text),
                const SizedBox(height: 12),
                TextField(
                  controller: a,
                  obscureText: !visible,
                  autocorrect: false,
                  decoration: InputDecoration(
                    labelText: 'Parola de transfer',
                    suffixIcon: eye,
                  ),
                ),
                if (confirm)
                  TextField(
                    controller: b,
                    obscureText: !visible,
                    autocorrect: false,
                    decoration: InputDecoration(
                      labelText: 'Repetă parola',
                      suffixIcon: eye,
                    ),
                  ),
                if (err != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      err!,
                      style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                    ),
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
              onPressed: () {
                if (confirm &&
                    a.text.length < SecretsTransfer.minPasswordLength) {
                  setS(
                    () => err =
                        'Minim ${SecretsTransfer.minPasswordLength} caractere.',
                  );
                } else if (confirm && a.text != b.text) {
                  setS(() => err = 'Parolele nu sunt la fel.');
                } else if (a.text.isEmpty) {
                  setS(() => err = 'Scrie parola.');
                } else {
                  Navigator.pop(ctx, a.text);
                }
              },
              child: const Text('Continuă'),
            ),
          ],
        );
      },
    ),
  );
}

/// Alegi parolele pe care le trimiți în contul altcuiva (ex. soția); ies
/// într-un fișier criptat cu o parolă de transfer.
class SendSecretsScreen extends StatefulWidget {
  const SendSecretsScreen({super.key});

  @override
  State<SendSecretsScreen> createState() => _SendSecretsScreenState();
}

class _SendSecretsScreenState extends State<SendSecretsScreen> {
  static const _newPerson = '\u0000nou';
  static const _noName = '\u0000fara-nume';

  final _picked = <String>{};
  final _search = TextEditingController();
  String _q = '';
  bool _busy = false;

  /// Cui trimitem (null = fără nume: nu se ține minte ce s-a trimis).
  String? _to;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _chooseRecipient(first: true),
    );
  }

  /// „Pentru cine trimiți?”; dacă i-ai mai trimis și s-au schimbat parole
  /// de atunci, întreabă dacă trimiți doar pe acelea și le bifează.
  Future<void> _chooseRecipient({bool first = false}) async {
    final store = context.read<NotesStore>();
    final known = SecretsTransfer.recipients(store.allSecrets);
    var choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Pentru cine trimiți?'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final n in known)
                ListTile(
                  leading: const Icon(Icons.person_outline),
                  title: Text(n),
                  onTap: () => Navigator.pop(ctx, n),
                ),
              ListTile(
                leading: const Icon(Icons.person_add_alt_outlined),
                title: const Text('Altcineva…'),
                onTap: () => Navigator.pop(ctx, _newPerson),
              ),
              ListTile(
                leading: const Icon(Icons.visibility_off_outlined),
                title: const Text('Fără nume'),
                subtitle: const Text('Nu ține minte ce ai trimis.'),
                onTap: () => Navigator.pop(ctx, _noName),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted) return;
    if (choice == null) {
      if (first) Navigator.pop(context);
      return;
    }
    if (choice == _newPerson) {
      final name = await promptText(
        context,
        title: 'Numele persoanei',
        hint: 'ex. Moni, Tata',
        action: 'Continuă',
      );
      if (!mounted) return;
      if (name == null) {
        if (first) Navigator.pop(context);
        return;
      }
      final typed = name.trim();
      // „moni” și „Moni” sunt aceeași persoană
      choice = known.firstWhere(
        (k) => k.toLowerCase() == typed.toLowerCase(),
        orElse: () => typed,
      );
    }
    final to = choice == _noName ? null : choice;
    setState(() {
      _to = to;
      _picked.clear();
    });
    if (to == null) return;
    final changed = [
      for (final i in store.allSecrets)
        if (SecretsTransfer.statusFor(i, to) == SentStatus.changed) i,
    ];
    if (changed.isEmpty) return;
    final names = changed.take(3).map((i) => i.displayTitle).join(', ');
    final onlyChanged = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.sync_outlined),
        title: Text('Ce s-a schimbat pentru $to'),
        content: Text(
          'I-ai mai trimis parole lui $to, iar ${changed.length} '
          '${changed.length == 1 ? 'cont s-a schimbat' : 'conturi s-au schimbat'}'
          ' de atunci ($names${changed.length > 3 ? '…' : ''}).\n\n'
          'Trimiți doar ce s-a schimbat? Le bifez eu. Conturile noi le alegi '
          'tu din listă.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Aleg eu'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Doar cele schimbate'),
          ),
        ],
      ),
    );
    if (onlyChanged == true && mounted) {
      setState(() => _picked.addAll(changed.map((i) => i.id)));
    }
  }

  int _rank(SecretItem i) {
    final to = _to;
    if (to == null) return 1;
    return switch (SecretsTransfer.statusFor(i, to)) {
      SentStatus.changed => 0,
      SentStatus.never => 1,
      SentStatus.same => 2,
    };
  }

  List<SecretItem> _visible(NotesStore store) {
    final q = _q.trim().toLowerCase();
    final list =
        store.allSecrets.where((i) {
          if (q.isEmpty) return true;
          return '${i.displayTitle} ${i.username} ${i.url}'
              .toLowerCase()
              .contains(q);
        }).toList()..sort((a, b) {
          final r = _rank(a).compareTo(_rank(b));
          if (r != 0) return r;
          return a.displayTitle.toLowerCase().compareTo(
            b.displayTitle.toLowerCase(),
          );
        });
    return list;
  }

  Future<void> _send(NotesStore store) async {
    final messenger = ScaffoldMessenger.of(context);
    final pass = await askTransferPassword(
      context,
      title: 'Parola de transfer',
      text:
          'Fișierul se criptează cu o parolă pe care o alegi acum. Spune-i-o '
          'persoanei pe altă cale decât fișierul (vorbit, nu în același '
          'mesaj).',
      confirm: true,
    );
    if (pass == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final items = [
        for (final i in store.allSecrets)
          if (_picked.contains(i.id)) i,
      ];
      final bytes = await SecretsTransfer.build(items, pass);
      await FileOpener.share(
        SecretsTransfer.fileName(),
        'application/octet-stream',
        bytes,
      );
      // ține minte ce i-ai trimis, ca data viitoare să vezi ce s-a schimbat
      final to = _to;
      if (to != null) {
        SecretsTransfer.markSent(items, to);
        for (final i in items) {
          await store.saveSecret(i);
        }
        messenger.showSnackBar(
          SnackBar(content: Text('Am ținut minte ce i-ai trimis lui $to.')),
        );
      }
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Nu a reușit: $e')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<NotesStore>();
    final list = _visible(store);
    return Scaffold(
      appBar: AppBar(
        title: Text(_to == null ? 'Trimite parole' : 'Trimite lui $_to'),
        actions: [
          IconButton(
            tooltip: 'Schimbă destinatarul',
            icon: const Icon(Icons.person_outline),
            onPressed: _chooseRecipient,
          ),
          TextButton(
            onPressed: () => setState(() {
              final ids = list.map((i) => i.id);
              if (ids.every(_picked.contains)) {
                _picked.removeAll(ids);
              } else {
                _picked.addAll(ids);
              }
            }),
            child: const Text('Toate / niciuna'),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: TextField(
              controller: _search,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Caută',
              ),
              onChanged: (v) => setState(() => _q = v),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: Text(
              'Bifează ce trimiți. Fișierul e criptat și se deschide în '
              'contul ei, cu parola de transfer. Aplicația ține minte ce i-ai '
              'trimis: la următoarea trimitere, conturile cu parola schimbată '
              'apar primele.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          Expanded(
            child: ListView.builder(
              itemCount: list.length,
              itemBuilder: (_, n) {
                final i = list[n];
                final to = _to;
                final status = to == null
                    ? SentStatus.never
                    : SecretsTransfer.statusFor(i, to);
                final scheme = Theme.of(context).colorScheme;
                return CheckboxListTile(
                  value: _picked.contains(i.id),
                  secondary: Icon(i.type.icon),
                  title: Text(i.displayTitle),
                  subtitle: Text.rich(
                    TextSpan(
                      text: i.username.isNotEmpty ? i.username : i.type.label,
                      children: [
                        if (status == SentStatus.changed)
                          TextSpan(
                            text: ' · schimbată de la ultima trimitere',
                            style: TextStyle(
                              color: scheme.tertiary,
                              fontWeight: FontWeight.w600,
                            ),
                          )
                        else if (status == SentStatus.same)
                          TextSpan(
                            text: ' · trimisă, neschimbată',
                            style: TextStyle(color: scheme.outline),
                          ),
                      ],
                    ),
                  ),
                  onChanged: (v) => setState(
                    () => v == true ? _picked.add(i.id) : _picked.remove(i.id),
                  ),
                );
              },
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: FilledButton.icon(
            icon: const Icon(Icons.ios_share),
            onPressed: _picked.isEmpty || _busy ? null : () => _send(store),
            label: Text(
              _picked.isEmpty
                  ? 'Alege parolele'
                  : 'Trimite ${_picked.length} '
                        '${_picked.length == 1 ? 'intrare' : 'intrări'}',
            ),
          ),
        ),
      ),
    );
  }
}
