import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_quill/quill_delta.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/app_settings.dart';
import '../data/notes_store.dart';
import '../models/attachment.dart';
import '../models/note.dart';
import '../services/file_opener.dart';
import '../models/note_template.dart';
import '../services/home_widget_sync.dart';
import '../services/note_pdf.dart';
import '../services/on_device_ai.dart';
import '../services/pdf_builder.dart';
import '../services/voice_service.dart';
import '../widgets/voice_recorder_sheet.dart';
import '../services/scan_enhance.dart';
import '../services/scan_service.dart';
import '../services/sensitive_data.dart';
import '../widgets/sensitive_banner.dart';
import '../utils/format.dart';
import '../widgets/attachment_image_embed.dart';
import 'pdf_sign_screen.dart';
import 'qr_scan_screen.dart';
import 'shell.dart';
import '../widgets/identity_check.dart';
import '../widgets/customize.dart';
import '../widgets/note_links.dart';
import '../widgets/pickers.dart';

class NoteEditorScreen extends StatefulWidget {
  const NoteEditorScreen({
    super.key,
    required this.noteId,
    this.startWithChecklist = false,
    this.startWithScan = false,
    this.startAction,
    this.onStarted,
  });

  final String noteId;

  /// Acțiuni rapide de pe „Acasă”: listă de bifat sau scanare directă.
  final bool startWithChecklist;
  final bool startWithScan;

  /// Din „+ Nou”: `voice`, `file` sau `template:nume`.
  final String? startAction;
  final VoidCallback? onStarted;

  @override
  State<NoteEditorScreen> createState() => _NoteEditorScreenState();
}

class _NoteEditorScreenState extends State<NoteEditorScreen> {
  late final NotesStore _store;
  late final Note _note;
  late final QuillController _controller;
  late final TextEditingController _title;
  final _editorFocus = FocusNode();
  final _editorKey = GlobalKey();
  final _editorScroll = ScrollController();
  StreamSubscription? _docSub;
  Timer? _debounce;
  bool _dirty = false;
  bool _busy = false;
  bool _editorHadFocus = false;

  /// Modelul Apple de pe telefon e disponibil (Apple Intelligence).
  bool _aiOk = false;

  /// Titlul-exemplu al șablonului ales (arătat gri în câmpul de titlu).
  String? _titleHint;

  bool get _isMobile =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  @override
  void initState() {
    super.initState();
    _store = context.read<NotesStore>();
    _note = _store.note(widget.noteId)!;
    _title = TextEditingController(text: _note.title);
    _revealed = !_note.locked;
    if (!_revealed) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _unlock());
    }
    Document doc;
    try {
      doc = Document.fromJson(jsonDecode(_note.contentJson) as List);
    } catch (_) {
      doc = Document()..insert(0, _note.plainText);
    }
    _controller = QuillController(
      document: doc,
      selection: const TextSelection.collapsed(offset: 0),
      readOnly: _note.isTrashed,
    );
    _docSub = _controller.document.changes.listen((e) {
      if (e.source == ChangeSource.local) _dropFilledHints();
      _changed();
    });
    OnDeviceAI.available().then((ok) {
      if (mounted && ok) setState(() => _aiOk = true);
    });
    _title.addListener(() {
      if (_title.text != _note.title) _changed();
    });
    _editorFocus.addListener(_onEditorFocus);
    if (widget.startWithChecklist) {
      _controller.formatSelection(Attribute.unchecked);
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _editorFocus.requestFocus(),
      );
    } else if (widget.startWithScan) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scan());
    } else if (widget.startAction != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _runStartAction(widget.startAction!),
      );
    }
    // panoul de lângă listă nu trebuie să repete acțiunea la redeschidere
    widget.onStarted?.call();
  }

  void _runStartAction(String action) {
    if (!mounted) return;
    if (action == 'voice') {
      _recordVoice();
    } else if (action == 'file') {
      _pickFiles();
    } else if (action.startsWith('template:')) {
      final name = action.substring('template:'.length);
      final found = noteTemplates.where((t) => t.name == name);
      if (found.isNotEmpty) _applyTemplate(found.first);
    }
  }

  /// Bara de formatare apare doar cât timp scrii în corpul notiței.
  /// Ascunderea e amânată puțin: la apăsarea unui buton din bară focusul
  /// poate dispărea o clipă (pe web), iar bara nu trebuie să clipească.
  bool _toolbarVisible = false;
  Timer? _toolbarTimer;
  bool _pointerOnBar = false;
  bool _barDragging = false;

  void _onEditorFocus() {
    _toolbarTimer?.cancel();
    if (_editorFocus.hasFocus) {
      if (!_toolbarVisible) setState(() => _toolbarVisible = true);
    } else {
      _toolbarTimer = Timer(const Duration(milliseconds: 300), () {
        if (!mounted || _editorFocus.hasFocus) return;
        // degetul e pe bară (ex. muți o iconiță): bara rămâne
        if (_pointerOnBar || _barDragging) {
          _onEditorFocus();
          return;
        }
        if (_toolbarVisible) setState(() => _toolbarVisible = false);
        // Pe iPhone tastatura rămânea uneori ridicată după ce editorul a
        // pierdut focusul (meniu, fereastră, alegere de fișier), fără să
        // mai scrie nicăieri și acoperind aplicația. Dacă nu se scrie în
        // alt câmp, o închidem explicit.
        if (!_typingElsewhere()) {
          SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
        }
      });
    }
  }

  /// Alt câmp de text (ex. titlul) are focusul.
  bool _typingElsewhere() {
    final ctx = FocusManager.instance.primaryFocus?.context;
    return ctx != null &&
        (ctx.widget is EditableText ||
            ctx.findAncestorWidgetOfExactType<EditableText>() != null);
  }

  /// Închide tastatura (buton în bara de formatare și înainte de meniuri).
  void _hideKeyboard() {
    FocusManager.instance.primaryFocus?.unfocus();
    SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
  }

  /// Textul-exemplu al unui rând de șablon dispare de tot după ce scrii pe
  /// rând (altfel Enter l-ar copia pe rândul nou).
  void _dropFilledHints() {
    // după schimbarea curentă, nu în mijlocul ei
    scheduleMicrotask(() {
      if (mounted) dropFilledHints(_controller.document);
    });
  }

  /// Notița blocată se arată abia după Face ID / amprentă sau parolă.
  late bool _revealed;

  Future<void> _unlock() async {
    final ok = await confirmIdentity(context, reason: 'Deblochează notița');
    if (ok && mounted) setState(() => _revealed = true);
  }

  /// Carduri și parole scrise la vedere în notiță.
  late List<SensitiveHit> _sensitive = _findSensitive();

  /// Pozițiile sunt cele din editor (o imagine = un caracter).
  List<SensitiveHit> _findSensitive() =>
      findSensitive(_controller.document.toPlainText());

  void _refreshSensitive() {
    if (!mounted) return;
    final found = _findSensitive();
    String key(List<SensitiveHit> l) => l.map((h) => h.summary).join('|');
    if (key(found) != key(_sensitive)) setState(() => _sensitive = found);
  }

  Future<void> _moveSensitive() async {
    _hideKeyboard();
    final choice = await chooseSensitive(context, _findSensitive());
    if (choice == null || !mounted) return;
    final title = _title.text.trim().isEmpty
        ? 'Notiță fără titlu'
        : _title.text.trim();
    // întâi salvăm în Parole, abia apoi ascundem în notiță
    await saveSensitive(_store, choice.hits, title);
    if (!mounted) return;
    if (choice.mask) {
      // pozițiile din textul de acum; de la coadă, ca să nu se decaleze
      final chosen = choice.hits.map((h) => h.summary).toSet();
      final spans = [
        for (final h in _findSensitive())
          if (chosen.contains(h.summary)) ...h.spans,
      ]..sort((a, b) => b.start.compareTo(a.start));
      for (final span in spans) {
        _controller.replaceText(
          span.start,
          span.end - span.start,
          span.mask,
          null,
        );
      }
      _changed();
      await _save();
    }
    _refreshSensitive();
    _toast('Salvat în Parole.');
  }

  /// Notiță nouă și goală → arătăm rândul de șabloane.
  bool get _isBlank =>
      _title.text.trim().isEmpty &&
      _controller.document.toPlainText().trim().isEmpty &&
      _store.attachmentsOf(_note.id).isEmpty;
  late bool _blank = _isBlank;

  void _changed() {
    if (_isBlank != _blank) setState(() => _blank = _isBlank);
    _dirty = true;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 700), _save);
  }

  Future<void> _save() async {
    _debounce?.cancel();
    if (!_dirty) return;
    _dirty = false;
    final text = _controller.document.toPlainText(const [
      AttachmentImageEmbedBuilder(),
    ]);
    // titlul-exemplu al șablonului devine titlu doar dacă nu ai scris altul
    // și notița are deja conținut
    final hint = _titleHint;
    _note
      ..title =
          _title.text.trim().isEmpty && hint != null && text.trim().isNotEmpty
          ? hint
          : _title.text
      ..contentJson = jsonEncode(_controller.document.toDelta().toJson())
      ..plainText = text;
    await _store.saveNote(_note);
    _refreshSensitive();
  }

  /// La ieșire: salvează, șterge imaginile scoase din text și
  /// renunță la notițele complet goale (ca Evernote).
  Future<void> _finalize() async {
    // Citim documentul sincron, înainte ca controller-ul să fie eliberat.
    final embedded = _embeddedImageIds();
    await _save();
    if (_store.note(_note.id) == null) return;
    for (final a in _store.attachmentsOf(_note.id)) {
      if (a.isImage && !embedded.contains(a.id)) {
        await _store.removeAttachment(a);
      }
    }
    final empty =
        _note.title.trim().isEmpty &&
        _note.plainText.replaceAll('￼', '').trim().isEmpty &&
        _store.attachmentsOf(_note.id).isEmpty &&
        !_note.hasReminder;
    if (empty && !_note.isTrashed) await _store.deleteForever(_note);
  }

  Set<String> _embeddedImageIds() {
    final ids = <String>{};
    for (final op in _controller.document.toDelta().toList()) {
      final data = op.data;
      if (data is Map && data[kAttachmentImageEmbed] is String) {
        ids.add(data[kAttachmentImageEmbed] as String);
      }
    }
    return ids;
  }

  @override
  void dispose() {
    _finalize();
    _docSub?.cancel();
    _toolbarTimer?.cancel();
    _editorFocus.removeListener(_onEditorFocus);
    _controller.dispose();
    _title.dispose();
    _editorFocus.dispose();
    _editorScroll.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------ atașamente

  void _insertImage(String attachmentId) {
    final sel = _controller.selection;
    final len = _controller.document.length;
    final index = sel.isValid ? sel.baseOffset.clamp(0, len - 1) : len - 1;
    final replace = sel.isValid ? sel.extentOffset - sel.baseOffset : 0;
    _controller.replaceText(
      index,
      replace < 0 ? 0 : replace,
      attachmentImageEmbed(attachmentId),
      TextSelection.collapsed(offset: index + 1),
    );
  }

  Future<void> _addImageBytes(
    String name,
    Uint8List bytes, {
    String? ocr,
  }) async {
    final att = await _store.addAttachment(
      noteId: _note.id,
      name: name,
      bytes: bytes,
      ocrText: ocr ?? '',
    );
    _insertImage(att.id);
    // OCR în fundal pentru imaginile fără text deja recunoscut.
    if (ocr == null && ScanService.scanSupported) {
      ScanService.recognize(bytes).then((text) {
        if (text.isNotEmpty) _store.setOcrText(att, text);
      });
    }
  }

  Future<void> _pickImages({bool camera = false}) async {
    try {
      if (_isMobile) {
        final picker = ImagePicker();
        final files = camera
            ? [
                await picker.pickImage(
                  source: ImageSource.camera,
                  imageQuality: 85,
                  maxWidth: 2400,
                ),
              ].whereType<XFile>().toList()
            : await picker.pickMultiImage(imageQuality: 85, maxWidth: 2400);
        for (final f in files) {
          await _addImageBytes(f.name, await f.readAsBytes());
        }
      } else {
        final files = await FilePicker.pickFiles(type: FileType.image);
        for (final f in files) {
          await _addImageBytes(f.name, await f.readAsBytes());
        }
      }
    } catch (e) {
      _toast('Nu am putut adăuga imaginea: $e');
    }
  }

  Future<void> _scan() async {
    setState(() => _busy = true);
    try {
      final pages = await ScanService.scan();
      if (pages.isEmpty || !mounted) return;
      final result = await _askScanOutput(pages);
      if (result == null) return;
      final choice = result.output;
      // Filtrul de scaner (fundal alb, fără umbre) pentru PDF și imagini.
      final processed = choice == _ScanOutput.text
          ? <Uint8List>[]
          : [for (final p in pages) await enhanceScan(p.bytes, result.filter)];
      final text = pages
          .map((p) => p.text.trim())
          .where((t) => t.isNotEmpty)
          .join('\n\n');
      if (_title.text.trim().isEmpty) {
        _title.text = 'Scanare ${formatShortDate(DateTime.now())}';
      }
      if (choice == _ScanOutput.images) {
        for (var i = 0; i < pages.length; i++) {
          final name = pages[i].name.replaceAll(RegExp(r'\.\w+$'), '.jpg');
          await _addImageBytes(name, processed[i], ocr: pages[i].text);
        }
      }
      if (choice == _ScanOutput.pdf || choice == _ScanOutput.pdfAndText) {
        final name = '${_title.text.trim()}.pdf';
        final pdf = await buildPdfFromImages(
          processed,
          title: _title.text.trim(),
        );
        // Textul recunoscut rămâne căutabil și pentru PDF.
        await _store.addAttachment(
          noteId: _note.id,
          name: name,
          bytes: pdf,
          mime: 'application/pdf',
          ocrText: text,
        );
      }
      if (choice == _ScanOutput.text || choice == _ScanOutput.pdfAndText) {
        if (text.isEmpty) {
          _toast('Nu s-a găsit text în scanare');
        } else {
          _insertText('$text\n');
        }
      }
      if (mounted) setState(() {});
      _toast(switch (choice) {
        _ScanOutput.pdf => 'PDF atașat (${pages.length} pagini)',
        _ScanOutput.text => 'Text extras din ${pages.length} pagini',
        _ScanOutput.pdfAndText => 'PDF atașat și text extras',
        _ScanOutput.images => 'Imagini adăugate în notiță',
      });
    } catch (e) {
      _toast('Scanarea a eșuat: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// După scanare: filtrul de scaner și ce se salvează (PDF, text, …).
  Future<({_ScanOutput output, ScanFilter filter})?> _askScanOutput(
    List<ScannedPage> pages,
  ) => showModalBottomSheet<({_ScanOutput output, ScanFilter filter})>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _ScanOutputSheet(pages: pages),
  );

  /// Notă vocală: înregistrare → atașament → transcriere inserată în text
  /// (și căutabilă, prin textul atașamentului).
  Future<void> _recordVoice() async {
    final rec = await recordVoiceNote(context);
    if (rec == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final bytes = await XFile(rec.path).readAsBytes();
      final stamp = DateFormat('dd.MM.yyyy HH-mm').format(DateTime.now());
      final att = await _store.addAttachment(
        noteId: _note.id,
        name: 'Notă vocală $stamp.m4a',
        bytes: bytes,
        mime: 'audio/mp4',
      );
      if (mounted) setState(() {});
      if (!VoiceService.transcriptionSupported) return;
      _toast('Se transcrie înregistrarea…');
      final result = await VoiceService.transcribe(rec.path);
      if (result.text.isEmpty) {
        _toast('Nu s-a recunoscut vorbire în înregistrare');
        return;
      }
      await _store.setOcrText(att, result.text);
      _insertText('🎤 ${result.text}\n');
      _toast(
        result.onDevice
            ? 'Transcriere adăugată (făcută pe telefon)'
            : 'Transcriere adăugată (făcută de serviciul Apple)',
      );
    } on PlatformException catch (e) {
      _toast(e.message ?? 'Transcrierea a eșuat');
    } catch (e) {
      _toast('Nota vocală nu a putut fi salvată: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _insertScannedCode() async {
    final code = await scanCode(context);
    if (code == null || !mounted) return;
    final sel = _controller.selection;
    final len = _controller.document.length;
    final index = sel.isValid ? sel.baseOffset.clamp(0, len - 1) : len - 1;
    final text = '${code.value}\n';
    _controller.replaceText(
      index,
      0,
      text,
      TextSelection.collapsed(offset: index + text.length),
    );
    final url = code.url;
    if (url != null) {
      _controller.formatText(
        index,
        code.value.length,
        LinkAttribute(url.toString()),
      );
    }
  }

  /// Inserează text la poziția cursorului (sau la final).
  void _insertText(String text) {
    final sel = _controller.selection;
    final len = _controller.document.length;
    final index = sel.isValid ? sel.baseOffset.clamp(0, len - 1) : len - 1;
    _controller.replaceText(
      index,
      0,
      text,
      TextSelection.collapsed(offset: index + text.length),
    );
  }

  Future<void> _pickFiles() async {
    try {
      final files = await FilePicker.pickFiles();
      for (final f in files) {
        final bytes = await f.readAsBytes();
        final mime = Attachment.mimeFromName(f.name);
        if (mime.startsWith('image/')) {
          await _addImageBytes(f.name, bytes);
        } else {
          await _store.addAttachment(
            noteId: _note.id,
            name: f.name,
            bytes: bytes,
            mime: mime,
          );
        }
      }
      setState(() {});
    } catch (e) {
      _toast('Nu am putut atașa fișierul: $e');
    }
  }

  /// Uneltele notiței (bara tastaturii, meniul „+”): id → acțiune; null =
  /// indisponibilă pe acest dispozitiv.
  VoidCallback? _tool(String id) => switch (id) {
    'checklist' => () {
      _controller.formatSelection(
        _controller.getSelectionStyle().attributes['list']?.value == 'unchecked'
            ? Attribute.clone(Attribute.unchecked, null)
            : Attribute.unchecked,
      );
      _editorFocus.requestFocus();
    },
    'file' => _pickFiles,
    'scan' => ScanService.scanSupported ? _scan : null,
    'camera' => _isMobile ? () => _pickImages(camera: true) : null,
    'image' => () => _pickImages(),
    'voice' => VoiceService.recordingSupported ? _recordVoice : null,
    'qr' => _insertScannedCode,
    'share' => _share,
    _ => null,
  };

  bool _formatOpen = false;

  /// Butoanele barei: iconițe mari, cu spațiu între ele.
  static const _barIcon = 21.0;
  // butoanele Quill desenează iconița la iconSize × iconButtonFactor:
  // 13 × 1.55 ≈ 20, cât agrafa și camera (21)
  // fără eticheta de la apăsarea lungă: apăsarea lungă mută iconița
  static const _quillLook = QuillToolbarBaseButtonOptions(
    iconSize: 13,
    iconButtonFactor: 1.55,
    tooltip: '',
  );

  /// Rândul al doilea al barei de sus („Mai mult”).
  bool _moreOpen = false;

  /// Ecran lat: uneltele stau sus, mereu la vedere.
  Widget _topBar(ColorScheme scheme) {
    Widget button(String id) {
      final d = [
        ...formatToolDefs,
        ...editorToolDefs,
      ].firstWhere((d) => d.id == id);
      return _barButton(d) ?? const SizedBox.shrink();
    }

    Widget divider() => Container(
      width: 1,
      height: 22,
      margin: const EdgeInsets.symmetric(horizontal: 6),
      color: scheme.outlineVariant,
    );

    final insert = MenuAnchor(
      menuChildren: [
        for (final d in editorToolDefs)
          if (_tool(d.id) case final run?)
            MenuItemButton(
              leadingIcon: Icon(d.icon, size: 20),
              onPressed: _busy ? null : run,
              child: Text(d.label),
            ),
      ],
      builder: (context, menu, _) => FilledButton.tonalIcon(
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 36),
          padding: const EdgeInsets.symmetric(horizontal: 12),
        ),
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
        icon: const Icon(Icons.add_circle, size: 20),
        label: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [Text('Inserează'), Icon(Icons.expand_more, size: 18)],
        ),
      ),
    );

    return Listener(
      onPointerDown: (_) => _editorHadFocus = _editorFocus.hasFocus,
      onPointerUp: (_) => _reconnectEditorOnWeb(),
      child: Focus(
        canRequestFocus: false,
        descendantsAreFocusable: false,
        child: Theme(
          data: Theme.of(context).copyWith(
            iconButtonTheme: IconButtonThemeData(
              style: IconButton.styleFrom(
                minimumSize: const Size(34, 34),
                padding: const EdgeInsets.all(6),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
          ),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: scheme.outlineVariant.withValues(alpha: 0.6),
                ),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 2,
                  runSpacing: 4,
                  children: [
                    insert,
                    divider(),
                    if (_tool('voice') != null) button('voice'),
                    button('checklist'),
                    button('file'),
                    divider(),
                    button('undo'),
                    button('redo'),
                    divider(),
                    if (_aiOk)
                      TextButton.icon(
                        onPressed: _aiMenu,
                        icon: const Icon(Icons.auto_awesome, size: 18),
                        label: const Text('AI'),
                      ),
                    button('header'),
                    QuillToolbarFontSizeButton(
                      controller: _controller,
                      options: const QuillToolbarFontSizeButtonOptions(
                        items: {
                          '12': '12',
                          '14': '14',
                          '16': '16',
                          '18': '18',
                          '20': '20',
                          '24': '24',
                          '30': '30',
                          'Normal': '0',
                        },
                        defaultDisplayText: '16',
                      ),
                    ),
                    button('color'),
                    button('bgcolor'),
                    button('bold'),
                    button('italic'),
                    button('underline'),
                    divider(),
                    TextButton.icon(
                      onPressed: () => setState(() => _moreOpen = !_moreOpen),
                      iconAlignment: IconAlignment.end,
                      icon: Icon(
                        _moreOpen ? Icons.expand_less : Icons.expand_more,
                        size: 18,
                      ),
                      label: const Text('Mai mult'),
                    ),
                  ],
                ),
                if (_moreOpen)
                  Wrap(
                    spacing: 2,
                    children: [
                      for (final id in const [
                        'bullet',
                        'numbered',
                        'strike',
                        'quote',
                        'indent',
                        'outdent',
                        'link',
                        'clear',
                      ])
                        button(id),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Pe ecran lat textul e aerisit, ca într-un editor de documente.
  DefaultStyles _editorStyles(ColorScheme scheme, bool wide) {
    final link = TextStyle(
      color: scheme.primary,
      decoration: TextDecoration.underline,
      decorationColor: scheme.primary,
    );
    if (!wide) return DefaultStyles(link: link);
    final base = Theme.of(context).textTheme.bodyLarge!
        .copyWith(fontSize: 16, height: 1.6, color: scheme.onSurface);
    DefaultTextBlockStyle block(VerticalSpacing spacing) =>
        DefaultTextBlockStyle(
          base,
          HorizontalSpacing.zero,
          spacing,
          VerticalSpacing.zero,
          null,
        );
    return DefaultStyles(
      link: link,
      paragraph: block(const VerticalSpacing(4, 4)),
      lists: DefaultListBlockStyle(
        base,
        HorizontalSpacing.zero,
        // fără spațiu în plus între liste vecine (bifate / nebifate)
        VerticalSpacing.zero,
        const VerticalSpacing(4, 4),
        null,
        null,
      ),
      leading: block(VerticalSpacing.zero),
    );
  }

  /// Pastila: fundal deschis, colțuri complet rotunjite, umbră fină;
  /// butoanele nu iau focusul (cursorul rămâne în text).
  Widget _pill(
    ColorScheme scheme,
    List<Widget> items, {
    Widget? trailing,
    Widget? content,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
      child: Material(
        color: scheme.surfaceContainerLowest,
        elevation: 3,
        shadowColor: Colors.black.withValues(alpha: 0.25),
        shape: StadiumBorder(
          side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.6)),
        ),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          height: 44,
          child: Listener(
            onPointerDown: (_) {
              _pointerOnBar = true;
              _editorHadFocus = _editorFocus.hasFocus;
            },
            onPointerUp: (_) {
              _pointerOnBar = false;
              _reconnectEditorOnWeb();
            },
            onPointerCancel: (_) => _pointerOnBar = false,
            child: Focus(
              canRequestFocus: false,
              descendantsAreFocusable: false,
              // butoane compacte, ca pastila să fie scundă
              child: Theme(
                data: Theme.of(context).copyWith(
                  iconButtonTheme: IconButtonThemeData(
                    style: IconButton.styleFrom(
                      minimumSize: const Size(36, 36),
                      padding: const EdgeInsets.all(6),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child:
                          content ??
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            child: Row(
                              children: [
                                for (final w in items)
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 5,
                                    ),
                                    child: w,
                                  ),
                              ],
                            ),
                          ),
                    ),
                    ?trailing,
                    if (trailing != null) const SizedBox(width: 6),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Bara principală: ții degetul pe o iconiță și o muți unde vrei;
  /// ordinea nouă se ține minte (aceeași ca în Personalizare).
  Widget _reorderableBar(ColorScheme scheme) {
    final settings = context.watch<AppSettings>();
    final chosen = CustomList.editorBar.chosen(settings);
    // „+” rămâne mereu (meniul cu restul uneltelor)
    final defs = [
      ...chosen,
      if (!chosen.any((d) => d.id == 'add')) formatToolDefs[1],
    ];
    final shown = [
      for (final d in defs)
        if (_barButton(d) case final w?) (d, w),
    ];
    // uneltele care nu există pe acest dispozitiv își păstrează locul la
    // capăt (ex. camera pe calculator)
    final hidden = [
      for (final d in defs)
        if (!shown.any((e) => e.$1.id == d.id)) d.id,
    ];
    return ReorderableListView.builder(
      scrollDirection: Axis.horizontal,
      buildDefaultDragHandles: false,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      itemCount: shown.length,
      proxyDecorator: (child, _, _) => Material(
        color: scheme.primaryContainer,
        shape: const CircleBorder(),
        elevation: 4,
        child: child,
      ),
      // cât muți o iconiță, bara nu dispare (focusul poate sări o clipă)
      onReorderStart: (_) => _barDragging = true,
      onReorderItem: (from, to) {
        _barDragging = false;
        Future.delayed(const Duration(milliseconds: 80), () {
          if (mounted && !_editorFocus.hasFocus) _editorFocus.requestFocus();
        });
        HapticFeedback.selectionClick();
        final ids = [for (final e in shown) e.$1.id];
        ids.insert(to, ids.removeAt(from));
        settings.setCustomList(CustomList.editorBar.key, [...ids, ...hidden]);
      },
      itemBuilder: (_, i) => ReorderableDelayedDragStartListener(
        key: ValueKey(shown[i].$1.id),
        index: i,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5),
          child: Center(child: shown[i].$2),
        ),
      ),
    );
  }

  /// Un buton din bara de deasupra tastaturii.
  Widget? _barButton(ToolDef d) {
    final c = _controller;
    final scheme = Theme.of(context).colorScheme;
    Widget toggle(Attribute a) => QuillToolbarToggleStyleButton(
      controller: c,
      attribute: a,
      baseOptions: _quillLook,
    );
    final format = switch (d.id) {
      // „Aa”: deschide / închide rândul cu formatarea
      'format' => IconButton(
        isSelected: _formatOpen,
        style: IconButton.styleFrom(
          backgroundColor: _formatOpen ? scheme.primaryContainer : null,
        ),
        onPressed: () => setState(() => _formatOpen = !_formatOpen),
        icon: Text(
          'Aa',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            color: scheme.onSurface,
          ),
        ),
      ),
      // fără tooltip: pe telefon apăsarea lungă ar arăta doar eticheta
      'add' => InkResponse(
        radius: 22,
        onTap: _busy ? null : _showAddMenu,
        onLongPress: () => _customize(CustomList.editorBar),
        child: Padding(
          padding: const EdgeInsets.all(7),
          child: Icon(
            Icons.add_circle_outline,
            size: _barIcon,
            color: scheme.primary,
          ),
        ),
      ),
      'bullet' => toggle(Attribute.ul),
      'numbered' => toggle(Attribute.ol),
      'checklist' => QuillToolbarToggleCheckListButton(
        controller: c,
        baseOptions: _quillLook,
        options: const QuillToolbarToggleCheckListButtonOptions(
          iconData: Icons.checklist,
        ),
      ),
      'bold' => toggle(Attribute.bold),
      'italic' => toggle(Attribute.italic),
      'underline' => toggle(Attribute.underline),
      'strike' => toggle(Attribute.strikeThrough),
      'quote' => toggle(Attribute.blockQuote),
      'header' => QuillToolbarSelectHeaderStyleDropdownButton(controller: c),
      'color' => QuillToolbarColorButton(
        controller: c,
        isBackground: false,
        baseOptions: _quillLook,
      ),
      'bgcolor' => QuillToolbarColorButton(
        controller: c,
        isBackground: true,
        baseOptions: _quillLook,
      ),
      'indent' => QuillToolbarIndentButton(
        controller: c,
        isIncrease: true,
        baseOptions: _quillLook,
      ),
      'outdent' => QuillToolbarIndentButton(
        controller: c,
        isIncrease: false,
        baseOptions: _quillLook,
      ),
      'link' => QuillToolbarLinkStyleButton(
        controller: c,
        baseOptions: _quillLook,
      ),
      'clear' => QuillToolbarClearFormatButton(
        controller: c,
        baseOptions: _quillLook,
      ),
      'undo' => QuillToolbarHistoryButton(
        controller: c,
        isUndo: true,
        baseOptions: _quillLook,
      ),
      'redo' => QuillToolbarHistoryButton(
        controller: c,
        isUndo: false,
        baseOptions: _quillLook,
      ),
      _ => null,
    };
    if (format != null) return format;
    final run = _tool(d.id);
    if (run == null) return null;
    return IconButton(
      iconSize: _barIcon,
      icon: Icon(d.icon),
      onPressed: _busy ? null : run,
    );
  }

  void _customize(CustomList list) {
    _hideKeyboard();
    Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => CustomizeScreen(only: list)));
  }

  void _showAddMenu() {
    // tastatura jos înainte de meniu: altfel rămânea uneori ridicată și
    // blocată după alegerea unei poze / a unui fișier
    _hideKeyboard();
    final tools = [
      for (final d in CustomList.addMenu.chosen(context.read<AppSettings>()))
        if (_tool(d.id) case final run?) (d, run),
    ];
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      // toate opțiunile încap (cu derulare), deasupra marginii de jos a
      // telefonului — ultima opțiune cădea sub ea și nu se putea alege
      isScrollControlled: true,
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.85,
      ),
      builder: (ctx) => SafeArea(
        minimum: const EdgeInsets.only(bottom: 16),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (d, run) in tools)
                ListTile(
                  leading: Icon(d.icon),
                  title: Text(d.label),
                  onTap: () {
                    Navigator.pop(ctx);
                    run();
                  },
                ),
              const Divider(),
              ListTile(
                leading: const Icon(Icons.tune),
                title: const Text('Personalizează meniul și bara'),
                onTap: () {
                  Navigator.pop(ctx);
                  _customize(CustomList.addMenu);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ------------------------------------------------------ metadate notiță

  Future<void> _pickNotebook() async {
    final id = await pickNotebook(context, current: _note.notebookId);
    if (id != null && id != _note.notebookId) {
      _note.notebookId = id;
      await _store.saveNote(_note);
      setState(() {});
    }
  }

  Future<void> _editTags() async {
    final tags = await editTags(context, _note.tags);
    if (tags != null) {
      _note.tags = tags;
      await _store.saveNote(_note);
      setState(() {});
    }
  }

  Future<void> _editReminder() async {
    final result = await pickReminder(context, _note);
    if (result == null) return;
    if (result.remove) {
      await _store.setReminder(_note, null);
    } else if (result.toggleDone) {
      await _store.toggleReminderDone(_note);
    } else {
      await _store.setReminder(_note, result.at);
    }
    setState(() {});
  }

  Future<void> _share() async {
    await _save();
    final text = '${_note.displayTitle}\n\n${_note.plainText.trim()}'
        .replaceAll('￼', '');
    await SharePlus.instance.share(
      ShareParams(text: text, subject: _note.displayTitle),
    );
  }

  void _showInfo() {
    final atts = _store.attachmentsOf(_note.id);
    final words = RegExp(r'\S+').allMatches(_note.plainText).length;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Informații notiță'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Creată: ${formatDateTime(_note.createdAt)}'),
            Text('Modificată: ${formatDateTime(_note.updatedAt)}'),
            Text('Carnet: ${_store.notebook(_note.notebookId)?.name ?? '-'}'),
            Text('Cuvinte: $words'),
            Text(
              'Atașamente: ${atts.length} '
              '(${formatSize(atts.fold(0, (s, a) => s + a.size))})',
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Închide'),
          ),
        ],
      ),
    );
  }

  // ------------------------------------------------------ funcții noi

  /// Înlocuiește conținutul cu un șablon (se poate anula cu ↶).
  void _applyTemplate(NoteTemplate t) {
    final oldLength = _controller.document.length;
    final change = Delta.fromJson(jsonDecode(t.contentJson()) as List)
      ..delete(oldLength);
    _controller.compose(
      change,
      const TextSelection.collapsed(offset: 0),
      ChangeSource.local,
    );
    // titlul doar ca exemplu (gri); se salvează dacă nu scrii altul
    setState(() => _titleHint = t.title(DateTime.now()));
    // cursorul pe primul rând gol al șablonului
    _controller.updateSelection(
      const TextSelection.collapsed(offset: 0),
      ChangeSource.local,
    );
    _editorFocus.requestFocus();
  }

  /// Cuprinsul: titlurile din notiță; atingerea duce la titlul respectiv.
  void _showToc() {
    final headings = <({String text, int offset, int level})>[];
    for (final node in _controller.document.root.children) {
      final level = node.style.attributes[Attribute.header.key]?.value;
      final text = node.toPlainText().trim();
      if (level is int && text.isNotEmpty) {
        headings.add((text: text, offset: node.documentOffset, level: level));
      }
    }
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: headings.isEmpty
            ? const Padding(
                padding: EdgeInsets.fromLTRB(24, 8, 24, 32),
                child: Text(
                  'Notița nu are titluri. Folosește stilul „Titlu” din bara '
                  'de formatare (meniul „Normal”) ca să apară în cuprins.',
                ),
              )
            : ListView(
                shrinkWrap: true,
                children: [
                  const ListTile(
                    title: Text(
                      'Cuprins',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                  for (final h in headings)
                    ListTile(
                      contentPadding: EdgeInsets.only(
                        left: 16.0 + 16 * (h.level - 1),
                        right: 16,
                      ),
                      title: Text(
                        h.text,
                        style: TextStyle(
                          fontWeight: h.level == 1
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                      ),
                      onTap: () {
                        Navigator.pop(ctx);
                        _controller.updateSelection(
                          TextSelection.collapsed(offset: h.offset),
                          ChangeSource.local,
                        );
                        _editorFocus.requestFocus();
                      },
                    ),
                ],
              ),
      ),
    );
  }

  /// Inserează o legătură spre altă notiță, la cursor.
  Future<void> _insertNoteLink() async {
    final target = await pickNoteToLink(context, exceptId: _note.id);
    if (target == null || !mounted) return;
    final label = target.displayTitle;
    final sel = _controller.selection;
    final len = _controller.document.length;
    final index = sel.isValid ? sel.baseOffset.clamp(0, len - 1) : len - 1;
    _controller.replaceText(
      index,
      0,
      label,
      TextSelection.collapsed(offset: index + label.length),
    );
    _controller.formatText(
      index,
      label.length,
      LinkAttribute(noteLink(target.id)),
    );
  }

  /// Linkurile din notiță: cele spre alte notițe se deschid în aplicație,
  /// restul în browser.
  void _openLink(String url) {
    final id = noteIdFromLink(url);
    if (id != null) {
      if (_store.note(id) == null) {
        _toast('Notița legată nu mai există');
        return;
      }
      Navigator.of(
        context,
      ).push(MaterialPageRoute(builder: (_) => NoteEditorScreen(noteId: id)));
      return;
    }
    final uri = Uri.tryParse(url.contains('://') ? url : 'https://$url');
    if (uri != null) launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Future<void> _toggleLock() async {
    final lock = !_note.locked;
    await _store.setLocked(_note, lock);
    if (!mounted) return;
    setState(() {});
    _toast(
      lock
          ? 'Notița e blocată: se deschide doar cu Face ID / amprentă sau parolă'
          : 'Notița nu mai e blocată',
    );
  }

  // ------------------------------------------------------------- AI

  /// Textul notiței pentru AI: conținutul + textul citit din poze/PDF-uri.
  String _aiText() {
    final b = StringBuffer(_controller.document.toPlainText().trim());
    for (final a in _store.attachmentsOf(_note.id)) {
      if (a.ocrText.trim().isNotEmpty) b.write('\n\n${a.ocrText.trim()}');
    }
    return b.toString();
  }

  Future<void> _aiMenu() async {
    final body = _aiText();
    if (body.trim().length < 20) {
      _snack('Notița are prea puțin text pentru asistent.');
      return;
    }
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(
              title: Text('Asistent AI'),
              subtitle: Text(
                'Rulează pe telefon (Apple Intelligence): textul nu pleacă '
                'nicăieri.',
              ),
            ),
            ListTile(
              leading: const Icon(Icons.short_text),
              title: const Text('Rezumă notița'),
              onTap: () => Navigator.pop(ctx, 'sum'),
            ),
            ListTile(
              leading: const Icon(Icons.checklist),
              title: const Text('Extrage ce e de făcut'),
              subtitle: const Text('Ca listă de bifat la finalul notiței'),
              onTap: () => Navigator.pop(ctx, 'tasks'),
            ),
            ListTile(
              leading: const Icon(Icons.title),
              title: const Text('Propune un titlu'),
              onTap: () => Navigator.pop(ctx, 'title'),
            ),
          ],
        ),
      ),
    );
    if (choice == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final title = _title.text.trim().isEmpty ? 'fără titlu' : _title.text;
      switch (choice) {
        case 'sum':
          final r = await OnDeviceAI.summarize(title, body);
          if (!mounted || r.isEmpty) return;
          final put = await _aiResult('Rezumat', r, 'Pune la început');
          if (put == true) {
            _controller.replaceText(0, 0, 'Rezumat: $r\n\n', null);
          }
        case 'tasks':
          final items = await OnDeviceAI.tasks(title, body);
          if (!mounted) return;
          if (items.isEmpty) {
            _snack('Nu am găsit nimic de făcut în notiță.');
            return;
          }
          final put = await _aiResult(
            'De făcut',
            items.map((t) => '☐ $t').join('\n'),
            'Adaugă lista',
          );
          if (put == true) _appendChecklist(items);
        case 'title':
          final r = await OnDeviceAI.title(body);
          if (!mounted || r.isEmpty) return;
          final put = await _aiResult('Titlu propus', r, 'Folosește-l');
          if (put == true) _title.text = r;
      }
    } catch (e) {
      _snack('Asistentul nu a putut răspunde: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool?> _aiResult(String title, String text, String action) =>
      showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: SingleChildScrollView(child: SelectableText(text)),
          actions: [
            TextButton(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: text));
                Navigator.pop(ctx, false);
              },
              child: const Text('Copiază'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(action),
            ),
          ],
        ),
      );

  /// Adaugă la final câte un rând de listă de bifat pentru fiecare sarcină.
  void _appendChecklist(List<String> items) {
    for (final t in items) {
      final doc = _controller.document;
      var at = doc.length - 1;
      final last = doc.toPlainText().split('\n');
      // rândul de la final are text: începem pe un rând nou
      if (last.length >= 2 && last[last.length - 2].isNotEmpty) {
        _controller.replaceText(at, 0, '\n', null);
        at++;
      }
      _controller.replaceText(at, 0, t, null);
      _controller.formatText(at, t.length, Attribute.unchecked);
    }
  }

  void _snack(String text) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(text), persist: false));

  /// Notița aleasă apare în widgetul „Listă” de pe ecranul iPhone-ului.
  Future<void> _showOnWidget() async {
    await HomeWidgetSync.instance.choose(_note.id);
    _snack(
      'Notița apare acum în widgetul „Listă Notițe”. Adaugă widgetul: '
      'apasă lung pe ecranul principal → Editează → Adaugă widget → Notițe.',
    );
  }

  Future<void> _exportPdf() async {
    await _save();
    try {
      final bytes = await notesToPdf(
        [_note],
        _store,
        title: _note.displayTitle,
      );
      await FileOpener.share(
        '${_note.displayTitle}.pdf',
        'application/pdf',
        bytes,
      );
    } catch (e) {
      _toast('Exportul a eșuat: $e');
    }
  }

  Future<void> _moveToTrash() async {
    await _save();
    await _store.trash(_note);
    if (mounted) Navigator.pop(context);
  }

  /// Pe web, formatarea unui rând gol (listă, bifat) rupe legătura dintre
  /// editor și câmpul de text al browserului, iar tastele nu mai ajung.
  /// Refacem legătura după fiecare apăsare în bara de formatare.
  void _reconnectEditorOnWeb() {
    if (!kIsWeb || !_editorHadFocus) return;
    Future.delayed(const Duration(milliseconds: 60), () {
      if (!mounted) return;
      final sel = _controller.selection;
      // Stilul pregătit (ex. bold pe un rând gol) se pierde la o schimbare
      // de selecție, așa că îl păstrăm și îl reaplicăm.
      final toggled = _controller.toggledStyle;
      _editorFocus.unfocus();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _editorFocus.requestFocus();
        if (_controller.selection != sel) {
          _controller.updateSelection(sel, ChangeSource.local);
        }
        _controller.toggledStyle = toggled;
      });
    });
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  // -------------------------------------------------------------- interfață

  @override
  Widget build(BuildContext context) {
    final store = context.watch<NotesStore>();
    final scheme = Theme.of(context).colorScheme;
    final trashed = _note.isTrashed;
    final files = store
        .attachmentsOf(_note.id)
        .where((a) => !a.isImage)
        .toList();

    if (!_revealed) {
      return Scaffold(
        appBar: AppBar(),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.lock_outline, size: 56, color: scheme.primary),
                const SizedBox(height: 12),
                Text(
                  _note.displayTitle,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 6),
                const Text('Notiță blocată', textAlign: TextAlign.center),
                const SizedBox(height: 24),
                FilledButton.icon(
                  onPressed: _unlock,
                  icon: const Icon(Icons.fingerprint),
                  label: const Text('Deblochează'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final wide = MediaQuery.sizeOf(context).width >= kWideWidth;

    // doar în panoul de lângă listă (ecran lat)
    final shell = wide ? context.watch<ShellController?>() : null;

    return PopScope(
      onPopInvokedWithResult: (didPop, _) => _save(),
      child: Scaffold(
        appBar: AppBar(
          titleSpacing: 0,
          leadingWidth: shell == null ? null : 96,
          leading: shell == null
              ? null
              : Row(
                  children: [
                    const BackButton(),
                    IconButton(
                      tooltip: shell.fullscreen
                          ? 'Revino la listă'
                          : 'Notița pe tot ecranul',
                      icon: Icon(
                        shell.fullscreen
                            ? Icons.close_fullscreen
                            : Icons.open_in_full,
                        size: 20,
                      ),
                      onPressed: shell.toggleFullscreen,
                    ),
                  ],
                ),
          title: ActionChip(
            avatar: const Icon(Icons.book_outlined, size: 18),
            label: Text(
              store.notebook(_note.notebookId)?.name ?? 'Carnet',
              overflow: TextOverflow.ellipsis,
            ),
            onPressed: trashed ? null : _pickNotebook,
          ),
          actions: trashed
              ? null
              : [
                  IconButton(
                    tooltip: 'Partajează',
                    icon: Icon(
                      Theme.of(context).platform == TargetPlatform.iOS ||
                              Theme.of(context).platform == TargetPlatform.macOS
                          ? Icons.ios_share
                          : Icons.share_outlined,
                    ),
                    onPressed: _share,
                  ),
                  IconButton(
                    tooltip: _note.pinned ? 'Anulează fixarea' : 'Fixează sus',
                    icon: Icon(
                      _note.pinned ? Icons.push_pin : Icons.push_pin_outlined,
                    ),
                    onPressed: () async {
                      await store.togglePin(_note);
                      setState(() {});
                    },
                  ),
                  IconButton(
                    tooltip: 'Memento',
                    icon: Icon(
                      _note.hasReminder
                          ? Icons.alarm_on
                          : Icons.alarm_add_outlined,
                    ),
                    onPressed: _editReminder,
                  ),
                  PopupMenuButton<String>(
                    onSelected: (v) {
                      switch (v) {
                        case 'tags':
                          _editTags();
                        case 'share':
                          _share();
                        case 'info':
                          _showInfo();
                        case 'trash':
                          _moveToTrash();
                        case 'toc':
                          _showToc();
                        case 'link':
                          _insertNoteLink();
                        case 'lock':
                          _toggleLock();
                        case 'pdf':
                          _exportPdf();
                        case 'ai':
                          _aiMenu();
                        case 'widget':
                          _showOnWidget();
                      }
                    },
                    itemBuilder: (_) => [
                      if (_aiOk)
                        const PopupMenuItem(
                          value: 'ai',
                          child: ListTile(
                            leading: Icon(Icons.auto_awesome_outlined),
                            title: Text('Asistent AI'),
                            subtitle: Text('Rezumat, sarcini, titlu'),
                          ),
                        ),
                      if (HomeWidgetSync.supported && !_note.locked)
                        const PopupMenuItem(
                          value: 'widget',
                          child: ListTile(
                            leading: Icon(Icons.widgets_outlined),
                            title: Text('Arată pe widget'),
                          ),
                        ),
                      const PopupMenuItem(
                        value: 'toc',
                        child: ListTile(
                          leading: Icon(Icons.toc),
                          title: Text('Cuprins'),
                        ),
                      ),
                      const PopupMenuItem(
                        value: 'link',
                        child: ListTile(
                          leading: Icon(Icons.link),
                          title: Text('Legătură spre altă notiță'),
                        ),
                      ),
                      PopupMenuItem(
                        value: 'lock',
                        child: ListTile(
                          leading: Icon(
                            _note.locked
                                ? Icons.lock_open_outlined
                                : Icons.lock_outline,
                          ),
                          title: Text(
                            _note.locked
                                ? 'Deblochează notița'
                                : 'Blochează notița',
                          ),
                        ),
                      ),
                      const PopupMenuItem(
                        value: 'pdf',
                        child: ListTile(
                          leading: Icon(Icons.picture_as_pdf_outlined),
                          title: Text('Exportă ca PDF'),
                        ),
                      ),
                      const PopupMenuDivider(),
                      const PopupMenuItem(
                        value: 'tags',
                        child: ListTile(
                          leading: Icon(Icons.sell_outlined),
                          title: Text('Etichete'),
                        ),
                      ),
                      const PopupMenuItem(
                        value: 'share',
                        child: ListTile(
                          leading: Icon(Icons.share_outlined),
                          title: Text('Partajează textul'),
                        ),
                      ),
                      const PopupMenuItem(
                        value: 'info',
                        child: ListTile(
                          leading: Icon(Icons.info_outline),
                          title: Text('Informații'),
                        ),
                      ),
                      const PopupMenuItem(
                        value: 'trash',
                        child: ListTile(
                          leading: Icon(Icons.delete_outline),
                          title: Text('Mută în coș'),
                        ),
                      ),
                    ],
                  ),
                ],
        ),
        // Cât timp scrii, „+” stă în bara de formatare de jos.
        floatingActionButton: trashed || _toolbarVisible || wide
            ? null
            : FloatingActionButton(
                tooltip: 'Adaugă',
                onPressed: _busy ? null : _showAddMenu,
                child: _busy
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2.5),
                      )
                    : const Icon(Icons.add),
              ),
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, box) {
              // coloana de text, centrată, cu margini late
              final side = wide
                  ? ((box.maxWidth - 820) / 2).clamp(40.0, 600.0)
                  : 16.0;
              final inset = EdgeInsets.symmetric(horizontal: side - 16);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (wide && !trashed) _topBar(scheme),
                  if (trashed)
                    MaterialBanner(
                      content: const Text('Notița este în coș.'),
                      leading: const Icon(Icons.delete_outline),
                      actions: [
                        TextButton(
                          onPressed: () async {
                            await store.restore(_note);
                            if (context.mounted) Navigator.pop(context);
                          },
                          child: const Text('Restaurează'),
                        ),
                      ],
                    ),
                  Padding(
                    padding: EdgeInsets.fromLTRB(side, wide ? 20 : 4, side, 0),
                    child: TextField(
                      controller: _title,
                      textCapitalization: TextCapitalization.sentences,
                      readOnly: trashed,
                      style: wide
                          ? Theme.of(context).textTheme.headlineMedium
                                ?.copyWith(
                                  fontSize: 32,
                                  fontWeight: FontWeight.w700,
                                )
                          : Theme.of(context).textTheme.headlineSmall
                                ?.copyWith(fontWeight: FontWeight.w600),
                      decoration: InputDecoration(
                        hintText: _titleHint ?? 'Titlu',
                        filled: false,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        contentPadding: EdgeInsets.symmetric(vertical: 8),
                      ),
                      textInputAction: TextInputAction.next,
                      onSubmitted: (_) => _editorFocus.requestFocus(),
                    ),
                  ),
                  // și el mereu în arbore, din același motiv ca rândul de mai jos
                  Visibility(
                    visible:
                        _sensitive.isNotEmpty &&
                        !trashed &&
                        !context.watch<AppSettings>().sensitiveIgnored(
                          _note.id,
                        ),
                    child: SensitiveBanner(
                      hits: _sensitive,
                      onMove: _moveSensitive,
                      onIgnore: () =>
                          context.read<AppSettings>().ignoreSensitive(_note.id),
                    ),
                  ),
                  // Mereu prezent în arbore (doar ascuns): altfel dispariția lui
                  // ar muta pozițiile din coloană și editorul s-ar reconstrui.
                  Visibility(
                    visible: _blank && !trashed,
                    child: Container(
                      margin: inset,
                      height: 48,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        children: [
                          Center(
                            child: Text(
                              'Șablon:  ',
                              style: TextStyle(color: scheme.onSurfaceVariant),
                            ),
                          ),
                          // doar iconițe, una lângă alta (numele: la apăsare
                          // lungă / la trecerea cu mouse-ul)
                          for (final d in CustomList.templates.chosen(
                            context.watch<AppSettings>(),
                          ))
                            if (noteTemplates.where((t) => t.name == d.id)
                                case final found when found.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(right: 4),
                                child: Center(
                                  child: IconButton.filledTonal(
                                    tooltip: d.label,
                                    icon: Icon(d.icon, size: 20),
                                    onPressed: () =>
                                        _applyTemplate(found.first),
                                  ),
                                ),
                              ),
                          Center(
                            child: IconButton(
                              tooltip: 'Alege și ordonează șabloanele',
                              icon: const Icon(Icons.tune, size: 20),
                              onPressed: () => _customize(CustomList.templates),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Padding(
                    padding: inset,
                    child: _MetaRow(
                      note: _note,
                      onTags: trashed ? null : _editTags,
                      onReminder: trashed ? null : _editReminder,
                    ),
                  ),
                  Expanded(
                    child: QuillEditor(
                      key: _editorKey,
                      controller: _controller,
                      focusNode: _editorFocus,
                      scrollController: _editorScroll,
                      config: QuillEditorConfig(
                        placeholder: 'Începe să scrii…',
                        padding: EdgeInsets.fromLTRB(side, 12, side, 96),
                        expands: true,
                        embedBuilders: const [AttachmentImageEmbedBuilder()],
                        customLinkPrefixes: const [kNoteLinkPrefix],
                        // Linkurile în culoarea de accent (varianta sobră).
                        customStyles: _editorStyles(scheme, wide),
                        // Legăturile spre notițe se deschid direct, fără meniu.
                        linkActionPickerDelegate: (ctx, link, node) =>
                            noteIdFromLink(link) != null
                            ? Future.value(LinkMenuAction.launch)
                            : defaultLinkActionPickerDelegate(ctx, link, node),
                        onLaunchUrl: _openLink,
                      ),
                    ),
                  ),
                  // Bara de unelte ca în Notele din iOS: o „pastilă” care plutește
                  // deasupra tastaturii, cu iconițe mari și rare; „Aa” deschide
                  // deasupra ei formatarea textului.
                  if (!wide && !trashed && _toolbarVisible) ...[
                    if (_formatOpen)
                      _pill(scheme, [
                        for (final id in formatPanelIds)
                          ?_barButton(
                            [
                              ...formatToolDefs,
                              ...editorToolDefs,
                            ].firstWhere((d) => d.id == id),
                          ),
                        IconButton(
                          tooltip: 'Personalizează bara',
                          icon: const Icon(Icons.tune),
                          onPressed: () => _customize(CustomList.editorBar),
                        ),
                      ]),
                    _pill(
                      scheme,
                      const [],
                      content: _reorderableBar(scheme),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // ordinea și uneltele barei, la vedere
                          IconButton(
                            tooltip: 'Personalizează bara',
                            icon: Icon(
                              Icons.tune,
                              size: 20,
                              color: scheme.onSurfaceVariant,
                            ),
                            onPressed: () => _customize(CustomList.editorBar),
                          ),
                          if (_isMobile)
                            IconButton(
                              tooltip: 'Ascunde tastatura',
                              icon: const Icon(Icons.keyboard_hide_outlined),
                              onPressed: _hideKeyboard,
                            ),
                        ],
                      ),
                    ),
                  ],
                  if (files.isNotEmpty)
                    _FilesBar(
                      files: files,
                      onRemove: trashed
                          ? null
                          : (a) async {
                              await store.removeAttachment(a);
                              setState(() {});
                            },
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

enum _ScanOutput { pdf, text, pdfAndText, images }

class _MetaRow extends StatelessWidget {
  const _MetaRow({required this.note, this.onTags, this.onReminder});

  final Note note;
  final VoidCallback? onTags;
  final VoidCallback? onReminder;

  @override
  Widget build(BuildContext context) {
    final chips = <Widget>[
      if (note.hasReminder)
        InputChip(
          avatar: Icon(
            note.reminderDone ? Icons.check_circle : Icons.alarm,
            size: 18,
          ),
          label: Text(
            formatDate(note.reminderAt!),
            style: note.reminderDone
                ? const TextStyle(decoration: TextDecoration.lineThrough)
                : null,
          ),
          onPressed: onReminder,
        ),
      for (final t in note.tags)
        InputChip(
          avatar: const Icon(Icons.sell_outlined, size: 16),
          label: Text(t),
          onPressed: onTags,
        ),
      // Adăugarea de etichete stă în meniul ⋮; aici apare doar lângă
      // etichetele existente, ca ecranul să rămână aerisit.
      if (onTags != null && note.tags.isNotEmpty)
        ActionChip(
          avatar: const Icon(Icons.add, size: 18),
          label: const Text('Adaugă'),
          onPressed: onTags,
        ),
    ];
    if (chips.isEmpty) return const SizedBox(height: 4);
    return SizedBox(
      height: 48,
      child: ListView.separated(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        scrollDirection: Axis.horizontal,
        itemCount: chips.length,
        separatorBuilder: (_, _) => const SizedBox(width: 6),
        itemBuilder: (_, i) => Center(child: chips[i]),
      ),
    );
  }
}

class _FilesBar extends StatelessWidget {
  const _FilesBar({required this.files, this.onRemove});

  final List<Attachment> files;
  final void Function(Attachment)? onRemove;

  IconData _icon(Attachment a) {
    if (a.mime == 'application/pdf') return Icons.picture_as_pdf_outlined;
    if (a.mime.startsWith('audio/')) return Icons.mic_none;
    if (a.mime.contains('sheet') || a.mime.contains('excel')) {
      return Icons.table_chart_outlined;
    }
    if (a.mime.contains('word') || a.mime.startsWith('text/')) {
      return Icons.description_outlined;
    }
    return Icons.insert_drive_file_outlined;
  }

  @override
  Widget build(BuildContext context) {
    final store = context.read<NotesStore>();
    return Container(
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
        ),
      ),
      height: 64,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(12, 8, 88, 8),
        itemCount: files.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          final a = files[i];
          return InputChip(
            avatar: Icon(_icon(a), size: 20),
            label: Text('${a.name}  ·  ${formatSize(a.size)}'),
            onPressed: () {
              final bytes = store.bytesOf(a.id);
              if (bytes == null) return;
              if (a.mime != 'application/pdf') {
                FileOpener.open(a.name, a.mime, bytes);
                return;
              }
              // PDF: deschidere, semnare, partajare
              showModalBottomSheet(
                context: context,
                builder: (ctx) => SafeArea(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ListTile(
                        leading: const Icon(Icons.picture_as_pdf_outlined),
                        title: Text(a.name),
                        subtitle: Text(formatSize(a.size)),
                      ),
                      const Divider(),
                      ListTile(
                        leading: const Icon(Icons.open_in_new),
                        title: const Text('Deschide'),
                        onTap: () {
                          Navigator.pop(ctx);
                          FileOpener.open(a.name, a.mime, bytes);
                        },
                      ),
                      if (onRemove != null)
                        ListTile(
                          leading: const Icon(Icons.draw_outlined),
                          title: const Text('Semnează'),
                          subtitle: const Text(
                            'Se creează o copie semnată; originalul rămâne',
                          ),
                          onTap: () {
                            Navigator.pop(ctx);
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => PdfSignScreen(attachment: a),
                              ),
                            );
                          },
                        ),
                      ListTile(
                        leading: const Icon(Icons.ios_share),
                        title: const Text('Partajează'),
                        onTap: () {
                          Navigator.pop(ctx);
                          FileOpener.share(a.name, a.mime, bytes);
                        },
                      ),
                    ],
                  ),
                ),
              );
            },
            onDeleted: onRemove == null
                ? null
                : () async {
                    final ok = await confirm(
                      context,
                      'Ștergi atașamentul „${a.name}”?',
                    );
                    if (ok) onRemove!(a);
                  },
          );
        },
      ),
    );
  }
}

/// Panoul de după scanare: alegerea filtrului (cu previzualizarea primei
/// pagini) și a rezultatului.
class _ScanOutputSheet extends StatefulWidget {
  const _ScanOutputSheet({required this.pages});
  final List<ScannedPage> pages;

  @override
  State<_ScanOutputSheet> createState() => _ScanOutputSheetState();
}

class _ScanOutputSheetState extends State<_ScanOutputSheet> {
  ScanFilter _filter = ScanFilter.document;
  final _previews = <ScanFilter, Uint8List>{};

  @override
  void initState() {
    super.initState();
    _preview(_filter);
  }

  Future<void> _preview(ScanFilter f) async {
    if (_previews.containsKey(f)) return;
    final bytes = await enhanceScan(widget.pages.first.bytes, f, maxSide: 900);
    if (mounted) setState(() => _previews[f] = bytes);
  }

  void _pick(_ScanOutput output) =>
      Navigator.pop(context, (output: output, filter: _filter));

  @override
  Widget build(BuildContext context) {
    final pages = widget.pages;
    final withText = pages.where((p) => p.text.trim().isNotEmpty).length;
    final scheme = Theme.of(context).colorScheme;
    final preview = _previews[_filter];
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              pages.length == 1
                  ? 'Pagina scanată'
                  : '${pages.length} pagini scanate',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            Container(
              height: 240,
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(12),
              ),
              alignment: Alignment.center,
              child: preview == null
                  ? const CircularProgressIndicator()
                  : ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Image.memory(preview, fit: BoxFit.contain),
                    ),
            ),
            const SizedBox(height: 12),
            SegmentedButton<ScanFilter>(
              showSelectedIcon: false,
              segments: [
                for (final f in ScanFilter.values)
                  ButtonSegment(value: f, label: Text(f.label)),
              ],
              selected: {_filter},
              onSelectionChanged: (s) {
                setState(() => _filter = s.first);
                _preview(s.first);
              },
            ),
            const SizedBox(height: 4),
            Text(
              withText > 0
                  ? 'Text recunoscut în $withText din ${pages.length} pagini'
                  : 'Nu s-a recunoscut text',
              style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
            ),
            const Divider(height: 24),
            ListTile(
              leading: const Icon(Icons.picture_as_pdf_outlined),
              title: const Text('Salvează ca PDF'),
              subtitle: const Text('Un fișier cu toate paginile, atașat'),
              onTap: () => _pick(_ScanOutput.pdf),
            ),
            ListTile(
              leading: const Icon(Icons.text_snippet_outlined),
              title: const Text('Extrage doar textul'),
              subtitle: const Text('Textul recunoscut, editabil în notiță'),
              enabled: withText > 0,
              onTap: () => _pick(_ScanOutput.text),
            ),
            ListTile(
              leading: const Icon(Icons.library_add_outlined),
              title: const Text('PDF + text'),
              enabled: withText > 0,
              onTap: () => _pick(_ScanOutput.pdfAndText),
            ),
            ListTile(
              leading: const Icon(Icons.image_outlined),
              title: const Text('Imagini în notiță'),
              onTap: () => _pick(_ScanOutput.images),
            ),
          ],
        ),
      ),
    );
  }
}
