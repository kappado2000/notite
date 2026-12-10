// Piesele paginii „Acasă” pe ecrane late (PC, tabletă): imaginea de sus,
// notițele recente ca niște foi colorate și blocul de scris repede.
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../data/notes_store.dart';
import '../models/note.dart';
import '../theme.dart';
import '../utils/format.dart';
import 'note_actions.dart';

/// Momentul zilei: dă culorile imaginii și salutul.
enum DayPart {
  morning('Bună dimineața'),
  day('Bună ziua'),
  evening('Bună seara');

  const DayPart(this.greeting);
  final String greeting;

  static DayPart of(DateTime t) => t.hour >= 5 && t.hour < 11
      ? morning
      : t.hour >= 11 && t.hour < 18
      ? day
      : evening;
}

/// Imaginea de sus: cafea la fereastră, cu salutul și data peste ea.
/// (Generată local cu Studio AI.)
class CoffeeBanner extends StatelessWidget {
  const CoffeeBanner({super.key, required this.actions});

  /// Butoanele din colțul din dreapta sus.
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final part = DayPart.of(now);
    final date = DateFormat('EEEE, d MMMM y', 'ro').format(now);
    const shadow = [Shadow(color: Colors.black54, blurRadius: 10)];
    return ClipRRect(
      borderRadius: BorderRadius.circular(28),
      child: SizedBox(
        height: 330,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // ceașca e în partea de jos a pozei
            Image.asset(
              'assets/banner/cafea.jpg',
              fit: BoxFit.cover,
              alignment: const Alignment(0, 0.7),
              filterQuality: FilterQuality.medium,
            ),
            // umbră în stânga, ca scrisul să se citească
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [Color(0xB3140C06), Color(0x00140C06)],
                  stops: [0, 0.55],
                ),
              ),
            ),
            Positioned(
              left: 32,
              top: 34,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    part.greeting,
                    style: const TextStyle(
                      fontSize: 38,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                      shadows: shadow,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${date[0].toUpperCase()}${date.substring(1)}',
                    style: const TextStyle(
                      fontSize: 17,
                      color: Colors.white,
                      shadows: shadow,
                    ),
                  ),
                ],
              ),
            ),
            Positioned(
              right: 12,
              top: 12,
              child: Material(
                color: Colors.white.withValues(alpha: 0.85),
                borderRadius: BorderRadius.circular(24),
                child: IconTheme(
                  data: const IconThemeData(color: Color(0xFF3B2A20)),
                  child: Row(mainAxisSize: MainAxisSize.min, children: actions),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Ultimele notițe, ca niște foi colorate în nuanța carnetului lor.
class RecentNotes extends StatefulWidget {
  const RecentNotes({super.key});

  @override
  State<RecentNotes> createState() => _RecentNotesState();
}

class _RecentNotesState extends State<RecentNotes> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<NotesStore>();
    final notes = store.activeNotes.toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    if (notes.isEmpty) return const Text('Nicio notiță încă');
    return SizedBox(
      height: 236,
      child: Scrollbar(
        controller: _scroll,
        child: ListView.separated(
          controller: _scroll,
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.only(bottom: 14),
          itemCount: math.min(notes.length, 12),
          separatorBuilder: (_, _) => const SizedBox(width: 14),
          itemBuilder: (_, i) => _NoteSheet(note: notes[i]),
        ),
      ),
    );
  }
}

class _NoteSheet extends StatelessWidget {
  const _NoteSheet({required this.note});
  final Note note;

  @override
  Widget build(BuildContext context) {
    final store = context.watch<NotesStore>();
    final nb = store.notebooks
        .where((b) => b.id == note.notebookId)
        .firstOrNull;
    final tint = nb == null ? GroupTint.at(0) : store.notebookTint(nb);
    final accent = tint.onContainer(context);
    final scheme = tint.scheme(context);
    return SizedBox(
      width: 210,
      child: Material(
        color: tint.surface(context),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: accent.withValues(alpha: 0.35)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => openNote(context, note),
          onLongPress: () => showNoteActions(context, note),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(height: 6, color: accent),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        nb?.name ?? '',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: accent),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        note.displayTitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: scheme.onSurface,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Expanded(
                        // notița blocată nu-și arată conținutul
                        child: note.locked
                            ? Icon(Icons.lock_outline, color: accent)
                            : Text(
                                note.plainText.trim(),
                                overflow: TextOverflow.fade,
                                style: TextStyle(
                                  fontSize: 13,
                                  height: 1.35,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        formatShortDate(note.updatedAt),
                        style: TextStyle(
                          fontSize: 12,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// „Scrie repede”: o foaie galbenă; „Salvează” face din ea o notiță.
class QuickPad extends StatefulWidget {
  const QuickPad({super.key});

  @override
  State<QuickPad> createState() => _QuickPadState();
}

class _QuickPadState extends State<QuickPad> {
  // textul rămâne dacă schimbi fila sau fereastra se îngustează
  static String _draft = '';
  late final _text = TextEditingController(text: _draft);
  bool _saving = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final body = _text.text.trim();
    if (body.isEmpty || _saving) return;
    setState(() => _saving = true);
    final store = context.read<NotesStore>();
    final messenger = ScaffoldMessenger.of(context);
    final note = await store.createNote();
    final first = body.split('\n').first.trim();
    note
      ..title = first.length > 60 ? '${first.substring(0, 60)}…' : first
      ..contentJson = jsonEncode([
        {'insert': '$body\n'},
      ])
      ..plainText = body;
    await store.saveNote(note);
    _draft = '';
    if (!mounted) return;
    setState(() {
      _saving = false;
      _text.clear();
    });
    messenger.showSnackBar(
      const SnackBar(content: Text('Salvat ca notiță nouă')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = dark ? const Color(0xFFF6EFD8) : const Color(0xFF3B3320);
    return Container(
      decoration: BoxDecoration(
        color: dark ? const Color(0xFF4A4325) : const Color(0xFFFFF3B8),
        borderRadius: BorderRadius.circular(18),
      ),
      padding: const EdgeInsets.fromLTRB(18, 12, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _text,
            minLines: 4,
            maxLines: 10,
            onChanged: (v) => setState(() => _draft = v),
            style: TextStyle(color: ink, height: 1.5),
            decoration: InputDecoration(
              hintText: 'Scrie repede ceva…',
              hintStyle: TextStyle(color: ink.withValues(alpha: 0.5)),
              filled: false,
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              contentPadding: EdgeInsets.zero,
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.tonalIcon(
              onPressed: _text.text.trim().isEmpty || _saving ? null : _save,
              icon: const Icon(Icons.check, size: 18),
              label: const Text('Salvează'),
            ),
          ),
        ],
      ),
    );
  }
}
