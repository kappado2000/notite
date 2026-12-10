import 'password_tools.dart';

/// O bucată de text din notiță de ascuns după mutarea în Parole.
class SensitiveSpan {
  const SensitiveSpan(this.start, this.end, this.mask);
  final int start;
  final int end;
  final String mask;
}

enum SensitiveKind { card, password }

/// Un card sau o parolă găsite în textul unei notițe.
class SensitiveHit {
  SensitiveHit({
    required this.kind,
    required this.spans,
    this.label = '',
    this.cardNumber = '',
    this.expiry = '',
    this.cvv = '',
    this.username = '',
    this.password = '',
  });

  final SensitiveKind kind;
  final List<SensitiveSpan> spans;

  /// Ce scrie lângă card (ex. „Banca X Visa”).
  final String label;

  /// Cifrele în grupuri de 4.
  final String cardNumber;

  /// LL/AA.
  final String expiry;
  final String cvv;
  final String username;
  final String password;

  String get lastDigits {
    final d = cardNumber.replaceAll(' ', '');
    return d.length < 4 ? d : d.substring(d.length - 4);
  }

  /// Descriere fără datele secrete.
  String get summary => kind == SensitiveKind.card
      ? [
          if (label.isNotEmpty) label,
          '•••• $lastDigits',
          if (expiry.isNotEmpty) 'expiră $expiry',
          if (cvv.isNotEmpty) 'cu CVV',
        ].join(' · ')
      : ['Parolă', if (username.isNotEmpty) username, '••••••'].join(' · ');
}

/// Legat (13–19 cifre) sau în grupuri ca pe card (4-4-4-4, Amex 4-6-5) —
/// grupuri fixe, ca să nu înghită data sau CVV-ul scrise după el.
final _card = RegExp(
  r'(?<![A-Za-z0-9])(?=[2-6])(?:\d{13,19}'
  r'|\d{4}[ \-]\d{6}[ \-]\d{5}'
  r'|\d{4}(?:[ \-]\d{4}){2}[ \-]\d{1,4})(?![A-Za-z0-9])',
);
final _expiry = RegExp(
  r'(?<![\d/.])(0[1-9]|1[0-2]) ?/ ?(20\d\d|\d\d)(?![\d/.])',
);
final _cvv = RegExp(
  r'(?:cvv2?|cvc2?)\s*[:=\-]?\s*(\d{3,4})(?!\d)',
  caseSensitive: false,
);
final _password = RegExp(
  r'^[ \t]*(?:parola|parolă|password|pass|pwd)[ \t]*[:=][ \t]*(\S{4,})[ \t]*$',
  caseSensitive: false,
  multiLine: true,
);
final _user = RegExp(
  r'^[ \t]*(?:(?:user(?:name)?|utilizator|e-?mail|cont|login)[ \t]*[:=][ \t]*(\S+)'
  r'|(\S+@\S+\.\w{2,}))[ \t]*$',
  caseSensitive: false,
);

/// Caută carduri (număr verificat Luhn, cu expirare și CVV din apropiere) și
/// parole scrise ca „parola: …”. Pozițiile sunt în [text].
List<SensitiveHit> findSensitive(String text) {
  final hits = <SensitiveHit>[];
  final cards = [
    for (final m in _card.allMatches(text))
      if (luhnValid(m[0]!.replaceAll(RegExp(r'[ \-]'), ''))) m,
  ];
  for (var i = 0; i < cards.length; i++) {
    final m = cards[i];
    final digits = m[0]!.replaceAll(RegExp(r'[ \-]'), '');
    final spans = [
      SensitiveSpan(
        m.start,
        m.end,
        '•••• ${digits.substring(digits.length - 4)}',
      ),
    ];

    // Expirarea și CVV-ul: pe același rând sau pe următoarele două, dar nu
    // dincolo de cardul următor.
    var limit = m.end;
    for (var line = 0; line < 3 && limit < text.length; line++) {
      final next = text.indexOf('\n', limit + (line == 0 ? 0 : 1));
      limit = next < 0 ? text.length : next;
    }
    if (i + 1 < cards.length && cards[i + 1].start < limit) {
      limit = cards[i + 1].start;
    }
    final after = text.substring(m.end, limit);

    var expiry = '';
    var cvv = '';
    final e = _expiry.firstMatch(after);
    if (e != null) {
      final year = e[2]!;
      expiry = '${e[1]}/${year.substring(year.length - 2)}';
      spans.add(SensitiveSpan(m.end + e.start, m.end + e.end, '••/••'));
    }
    final named = _cvv.firstMatch(after);
    // fără „CVV”: cele 3 cifre de după expirare (același rând sau următorul)
    final bare = e == null
        ? null
        : RegExp(r'^[ \t,;|\-]*(?:\r?\n[ \t]*)?(\d{3})(?![\d.,/\-])')
              .firstMatch(after.substring(e.end));
    if (named != null) {
      cvv = named[1]!;
      final end = m.end + named.end;
      spans.add(SensitiveSpan(end - cvv.length, end, '•••'));
    } else if (bare != null) {
      cvv = bare[1]!;
      final end = m.end + e!.end + bare.end;
      spans.add(SensitiveSpan(end - cvv.length, end, '•••'));
    }

    // Numele cardului: ce e înaintea numărului, altfel rândul de deasupra.
    final lineStart = text.lastIndexOf('\n', m.start) + 1;
    var label = text.substring(lineStart, m.start);
    if (label.trim().isEmpty && lineStart > 1) {
      final prev = text.lastIndexOf('\n', lineStart - 2) + 1;
      label = text.substring(prev, lineStart - 1);
      if (RegExp(r'\d{3}').hasMatch(label)) label = '';
    }
    label = label.replaceAll(RegExp(r'[\s:=\-–]+$'), '').trim();
    if (label.length > 40) label = '';

    hits.add(
      SensitiveHit(
        kind: SensitiveKind.card,
        spans: spans,
        label: label,
        cardNumber: [
          for (var k = 0; k < digits.length; k += 4)
            digits.substring(k, (k + 4).clamp(0, digits.length)),
        ].join(' '),
        expiry: expiry,
        cvv: cvv,
      ),
    );
  }

  for (final m in _password.allMatches(text)) {
    final value = m[1]!;
    if (value.contains('•')) continue; // deja ascunsă
    final start = m.start + m[0]!.lastIndexOf(value);
    // utilizatorul: pe unul din cele două rânduri de deasupra
    var username = '';
    final above = text.substring(0, m.start).split('\n');
    if (above.isNotEmpty) above.removeLast();
    for (final line in above.reversed.take(2)) {
      final u = _user.firstMatch(line);
      if (u != null) {
        username = u[1] ?? u[2] ?? '';
        break;
      }
    }
    hits.add(
      SensitiveHit(
        kind: SensitiveKind.password,
        spans: [SensitiveSpan(start, start + value.length, '••••••')],
        username: username,
        password: value,
      ),
    );
  }
  return hits;
}
