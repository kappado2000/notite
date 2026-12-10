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

/// Imaginea de sus: o masă lângă fereastră, cu o ceașcă de cafea și o plantă.
/// Desenată în cod; cerul se schimbă după ora din zi, aburul se mișcă.
class CoffeeBanner extends StatefulWidget {
  const CoffeeBanner({super.key, required this.actions});

  /// Butoanele din colțul din dreapta sus.
  final List<Widget> actions;

  @override
  State<CoffeeBanner> createState() => _CoffeeBannerState();
}

class _CoffeeBannerState extends State<CoffeeBanner>
    with SingleTickerProviderStateMixin {
  late final _steam = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 6),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // „reducere mișcare” din sistem: aburul stă pe loc
    if (MediaQuery.disableAnimationsOf(context)) {
      _steam.stop();
    } else if (!_steam.isAnimating) {
      _steam.repeat();
    }
  }

  @override
  void dispose() {
    _steam.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final part = DayPart.of(now);
    final ink = part == DayPart.evening
        ? Colors.white
        : const Color(0xFF3B2A20);
    final date = DateFormat('EEEE, d MMMM y', 'ro').format(now);
    return ClipRRect(
      borderRadius: BorderRadius.circular(28),
      child: SizedBox(
        height: 250,
        child: Stack(
          fit: StackFit.expand,
          children: [
            RepaintBoundary(
              child: CustomPaint(painter: _CoffeeScene(part, _steam)),
            ),
            Positioned(
              left: 32,
              top: 34,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    part.greeting,
                    style: TextStyle(
                      fontSize: 38,
                      fontWeight: FontWeight.w800,
                      color: ink,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${date[0].toUpperCase()}${date.substring(1)}',
                    style: TextStyle(
                      fontSize: 17,
                      color: ink.withValues(alpha: 0.85),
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
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: widget.actions,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CoffeeScene extends CustomPainter {
  _CoffeeScene(this.part, this.steam) : super(repaint: steam);

  final DayPart part;
  final Animation<double> steam;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final table = h * 0.74;
    Paint fill(Color c) => Paint()..color = c;

    final sky = switch (part) {
      DayPart.morning => const [Color(0xFFFFD9A8), Color(0xFFFFF1DC)],
      DayPart.day => const [Color(0xFFBFE3F2), Color(0xFFFDF6E8)],
      DayPart.evening => const [Color(0xFF2B2452), Color(0xFF9A5B73)],
    };
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: sky,
        ).createShader(Offset.zero & size),
    );

    // soare / lună și dealuri în depărtare
    final sun = Offset(w * 0.58, h * (part == DayPart.day ? 0.24 : 0.36));
    final glow = part == DayPart.evening
        ? const Color(0xFFF4EBD0)
        : const Color(0xFFFFB35C);
    canvas.drawCircle(sun, 46, fill(glow.withValues(alpha: 0.25)));
    canvas.drawCircle(sun, 30, fill(glow));
    void hill(double base, double amp, double phase, Color color) {
      final p = Path()..moveTo(0, h);
      for (var x = 0.0; x <= w + 12; x += 12) {
        p.lineTo(x, base - amp * math.sin(x / w * math.pi * 3 + phase));
      }
      p
        ..lineTo(w, h)
        ..close();
      canvas.drawPath(p, fill(color));
    }

    final dusk = part == DayPart.evening;
    hill(h * 0.62, 20, 0.4, Color(dusk ? 0xFF45325C : 0xFFB7D3B0));
    hill(h * 0.70, 14, 2.6, Color(dusk ? 0xFF2F2547 : 0xFF8FB893));

    // masa de lemn
    canvas.drawRect(
      Rect.fromLTRB(0, table, w, h),
      fill(Color(dusk ? 0xFF5A3A2E : 0xFFB9825A)),
    );
    for (var y = table + 14; y < h; y += 16) {
      canvas.drawLine(
        Offset(0, y),
        Offset(w, y),
        Paint()
          ..color = Colors.black.withValues(alpha: 0.08)
          ..strokeWidth = 1.5,
      );
    }

    _plant(canvas, Offset(w - 70, table + 14));
    _cup(canvas, Offset(w - 230, table + 22));
    _book(canvas, Offset(w - 390, table + 24));
  }

  void _book(Canvas canvas, Offset base) {
    RRect slab(double dx, double dy, double bw, double bh) =>
        RRect.fromRectAndRadius(
          Rect.fromLTWH(base.dx + dx, base.dy + dy, bw, bh),
          const Radius.circular(4),
        );
    canvas
      ..drawRRect(
        slab(-48, -14, 100, 14),
        Paint()..color = const Color(0xFF3F78C2),
      )
      ..drawRRect(
        slab(-40, -26, 88, 12),
        Paint()..color = const Color(0xFFC2507A),
      )
      ..drawRRect(
        slab(-40, -23, 84, 5),
        Paint()..color = const Color(0xFFFFF6E5),
      );
  }

  void _plant(Canvas canvas, Offset base) {
    for (final (angle, len, color) in const [
      (-1.05, 82.0, 0xFF2F7D5A),
      (-0.55, 108.0, 0xFF3F8F6B),
      (0.0, 120.0, 0xFF2F7D5A),
      (0.5, 100.0, 0xFF4FA87F),
      (1.0, 74.0, 0xFF3F8F6B),
    ]) {
      canvas
        ..save()
        ..translate(base.dx, base.dy - 44)
        ..rotate(angle);
      final leaf = Path()
        ..moveTo(0, 0)
        ..quadraticBezierTo(-20, -len * 0.55, 0, -len)
        ..quadraticBezierTo(20, -len * 0.55, 0, 0);
      canvas
        ..drawPath(leaf, Paint()..color = Color(color))
        ..restore();
    }
    final pot = Path()
      ..moveTo(base.dx - 34, base.dy - 50)
      ..lineTo(base.dx + 34, base.dy - 50)
      ..lineTo(base.dx + 24, base.dy)
      ..lineTo(base.dx - 24, base.dy)
      ..close();
    canvas.drawPath(pot, Paint()..color = const Color(0xFFD56A3C));
  }

  void _cup(Canvas canvas, Offset base) {
    final x = base.dx, y = base.dy;
    // farfurioara
    canvas.drawOval(
      Rect.fromCenter(center: Offset(x, y), width: 150, height: 26),
      Paint()..color = const Color(0xFFF3EDE3),
    );
    // toarta
    canvas.drawArc(
      Rect.fromCenter(center: Offset(x + 50, y - 40), width: 44, height: 40),
      -math.pi / 2,
      math.pi,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 10
        ..color = Colors.white,
    );
    final cup = Path()
      ..moveTo(x - 52, y - 72)
      ..lineTo(x + 52, y - 72)
      ..cubicTo(x + 50, y - 22, x + 30, y - 3, x, y - 3)
      ..cubicTo(x - 30, y - 3, x - 50, y - 22, x - 52, y - 72)
      ..close();
    canvas
      ..drawPath(cup, Paint()..color = Colors.white)
      ..drawOval(
        Rect.fromCenter(center: Offset(x, y - 72), width: 104, height: 20),
        Paint()..color = const Color(0xFFF3EDE3),
      )
      ..drawOval(
        Rect.fromCenter(center: Offset(x, y - 71), width: 90, height: 14),
        Paint()..color = const Color(0xFF5B3724),
      )
      ..drawCircle(
        Offset(x, y - 36),
        11,
        Paint()..color = const Color(0xFF3F8F6B),
      );

    // aburul: trei fire care urcă și se pierd
    for (var i = 0; i < 3; i++) {
      final t = (steam.value + i / 3) % 1;
      final sx = x - 24 + i * 24.0;
      final sy = y - 84 - t * 46;
      final sway = 9 * math.sin((t + i) * math.pi * 2);
      final path = Path()
        ..moveTo(sx, sy)
        ..cubicTo(
          sx + sway,
          sy - 12,
          sx - sway,
          sy - 26,
          sx + sway / 2,
          sy - 40,
        );
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 5
          ..strokeCap = StrokeCap.round
          ..color = Colors.white.withValues(
            alpha: 0.75 * math.sin(t * math.pi),
          ),
      );
    }
  }

  @override
  bool shouldRepaint(_CoffeeScene old) => old.part != part;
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
