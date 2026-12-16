import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/notes_store.dart';
import '../../models/secret_item.dart';
import '../../services/file_opener.dart';
import '../../services/secrets_transfer.dart';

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
  final _picked = <String>{};
  final _search = TextEditingController();
  String _q = '';
  bool _busy = false;

  List<SecretItem> _visible(NotesStore store) {
    final q = _q.trim().toLowerCase();
    final list =
        store.allSecrets.where((i) {
          if (q.isEmpty) return true;
          return '${i.displayTitle} ${i.username} ${i.url}'
              .toLowerCase()
              .contains(q);
        }).toList()..sort(
          (a, b) => a.displayTitle.toLowerCase().compareTo(
            b.displayTitle.toLowerCase(),
          ),
        );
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
        title: const Text('Trimite parole'),
        actions: [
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
              'contul ei, cu parola de transfer. Se copiază o singură dată: '
              'schimbările de după nu ajung singure.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          Expanded(
            child: ListView.builder(
              itemCount: list.length,
              itemBuilder: (_, n) {
                final i = list[n];
                return CheckboxListTile(
                  value: _picked.contains(i.id),
                  secondary: Icon(i.type.icon),
                  title: Text(i.displayTitle),
                  subtitle: Text(
                    i.username.isNotEmpty ? i.username : i.type.label,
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
