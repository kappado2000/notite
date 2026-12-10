import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/notes_store.dart';
import '../models/note_template.dart';
import '../screens/notes_tab.dart';
import '../screens/shell.dart';
import '../services/scan_service.dart';
import '../services/voice_service.dart';
import 'note_actions.dart';
import 'notebook_editor.dart';

/// Meniul lateral de pe ecranele late: „+ Nou”, vederi, carnete, etichete.
class Sidebar extends StatelessWidget {
  const Sidebar({super.key});

  @override
  Widget build(BuildContext context) {
    final shell = context.watch<ShellController>();
    final store = context.watch<NotesStore>();
    final scheme = Theme.of(context).colorScheme;
    bool inView(NoteView v) => shell.index == 1 && sameView(v, shell.view);

    Widget view(NoteView v, IconData icon, String label, [int count = 0]) =>
        _Item(
          leading: Icon(icon, size: 20),
          label: label,
          count: count,
          selected: inView(v),
          onTap: () => shell.openNotes(v),
        );
    Widget tab(int i, IconData icon, String label) => _Item(
      leading: Icon(icon, size: 20),
      label: label,
      selected: shell.index == i,
      onTap: () => shell.go(i),
    );

    return Material(
      color: scheme.surfaceContainerLow,
      child: SafeArea(
        child: SizedBox(
          width: 240,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(14, 16, 14, 14),
                child: Row(
                  children: [
                    AppLogo(),
                    SizedBox(width: 12),
                    Expanded(child: NewMenuButton()),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  children: [
                    tab(0, Icons.home_outlined, 'Acasă'),
                    view(
                      const AllNotesView(),
                      Icons.sticky_note_2_outlined,
                      'Notițe',
                      store.activeNotes.length,
                    ),
                    view(
                      const PinnedView(),
                      Icons.push_pin_outlined,
                      'Fixate',
                      store.pinnedNotes.length,
                    ),
                    view(
                      const RemindersView(),
                      Icons.alarm,
                      'Mementouri',
                      store.reminderNotes.where((n) => !n.reminderDone).length,
                    ),
                    tab(4, Icons.check_circle_outline, 'Sarcini'),
                    tab(5, Icons.calendar_month_outlined, 'Calendar'),
                    tab(6, Icons.event_busy_outlined, 'Scadențe'),
                    tab(2, Icons.key_outlined, 'Parole'),
                    _Header(
                      'CARNETE',
                      onAdd: () async {
                        final nb = await editNotebook(context);
                        if (nb != null) shell.openNotes(NotebookView(nb.id));
                      },
                    ),
                    for (final nb in store.notebooks)
                      _Item(
                        leading: NotebookBadge(notebook: nb, size: 24),
                        label: nb.name,
                        count: store.notebookCount(nb.id),
                        selected: inView(NotebookView(nb.id)),
                        onTap: () => shell.openNotes(NotebookView(nb.id)),
                      ),
                    if (store.allTags.isNotEmpty) ...[
                      const _Header('ETICHETE'),
                      for (final t in store.allTags)
                        view(
                          TagView(t),
                          Icons.sell_outlined,
                          t,
                          store.tagCount(t),
                        ),
                    ],
                  ],
                ),
              ),
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 6, 8, 10),
                child: Column(
                  children: [
                    view(
                      const TrashView(),
                      Icons.delete_outline,
                      'Coș',
                      store.trashedNotes.length,
                    ),
                    tab(3, Icons.person_outline, 'Cont'),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Item extends StatelessWidget {
  const _Item({
    required this.leading,
    required this.label,
    required this.selected,
    required this.onTap,
    this.count = 0,
  });

  final Widget leading;
  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = selected ? scheme.onPrimaryContainer : scheme.onSurface;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: Material(
        color: selected ? scheme.primaryContainer : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              children: [
                IconTheme(
                  data: IconThemeData(color: color),
                  child: SizedBox(width: 26, child: Center(child: leading)),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    label,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: color,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                ),
                if (count > 0)
                  Text(
                    '$count',
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header(this.title, {this.onAdd});

  final String title;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 16, 0, 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.2,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
          if (onAdd != null)
            IconButton(
              tooltip: 'Carnet nou',
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.add, size: 18),
              onPressed: onAdd,
            )
          else
            const SizedBox(height: 32),
        ],
      ),
    );
  }
}

/// Sarcini, Calendar și Scadențe pentru meniul îngust.
class PlanButtons extends StatelessWidget {
  const PlanButtons({super.key});

  @override
  Widget build(BuildContext context) {
    final shell = context.watch<ShellController>();
    Widget button(int i, IconData icon, String label) => IconButton(
      tooltip: label,
      isSelected: shell.index == i,
      icon: Icon(icon),
      onPressed: () => shell.go(i),
    );
    return Column(
      children: [
        button(4, Icons.check_circle_outline, 'Sarcini'),
        button(5, Icons.calendar_month_outlined, 'Calendar'),
        button(6, Icons.event_busy_outlined, 'Scadențe'),
      ],
    );
  }
}

/// „+ Nou”: notiță, listă, scanare, notă vocală, fișier, șablon, carnet.
class NewMenuButton extends StatelessWidget {
  const NewMenuButton({super.key, this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    final shell = context.read<ShellController>();

    // Notița nouă intră în carnetul / eticheta pe care o privești.
    void create({bool checklist = false, bool scan = false, String? action}) {
      final v = shell.index == 1 ? shell.view : const AllNotesView();
      createAndOpenNote(
        context,
        notebookId: v is NotebookView ? v.id : null,
        tag: v is TagView ? v.tag : null,
        pinned: v is PinnedView,
        checklist: checklist,
        scan: scan,
        action: action,
      );
    }

    MenuItemButton item(IconData icon, String label, VoidCallback onPressed) =>
        MenuItemButton(
          leadingIcon: Icon(icon, size: 20),
          onPressed: onPressed,
          child: Text(label),
        );

    return MenuAnchor(
      menuChildren: [
        item(Icons.edit_note, 'Notiță', create),
        item(Icons.checklist, 'Listă de bifat', () => create(checklist: true)),
        if (ScanService.scanSupported)
          item(
            Icons.document_scanner_outlined,
            'Scanare document',
            () => create(scan: true),
          ),
        if (VoiceService.recordingSupported)
          item(Icons.mic_none, 'Notă vocală', () => create(action: 'voice')),
        item(Icons.attach_file, 'Fișier', () => create(action: 'file')),
        SubmenuButton(
          leadingIcon: const Icon(Icons.dashboard_customize_outlined, size: 20),
          menuChildren: [
            for (final t in noteTemplates)
              item(t.icon, t.name, () => create(action: 'template:${t.name}')),
          ],
          child: const Text('Din șablon'),
        ),
        const Divider(),
        item(Icons.book_outlined, 'Carnet', () async {
          final nb = await editNotebook(context);
          if (nb != null) shell.openNotes(NotebookView(nb.id));
        }),
      ],
      builder: (context, menu, _) {
        void toggle() => menu.isOpen ? menu.close() : menu.open();
        return compact
            ? IconButton.filled(
                tooltip: 'Nou',
                onPressed: toggle,
                icon: const Icon(Icons.add),
              )
            : FilledButton.icon(
                onPressed: toggle,
                icon: const Icon(Icons.add),
                label: const Text('Nou'),
              );
      },
    );
  }
}
