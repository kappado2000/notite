import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../models/secret_item.dart';
import '../utils/format.dart';
import 'note_pdf.dart';

/// Codurile de rezervă 2FA ale tuturor conturilor: lista mereu la zi din
/// aplicație și exportul pe hârtie (PDF).
class RecoveryCodes {
  RecoveryCodes._();

  /// Conturile cu 2FA (cheie sau coduri de rezervă), alfabetic.
  static List<SecretItem> accounts(Iterable<SecretItem> all) =>
      [
        for (final i in all)
          if (i.type == SecretType.login &&
              (i.totp.trim().isNotEmpty || i.recoveryCodes.trim().isNotEmpty))
            i,
      ]..sort(
        (a, b) => a.displayTitle.toLowerCase().compareTo(
          b.displayTitle.toLowerCase(),
        ),
      );

  /// Codurile, câte unul pe rând (fără rândurile goale).
  static List<String> lines(String codes) => [
    for (final l in codes.split('\n'))
      if (l.trim().isNotEmpty) l.trim(),
  ];

  /// Amprenta listei (ce conturi și ce coduri): diferită = s-a schimbat
  /// ceva de la ultimul export.
  static String fingerprint(Iterable<SecretItem> accounts) {
    final parts = [
      for (final i in accounts)
        '${i.id}|${i.displayTitle}|${i.recoveryCodes.trim()}',
    ]..sort();
    return sha256.convert(utf8.encode(parts.join('\n'))).toString();
  }

  static final _code = RegExp(
    r'^\s*(?:\d{1,2}[.)]\s*)?([A-Za-z0-9]{3,10}(?:[ -][A-Za-z0-9]{3,10}){0,2})\s*$',
  );
  static final _header = RegExp(
    r'cod|code|rezerv|recuper|backup|recovery',
    caseSensitive: false,
  );

  static bool _isCode(String l) {
    final m = _code.firstMatch(l);
    if (m == null) return false;
    final v = m[1]!;
    final digits = v.replaceAll(RegExp(r'[^0-9]'), '').length;
    final len = v.replaceAll(RegExp(r'[ -]'), '').length;
    return digits >= 3 && len >= 6 && len <= 20;
  }

  /// Codurile de rezervă scrise în notițele contului: cel mai lung șir de
  /// cel puțin 3 rânduri-cod consecutive (cu titlul de deasupra, dacă e
  /// „Coduri de rezervă…”). Null = nu am găsit.
  static ({String codes, String notes})? fromNotes(String notes) {
    final ls = notes.split('\n');
    var bestStart = -1, bestLen = 0;
    var i = 0;
    while (i < ls.length) {
      if (!_isCode(ls[i])) {
        i++;
        continue;
      }
      var j = i;
      while (j < ls.length && _isCode(ls[j])) {
        j++;
      }
      if (j - i > bestLen) {
        bestStart = i;
        bestLen = j - i;
      }
      i = j;
    }
    if (bestLen < 3) return null;
    var from = bestStart;
    if (from > 0 &&
        _header.hasMatch(ls[from - 1]) &&
        ls[from - 1].length < 80) {
      from--;
    }
    final codes = [
      for (final l in ls.sublist(bestStart, bestStart + bestLen)) l.trim(),
    ].join('\n');
    final rest = [
      ...ls.sublist(0, from),
      ...ls.sublist(bestStart + bestLen),
    ].join('\n').replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
    return (codes: codes, notes: rest);
  }

  // ---- tipul: coduri de rezervă (folosite o dată) sau cheie de recuperare

  /// Semnul pus în fața unui cod de rezervă folosit (rămâne în listă, tăiat).
  static const usedMark = '✓ ';

  /// Fiecare rând: codul și dacă a fost folosit.
  static List<({String code, bool used})> entries(String raw) => [
    for (final l in lines(raw))
      if (l.startsWith(usedMark.trim()))
        (code: l.substring(usedMark.trim().length).trim(), used: true)
      else
        (code: l, used: false),
  ];

  /// Cheie de recuperare = un singur șir lung (Apple, MEGA, Microsoft…),
  /// nu o listă de coduri scurte.
  static bool isKey(String raw) {
    final e = entries(raw);
    if (e.length != 1) return false;
    final compact = e.first.code.replaceAll(RegExp(r'[\s-]'), '');
    return compact.length >= 16;
  }

  static String kindLabel(String raw) =>
      isKey(raw) ? 'Cheie de recuperare' : 'Coduri de rezervă';

  /// Codurile încă bune (nefolosite).
  static int unused(String raw) => entries(raw).where((e) => !e.used).length;

  /// Mai sunt puține coduri bune: e timpul să generezi altele pe site.
  static bool runningLow(String raw) =>
      !isKey(raw) && entries(raw).length >= 4 && unused(raw) <= 2;

  /// Bifează / debifează un cod ca folosit.
  static String setUsed(String raw, String code, bool used) => [
    for (final e in entries(raw))
      e.code == code
          ? (used ? '$usedMark${e.code}' : e.code)
          : (e.used ? '$usedMark${e.code}' : e.code),
  ].join('\n');

  static List<SecretItem> _keys(List<SecretItem> a) => [
    for (final i in a)
      if (i.recoveryCodes.trim().isNotEmpty && isKey(i.recoveryCodes)) i,
  ];
  static List<SecretItem> _codes(List<SecretItem> a) => [
    for (final i in a)
      if (i.recoveryCodes.trim().isNotEmpty && !isKey(i.recoveryCodes)) i,
  ];
  static List<SecretItem> _without(List<SecretItem> a) => [
    for (final i in a)
      if (i.recoveryCodes.trim().isEmpty) i,
  ];

  static String _sub(SecretItem i) => [
    if (i.username.isNotEmpty) i.username,
    if (i.url.isNotEmpty) i.url,
  ].join(' · ');

  static const _warning =
      'Păstrează documentul într-un loc sigur (e necriptat). Fiecare cod de '
      'rezervă merge o singură dată; cheia de recuperare o păstrezi până o '
      'schimbi pe site. Dacă ai generat coduri sau o cheie nouă, cele vechi '
      'nu mai merg: exportă din nou.';

  /// Același conținut ca foaia PDF, ca text simplu (.txt).
  static String text(List<SecretItem> accounts) {
    final b = StringBuffer()
      ..writeln('RECUPERARE CONTURI 2FA – chei și coduri de rezervă')
      ..writeln('Din Notițe · ${formatDateTime(DateTime.now())}')
      ..writeln()
      ..writeln(_warning)
      ..writeln('=' * 60);
    void head(String t) => b
      ..writeln()
      ..writeln(t.toUpperCase())
      ..writeln('-' * 60);
    final keys = _keys(accounts), codes = _codes(accounts);
    if (keys.isNotEmpty) {
      head('Chei de recuperare');
      for (final i in keys) {
        b
          ..writeln()
          ..writeln(i.displayTitle);
        if (_sub(i).isNotEmpty) b.writeln(_sub(i));
        b.writeln('  ${entries(i.recoveryCodes).first.code}');
      }
    }
    if (codes.isNotEmpty) {
      head('Coduri de rezervă');
      for (final i in codes) {
        b
          ..writeln()
          ..writeln(i.displayTitle);
        if (_sub(i).isNotEmpty) b.writeln(_sub(i));
        for (final e in entries(i.recoveryCodes)) {
          b.writeln(
            '  [${e.used ? 'x' : ' '}] ${e.code}'
            '${e.used ? '  (folosit)' : ''}',
          );
        }
      }
    }
    final without = _without(accounts);
    if (without.isNotEmpty) {
      head('Conturi cu 2FA fără chei sau coduri salvate');
      for (final i in without) {
        b.writeln(
          '  - ${i.displayTitle}${i.username.isEmpty ? '' : ' (${i.username})'}',
        );
      }
    }
    return b.toString();
  }

  /// Foaia de printat: cheile, apoi codurile de rezervă (cu căsuțe de
  /// bifat), la final conturile cu 2FA fără nimic salvat.
  static Future<Uint8List> pdf(List<SecretItem> accounts) async {
    final theme = await pdfTheme();
    final mono = pw.Font.courierBold();
    final keys = _keys(accounts), codes = _codes(accounts);
    final without = _without(accounts);
    pw.TextStyle codeStyle(String c, {bool used = false}) => pw.TextStyle(
      font: c.contains(RegExp(r'[^\x00-\x7F]')) ? null : mono,
      fontSize: 11,
      color: used ? PdfColors.grey500 : null,
      decoration: used ? pw.TextDecoration.lineThrough : null,
    );
    pw.Widget section(String t) => pw.Padding(
      padding: const pw.EdgeInsets.only(top: 6, bottom: 6),
      child: pw.Text(
        t,
        style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold),
      ),
    );
    pw.Widget box(SecretItem i, pw.Widget body) => pw.Container(
      width: double.infinity,
      margin: const pw.EdgeInsets.only(bottom: 10),
      padding: const pw.EdgeInsets.all(10),
      decoration: pw.BoxDecoration(
        border: pw.Border.all(color: PdfColors.grey400),
        borderRadius: pw.BorderRadius.circular(4),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(
            i.displayTitle,
            style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold),
          ),
          if (_sub(i).isNotEmpty)
            pw.Text(
              _sub(i),
              style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700),
            ),
          pw.SizedBox(height: 6),
          body,
        ],
      ),
    );
    final doc = pw.Document(
      title: 'Recuperare conturi 2FA',
      creator: 'Notițe',
      theme: theme,
    );
    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(36, 36, 36, 36),
        footer: (ctx) => pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Text(
            'Pagina ${ctx.pageNumber} din ${ctx.pagesCount}',
            style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600),
          ),
        ),
        build: (_) => [
          pw.Text(
            'Recuperare conturi 2FA',
            style: pw.TextStyle(fontSize: 22, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 4),
          pw.Text(
            'Din Notițe · ${formatDateTime(DateTime.now())} · '
            '${keys.length} chei de recuperare · '
            '${codes.length} conturi cu coduri de rezervă',
            style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700),
          ),
          pw.SizedBox(height: 8),
          pw.Container(
            padding: const pw.EdgeInsets.all(8),
            decoration: pw.BoxDecoration(
              border: pw.Border.all(color: PdfColors.grey500),
              borderRadius: pw.BorderRadius.circular(4),
            ),
            child: pw.Text(_warning, style: const pw.TextStyle(fontSize: 9)),
          ),
          pw.SizedBox(height: 10),
          if (keys.isNotEmpty) ...[
            section('Chei de recuperare'),
            for (final i in keys)
              box(
                i,
                pw.Text(
                  entries(i.recoveryCodes).first.code,
                  style: codeStyle(entries(i.recoveryCodes).first.code),
                ),
              ),
          ],
          if (codes.isNotEmpty) ...[
            section('Coduri de rezervă'),
            for (final i in codes)
              box(
                i,
                pw.Wrap(
                  spacing: 18,
                  runSpacing: 4,
                  children: [
                    for (final e in entries(i.recoveryCodes))
                      pw.Text(
                        '[${e.used ? 'x' : ' '}]  ${e.code}',
                        style: codeStyle(e.code, used: e.used),
                      ),
                  ],
                ),
              ),
          ],
          if (without.isNotEmpty) ...[
            section('Conturi cu 2FA fără chei sau coduri salvate'),
            for (final i in without)
              pw.Text(
                '•  ${i.displayTitle}'
                '${i.username.isEmpty ? '' : ' (${i.username})'}',
                style: const pw.TextStyle(fontSize: 10),
              ),
          ],
          if (accounts.isEmpty) pw.Text('Niciun cont cu 2FA.'),
        ],
      ),
    );
    return doc.save();
  }

  // ---- Word (.docx) și Excel (.xlsx), generate direct (Office Open XML)

  static String _x(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;');

  static Uint8List _zip(Map<String, String> files) {
    final a = Archive();
    files.forEach((name, body) {
      final bytes = utf8.encode(body);
      a.addFile(ArchiveFile(name, bytes.length, bytes));
    });
    return Uint8List.fromList(ZipEncoder().encode(a));
  }

  static const _rels =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="@"/>'
      '</Relationships>';

  /// Document Word: titlu, avertizare, secțiunile ca în PDF; codurile cu
  /// căsuțe ☐ / ☒, în font monospațiat.
  static Uint8List docx(List<SecretItem> accounts) {
    final b = StringBuffer();
    void p(
      String text, {
      int size = 22,
      bool bold = false,
      bool mono = false,
      String color = '',
      bool strike = false,
      int after = 60,
    }) {
      b.write(
        '<w:p><w:pPr><w:spacing w:after="$after"/></w:pPr><w:r><w:rPr>'
        '${mono ? '<w:rFonts w:ascii="Consolas" w:hAnsi="Consolas" w:cs="Consolas"/>' : ''}'
        '${bold ? '<w:b/>' : ''}${strike ? '<w:strike/>' : ''}'
        '${color.isEmpty ? '' : '<w:color w:val="$color"/>'}'
        '<w:sz w:val="$size"/></w:rPr>'
        '<w:t xml:space="preserve">${_x(text)}</w:t></w:r></w:p>',
      );
    }

    void account(SecretItem i) {
      p(i.displayTitle, size: 26, bold: true, after: 0);
      if (_sub(i).isNotEmpty) p(_sub(i), size: 18, color: '666666');
    }

    p('Recuperare conturi 2FA', size: 40, bold: true, after: 40);
    p(
      'Din Notițe · ${formatDateTime(DateTime.now())}',
      size: 20,
      color: '666666',
    );
    p(_warning, size: 18, after: 200);
    final keys = _keys(accounts), codes = _codes(accounts);
    if (keys.isNotEmpty) {
      p('Chei de recuperare', size: 30, bold: true, after: 120);
      for (final i in keys) {
        account(i);
        p(
          entries(i.recoveryCodes).first.code,
          mono: true,
          bold: true,
          after: 200,
        );
      }
    }
    if (codes.isNotEmpty) {
      p('Coduri de rezervă', size: 30, bold: true, after: 120);
      for (final i in codes) {
        account(i);
        final e = entries(i.recoveryCodes);
        for (var k = 0; k < e.length; k++) {
          p(
            '${e[k].used ? '☒' : '☐'}  ${e[k].code}',
            mono: true,
            strike: e[k].used,
            color: e[k].used ? '999999' : '',
            after: k == e.length - 1 ? 200 : 0,
          );
        }
      }
    }
    final without = _without(accounts);
    if (without.isNotEmpty) {
      p('Conturi cu 2FA fără chei sau coduri salvate', size: 26, bold: true);
      for (final i in without) {
        p(
          '•  ${i.displayTitle}'
          '${i.username.isEmpty ? '' : ' (${i.username})'}',
          size: 20,
          after: 0,
        );
      }
    }
    return _zip({
      '[Content_Types].xml':
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
          '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
          '<Default Extension="xml" ContentType="application/xml"/>'
          '<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>'
          '</Types>',
      '_rels/.rels': _rels.replaceFirst('@', 'word/document.xml'),
      'word/document.xml':
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
          '<w:body>$b<w:sectPr><w:pgSz w:w="11906" w:h="16838"/>'
          '<w:pgMar w:top="1000" w:right="1000" w:bottom="1000" w:left="1000" w:header="0" w:footer="0" w:gutter="0"/>'
          '</w:sectPr></w:body></w:document>',
    });
  }

  /// Tabel Excel: un rând pe cod (Cont, Utilizator, Site, Tip, Cod / cheie,
  /// Folosit), cu antet fix și filtre.
  static Uint8List xlsx(List<SecretItem> accounts) {
    final rows = <List<String>>[
      ['Cont', 'Utilizator', 'Site', 'Tip', 'Cod / cheie', 'Folosit'],
      for (final i in [..._keys(accounts), ..._codes(accounts)])
        for (final e in entries(i.recoveryCodes))
          [
            i.displayTitle,
            i.username,
            i.url,
            isKey(i.recoveryCodes) ? 'Cheie de recuperare' : 'Cod de rezervă',
            e.code,
            e.used ? 'da' : '',
          ],
      for (final i in _without(accounts))
        [i.displayTitle, i.username, i.url, 'Fără coduri salvate', '', ''],
    ];
    String col(int c) => String.fromCharCode(65 + c);
    final data = StringBuffer();
    for (var r = 0; r < rows.length; r++) {
      data.write('<row r="${r + 1}">');
      for (var c = 0; c < rows[r].length; c++) {
        data.write(
          '<c r="${col(c)}${r + 1}" t="inlineStr"${r == 0 ? ' s="1"' : ''}>'
          '<is><t xml:space="preserve">${_x(rows[r][c])}</t></is></c>',
        );
      }
      data.write('</row>');
    }
    final last = '${col(5)}${rows.length}';
    return _zip({
      '[Content_Types].xml':
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
          '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
          '<Default Extension="xml" ContentType="application/xml"/>'
          '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
          '<Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'
          '<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>'
          '</Types>',
      '_rels/.rels': _rels.replaceFirst('@', 'xl/workbook.xml'),
      'xl/workbook.xml':
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
          'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
          '<sheets><sheet name="Recuperare 2FA" sheetId="1" r:id="rId1"/></sheets>'
          '<definedNames><definedName name="_xlnm._FilterDatabase" localSheetId="0" hidden="1">'
          '\'Recuperare 2FA\'!\$A\$1:\$F\$${rows.length}</definedName></definedNames>'
          '</workbook>',
      'xl/_rels/workbook.xml.rels':
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
          '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>'
          '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>'
          '</Relationships>',
      'xl/styles.xml':
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
          '<fonts count="2"><font><sz val="11"/><name val="Calibri"/></font>'
          '<font><b/><sz val="11"/><name val="Calibri"/></font></fonts>'
          '<fills count="2"><fill><patternFill patternType="none"/></fill>'
          '<fill><patternFill patternType="gray125"/></fill></fills>'
          '<borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>'
          '<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>'
          '<cellXfs count="2"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>'
          '<xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1"/></cellXfs>'
          '<cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles>'
          '</styleSheet>',
      'xl/worksheets/sheet1.xml':
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
          '<sheetViews><sheetView workbookViewId="0"><pane ySplit="1" topLeftCell="A2" '
          'activePane="bottomLeft" state="frozen"/></sheetView></sheetViews>'
          '<cols><col min="1" max="1" width="26" customWidth="1"/>'
          '<col min="2" max="2" width="30" customWidth="1"/>'
          '<col min="3" max="3" width="30" customWidth="1"/>'
          '<col min="4" max="4" width="20" customWidth="1"/>'
          '<col min="5" max="5" width="40" customWidth="1"/>'
          '<col min="6" max="6" width="9" customWidth="1"/></cols>'
          '<sheetData>$data</sheetData>'
          '<autoFilter ref="A1:$last"/>'
          '</worksheet>',
    });
  }
}
