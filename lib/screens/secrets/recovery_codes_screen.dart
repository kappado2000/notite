import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/app_settings.dart';
import '../../data/notes_store.dart';
import '../../models/secret_item.dart';
import '../../services/file_opener.dart';
import '../../services/recovery_codes.dart';
import '../../utils/format.dart';
import 'secret_detail_screen.dart';
import 'secret_edit_screen.dart';
import 'secret_widgets.dart';

/// „Coduri de rezervă”: toate conturile cu 2FA și codurile lor de
/// recuperare, mereu la zi; exportul pe hârtie (PDF) și semnalul când foaia
/// printată nu mai e la zi.
class RecoveryCodesScreen extends StatefulWidget {
  const RecoveryCodesScreen({super.key});

  @override
  State<RecoveryCodesScreen> createState() => _RecoveryCodesScreenState();
}

class _RecoveryCodesScreenState extends State<RecoveryCodesScreen> {
  bool _shown = false;
  bool _checkedNotes = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_checkedNotes) return;
    _checkedNotes = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _moveFromNotes());
  }

  /// Codurile scrise până acum în „Notițe” trec, cu acordul tău, în câmpul
  /// lor („Coduri de rezervă 2FA”).
  Future<void> _moveFromNotes() async {
    final store = context.read<NotesStore>();
    final found = [
      for (final i in RecoveryCodes.accounts(store.secrets))
        if (i.recoveryCodes.trim().isEmpty)
          if (RecoveryCodes.fromNotes(i.notes) case final r?) (i, r),
    ];
    if (found.isEmpty || !mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Coduri găsite în notițe'),
        content: SingleChildScrollView(
          child: Text(
            'Am găsit coduri de rezervă scrise în notițele '
            '${found.length == 1 ? 'unui cont' : 'a ${found.length} conturi'}:\n\n'
            '${found.map((f) => '• ${f.$1.displayTitle}${f.$1.username.isEmpty ? '' : ' (${f.$1.username})'} – ${RecoveryCodes.lines(f.$2.codes).length} coduri').join('\n')}\n\n'
            'Le mut în câmpul „Coduri de rezervă 2FA”? Restul notițelor rămâne '
            'neschimbat.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Nu acum'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Mută-le'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    for (final (i, r) in found) {
      final current = store.secret(i.id);
      if (current == null) continue;
      await store.saveSecret(
        current.copy()
          ..recoveryCodes = r.codes
          ..notes = r.notes,
      );
    }
  }

  Future<void> _export(List<SecretItem> accounts) async {
    final settings = context.read<AppSettings>();
    final messenger = ScaffoldMessenger.of(context);
    Widget opt(BuildContext ctx, String k, IconData icon, String t, String s) =>
        ListTile(
          leading: Icon(icon),
          title: Text(t),
          subtitle: Text(s),
          onTap: () => Navigator.pop(ctx, k),
        );
    final kind = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text(
                  'Toate cheile și codurile de recuperare, într-un fișier '
                  'NECRIPTAT. Printează-l sau păstrează-l într-un loc sigur, '
                  'apoi șterge-l de pe dispozitiv (și din Descărcări / coș).',
                ),
              ),
              opt(
                ctx,
                'pdf',
                Icons.picture_as_pdf_outlined,
                'PDF',
                'Foaie gata de printat, cu căsuțe de bifat',
              ),
              opt(
                ctx,
                'docx',
                Icons.description_outlined,
                'Word (.docx)',
                'Document de păstrat sau de modificat',
              ),
              opt(
                ctx,
                'xlsx',
                Icons.table_chart_outlined,
                'Excel (.xlsx)',
                'Tabel: cont, utilizator, site, tip, cod, folosit',
              ),
              opt(
                ctx,
                'txt',
                Icons.notes,
                'Text (.txt)',
                'Fișier simplu, se deschide oriunde',
              ),
            ],
          ),
        ),
      ),
    );
    if (kind == null) return;
    const name = 'Recuperare-2FA';
    try {
      final open = kIsWeb ? FileOpener.open : FileOpener.share;
      switch (kind) {
        case 'pdf':
          await open(
            '$name.pdf',
            'application/pdf',
            await RecoveryCodes.pdf(accounts),
          );
        case 'docx':
          await open(
            '$name.docx',
            'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
            RecoveryCodes.docx(accounts),
          );
        case 'xlsx':
          await open(
            '$name.xlsx',
            'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
            RecoveryCodes.xlsx(accounts),
          );
        default:
          await open(
            '$name.txt',
            'text/plain',
            utf8.encode(RecoveryCodes.text(accounts)),
          );
      }
      settings.markRecoveryExport(RecoveryCodes.fingerprint(accounts));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Exportul a eșuat: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<NotesStore>();
    final settings = context.watch<AppSettings>();
    final scheme = Theme.of(context).colorScheme;
    final accounts = RecoveryCodes.accounts(store.secrets);
    bool has(SecretItem i) => i.recoveryCodes.trim().isNotEmpty;
    final keys = [
      for (final i in accounts)
        if (has(i) && RecoveryCodes.isKey(i.recoveryCodes)) i,
    ];
    final codes = [
      for (final i in accounts)
        if (has(i) && !RecoveryCodes.isKey(i.recoveryCodes)) i,
    ];
    final without = [
      for (final i in accounts)
        if (!has(i)) i,
    ];
    final lastAt = settings.recoveryExportAt;
    final stale =
        accounts.isNotEmpty &&
        settings.recoveryExportHash != RecoveryCodes.fingerprint(accounts);
    Widget header(String t) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Text(
        t,
        style: Theme.of(context).textTheme.titleSmall
            ?.copyWith(color: scheme.primary),
      ),
    );
    return Scaffold(
      appBar: AppBar(
        title: const Text('Recuperare'),
        actions: [
          IconButton(
            tooltip: _shown ? 'Ascunde' : 'Arată',
            icon: Icon(
              _shown
                  ? Icons.visibility_off_outlined
                  : Icons.visibility_outlined,
            ),
            onPressed: () => setState(() => _shown = !_shown),
          ),
          IconButton(
            tooltip: 'Exportă (PDF, Word, Excel, text)',
            icon: const Icon(Icons.ios_share),
            onPressed: accounts.isEmpty ? null : () => _export(accounts),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          Card(
            margin: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            color: stale ? scheme.tertiaryContainer : null,
            child: ListTile(
              leading: Icon(
                stale ? Icons.print_outlined : Icons.check_circle_outline,
              ),
              title: Text(
                '${keys.length} chei de recuperare · ${codes.length} conturi '
                'cu coduri de rezervă',
              ),
              subtitle: Text(
                lastAt == null
                    ? 'Nu ai exportat încă documentul.'
                    : stale
                    ? 'S-au schimbat de la ultimul export '
                          '(${formatShortDate(lastAt)}). Exportă din nou.'
                    : 'Documentul exportat pe ${formatShortDate(lastAt)} e '
                          'la zi.',
              ),
              trailing: accounts.isEmpty
                  ? null
                  : FilledButton.tonal(
                      onPressed: () => _export(accounts),
                      child: const Text('Exportă'),
                    ),
            ),
          ),
          if (accounts.isEmpty)
            const Padding(
              padding: EdgeInsets.all(32),
              child: Text(
                'Niciun cont cu 2FA încă. Codurile de rezervă sau cheia de '
                'recuperare le primești de la site când activezi verificarea '
                'în doi pași.',
                textAlign: TextAlign.center,
              ),
            ),
          if (keys.isNotEmpty) ...[
            header('Chei de recuperare'),
            for (final i in keys) _row(i),
          ],
          if (codes.isNotEmpty) ...[
            header('Coduri de rezervă'),
            for (final i in codes) _row(i),
          ],
          if (without.isNotEmpty) ...[
            header('Fără chei sau coduri salvate'),
            for (final i in without) _row(i),
          ],
        ],
      ),
    );
  }

  Widget _row(SecretItem i) {
    final scheme = Theme.of(context).colorScheme;
    final raw = i.recoveryCodes;
    final entries = RecoveryCodes.entries(raw);
    final sub = i.username;
    if (entries.isEmpty) {
      return ListTile(
        leading: SecretAvatar(item: i),
        title: Text(i.displayTitle),
        subtitle: Text.rich(
          TextSpan(
            children: [
              if (sub.isNotEmpty) TextSpan(text: '$sub\n'),
              TextSpan(
                text: 'Nimic salvat – atinge ca să adaugi codurile sau cheia',
                style: TextStyle(color: scheme.error),
              ),
            ],
          ),
        ),
        isThreeLine: sub.isNotEmpty,
        trailing: const Icon(Icons.edit_outlined),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => SecretEditScreen(item: i.copy())),
        ),
      );
    }
    final low = RecoveryCodes.runningLow(raw);
    return ListTile(
      leading: SecretAvatar(item: i),
      title: Text(i.displayTitle),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (sub.isNotEmpty) Text(sub),
          if (low)
            Text(
              'Mai ai ${RecoveryCodes.unused(raw)} coduri bune – generează '
              'altele pe site',
              style: TextStyle(color: scheme.error),
            ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 14,
            runSpacing: 2,
            children: [
              for (final e in entries)
                Text(
                  _shown ? e.code : '•' * e.code.length.clamp(4, 10),
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 14,
                    decoration: e.used ? TextDecoration.lineThrough : null,
                    color: e.used ? scheme.outline : null,
                  ),
                ),
            ],
          ),
        ],
      ),
      trailing: IconButton(
        tooltip: RecoveryCodes.isKey(raw)
            ? 'Copiază cheia'
            : 'Copiază codurile',
        icon: const Icon(Icons.copy),
        onPressed: () => copyValue(
          context,
          [
            for (final e in entries)
              if (!e.used) e.code,
          ].join('\n'),
          secret: true,
          what: RecoveryCodes.isKey(raw) ? 'Cheie copiată' : 'Coduri copiate',
        ),
      ),
      onTap: () => Navigator.of(
        context,
      ).push(MaterialPageRoute(builder: (_) => SecretDetailScreen(id: i.id))),
    );
  }
}
