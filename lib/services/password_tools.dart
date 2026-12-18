import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart';

import '../models/secret_item.dart';
import 'secret_helpers.dart';

/// Generator de parole cu `Random.secure()`.
class PasswordGenerator {
  static const _lower = 'abcdefghijkmnopqrstuvwxyz';
  static const _upper = 'ABCDEFGHJKLMNPQRSTUVWXYZ';
  static const _digits = '23456789';
  static const _symbols = '!*-_.';
  // Variantele „ambigue” (l, I, O, 0, 1) sunt excluse implicit.
  static const _ambiguous = 'lIO01';

  static String generate({
    int length = 20,
    bool upper = true,
    bool digits = true,
    bool symbols = true,
    bool avoidAmbiguous = true,
  }) {
    final groups = <String>[
      _lower + (avoidAmbiguous ? '' : 'l'),
      if (upper) _upper + (avoidAmbiguous ? '' : 'IO'),
      if (digits) _digits + (avoidAmbiguous ? '' : '01'),
      if (symbols) _symbols,
    ];
    final all = groups.join();
    final r = Random.secure();
    // Câte un caracter din fiecare grup ales, restul la întâmplare.
    final chars = [
      for (final g in groups) g[r.nextInt(g.length)],
      for (var i = groups.length; i < length; i++) all[r.nextInt(all.length)],
    ]..shuffle(r);
    assert(!avoidAmbiguous || !chars.any(_ambiguous.contains));
    return chars.take(length).join();
  }
}

enum Strength {
  weak('Slabă', 0xFFD32F2F),
  fair('Acceptabilă', 0xFFF57C00),
  good('Bună', 0xFF388E3C),
  strong('Foarte bună', 0xFF1B5E20);

  const Strength(this.label, this.color);
  final String label;
  final int color;
}

/// Estimare simplă a puterii: lungime, varietate, tipare evidente.
Strength passwordStrength(String p) {
  if (p.isEmpty) return Strength.weak;
  var classes = 0;
  if (RegExp('[a-z]').hasMatch(p)) classes++;
  if (RegExp('[A-Z]').hasMatch(p)) classes++;
  if (RegExp(r'\d').hasMatch(p)) classes++;
  if (RegExp(r'[^a-zA-Z\d]').hasMatch(p)) classes++;
  final lower = p.toLowerCase();
  const common = [
    'parola',
    'password',
    'qwerty',
    'azerty',
    '123456',
    'abc123',
    'iloveyou',
    'admin',
    'welcome',
    'romania',
  ];
  final obvious =
      common.any(lower.contains) ||
      RegExp(r'(.)\1{3,}').hasMatch(p) ||
      RegExp(r'^\d+$').hasMatch(p);
  if (p.length < 8 || obvious) return Strength.weak;
  if (p.length < 11 || classes <= 2) return Strength.fair;
  if (p.length < 15 || classes == 3) return Strength.good;
  return Strength.strong;
}

/// Rezultatul verificării de securitate a parolelor.
class PasswordReport {
  PasswordReport(this.weak, this.reused, this.old);

  final List<SecretItem> weak;

  /// Grupuri de intrări care folosesc aceeași parolă.
  final List<List<SecretItem>> reused;
  final List<SecretItem> old;

  int get problems => weak.length + reused.length + old.length;

  /// Câte conturi diferite au cel puțin o problemă.
  int get accounts => {
    for (final i in weak) i.id,
    for (final g in reused)
      for (final i in g) i.id,
    for (final i in old) i.id,
  }.length;

  static PasswordReport of(Iterable<SecretItem> items) {
    final logins = items
        .where(
          (i) =>
              (i.type == SecretType.login ||
                  i.type == SecretType.subscription) &&
              i.password.isNotEmpty &&
              !i.ignoreHealth &&
              !isLocalAccount(i),
        )
        .toList();
    final byPassword = <String, List<SecretItem>>{};
    for (final i in logins) {
      byPassword.putIfAbsent(i.password, () => []).add(i);
    }
    final yearAgo = DateTime.now().subtract(const Duration(days: 365));
    return PasswordReport(
      logins
          .where((i) => passwordStrength(i.password) == Strength.weak)
          .toList(),
      byPassword.values
          .where((g) => g.length > 1 && !sharedPasswordIsSafe(g))
          .toList(),
      logins.where((i) => i.passwordChangedAt.isBefore(yearAgo)).toList(),
    );
  }
}

/// Conturi legate între ele care împart aceeași parolă, dar parola e
/// complexă (ca una generată: „Foarte bună”) și FIECARE cont are 2FA cu
/// autentificator: nu se mai semnalează ca „parolă repetată”.
bool sharedPasswordIsSafe(List<SecretItem> group) =>
    group.isNotEmpty &&
    passwordStrength(group.first.password) == Strength.strong &&
    group.every((i) => i.totp.trim().isNotEmpty);

/// Cont din rețeaua de acasă (router, NAS, imprimantă): nu e pe internet,
/// deci nu se numără la riscuri.
bool isLocalAccount(SecretItem i) {
  final h = hostOf(i.url.isNotEmpty ? i.url : i.title);
  if (h.isEmpty) return false;
  final ip = RegExp(r'^(\d+)\.(\d+)\.\d+\.\d+(:\d+)?$').firstMatch(h);
  if (ip != null) {
    final a = int.parse(ip[1]!), b = int.parse(ip[2]!);
    return a == 10 ||
        a == 127 ||
        (a == 192 && b == 168) ||
        (a == 172 && b >= 16 && b <= 31);
  }
  return h == 'localhost' ||
      h.startsWith('localhost:') ||
      h.endsWith('.local') ||
      h.endsWith('.lan');
}

/// Numele „de bază” al unui site: login.yahoo.com, mail.yahoo.com,
/// yahoo.com, yahoo.co.uk → „yahoo”. Fără adresă: primul cuvânt din titlu
/// („Yahoo Mail” → „yahoo”).
String siteBase(SecretItem i) {
  final host = hostOf(i.url).split(':').first;
  if (host.isEmpty) {
    final words = i.title
        .toLowerCase()
        .split(RegExp(r'[^a-z0-9ăâîșțşţ]+'))
        .where((w) => w.isNotEmpty)
        .toList();
    if (words.isEmpty) return '';
    final w = words.first;
    // „www”, „https” din titluri ca „www.yahoo.com”
    return (w == 'www' || w == 'https' || w == 'http') && words.length > 1
        ? words[1]
        : w;
  }
  return _domainLabel(host);
}

const _sharedHosts = {
  'b2clogin.com',
  'azurewebsites.net',
  'onmicrosoft.com',
  'cloudapp.net',
  'github.io',
  'gitlab.io',
  'herokuapp.com',
  'web.app',
  'firebaseapp.com',
  'appspot.com',
  'netlify.app',
  'vercel.app',
  'pages.dev',
  'workers.dev',
  'blogspot.com',
  'wordpress.com',
  'wixsite.com',
  'myshopify.com',
  'cloudfront.net',
  'amazonaws.com',
  'glitch.me',
  'onrender.com',
  'fly.dev',
  'ngrok.io',
  'ngrok-free.app',
  'sharepoint.com',
};

/// Cheile contului (site + utilizator), pe adresa lui și pe „Alte site-uri”
/// — pentru compararea cu alt manager de parole.
Set<String> accountKeys(SecretItem i) => {
  _dupKey(i),
  for (final s in i.sites) _dupKey(i.copy()..url = s),
};

String _domainLabel(String host) {
  if (RegExp(r'^[\d.]+$').hasMatch(host)) return host; // adresă IP
  final p = host.split('.');
  if (p.length < 2) return host;
  const second = {'com', 'co', 'org', 'net', 'gov', 'edu', 'ac', 'nom'};
  // găzduiri comune: fiecare subdomeniu e alt proprietar
  // (afmb2cprod.b2clogin.com ≠ altafirma.b2clogin.com)
  if (p.length >= 3 &&
      _sharedHosts.contains(p.sublist(p.length - 2).join('.'))) {
    return p.sublist(p.length - 3).join('.');
  }
  if (p.length >= 3 && p.last.length == 2 && second.contains(p[p.length - 2])) {
    return p[p.length - 3];
  }
  return p[p.length - 2];
}

/// Utilizatorul pentru comparare: „dr_monipop@yahoo.com” pe Yahoo e tot
/// „dr_monipop”.
String _userKey(String username, String site, String host) {
  final u = username.trim().toLowerCase();
  final at = u.indexOf('@');
  if (at > 0) {
    final domain = u.substring(at + 1);
    // „@yahoo.ro” pe yahoo.com e altă adresă decât „@yahoo.com”
    if (_domainLabel(domain) == site &&
        (host.isEmpty || host == domain || host.endsWith('.$domain'))) {
      return u.substring(0, at);
    }
  }
  return u;
}

/// Contul existent pentru același site și utilizator (ca la dubluri), dacă
/// există — folosit la parolele salvate din completarea automată iOS.
SecretItem? findSameAccount(Iterable<SecretItem> items, SecretItem candidate) {
  if (candidate.username.trim().isEmpty) return null;
  final key = _dupKey(candidate);
  final same = [
    for (final i in items)
      if (i.type == SecretType.login &&
          i.id != candidate.id &&
          _dupKey(i) == key)
        i,
  ];
  // mai multe (cds.exemplu.ro și exemplu.ro): întâi cel de pe aceeași adresă
  final host = _plainHost(candidate.url);
  for (final i in same) {
    if (_plainHost(i.url) == host) return i;
  }
  return same.firstOrNull;
}

String _plainHost(String url) =>
    hostOf(url).split(':').first.replaceFirst(RegExp(r'^www\.'), '');

/// Cheia unui cont pentru dubluri: același site (de bază) și utilizator.
String _dupKey(SecretItem i) {
  final site = siteBase(i);
  final user = _userKey(i.username, site, _plainHost(i.url));
  // același site + același utilizator = același cont, chiar dacă parolele
  // diferă (o copie veche, ex. din import). Fără utilizator nu putem ști,
  // deci atunci doar parola identică le face dubluri.
  return user.isEmpty ? '$site||${i.password}' : '$site|$user';
}

/// Grupurile de conturi identice (de obicei din importuri repetate).
List<List<SecretItem>> duplicateGroups(Iterable<SecretItem> items) {
  final by = <String, List<SecretItem>>{};
  for (final i in items) {
    if (i.type != SecretType.login || i.password.isEmpty) continue;
    by.putIfAbsent(_dupKey(i), () => []).add(i);
  }
  // Intrările fără utilizator (ex. salvate de pe o pagină de schimbare a
  // parolei) se alătură contului site-ului, dacă site-ul are UN SINGUR cont
  // cu utilizator.
  final named = <String, List<String>>{}; // site → chei cu utilizator
  for (final k in by.keys) {
    final parts = k.split('|');
    if (parts[1].isNotEmpty) named.putIfAbsent(parts[0], () => []).add(k);
  }
  // Doar intrările salvate automat (titlu = numele site-ului); una pusă de
  // mână, cu nume propriu („Apple Adi”), rămâne separată.
  for (final k in by.keys.toList()) {
    final parts = k.split('|');
    if (parts[1].isNotEmpty || parts[0].isEmpty) continue;
    final owners = named[parts[0]];
    if (owners == null || owners.length != 1) continue;
    final group = by[k]!;
    final auto = group.where((i) => !hasOwnTitle(i)).toList();
    if (auto.isEmpty) continue;
    by[owners.single]!.addAll(auto);
    group.removeWhere(auto.contains);
    if (group.isEmpty) by.remove(k);
  }
  return by.values.expand(_splitByName).where((g) => g.length > 1).toList();
}

/// Intrările cu nume DIFERITE puse de om („cds.exemplu.ro Adi” și
/// „exemplu.ro Adi”) sunt conturi separate: nu se unesc. Cele cu nume luat
/// din adresă se alătură contului de pe aceeași adresă.
Iterable<List<SecretItem>> _splitByName(List<SecretItem> group) {
  final named = <String, List<SecretItem>>{};
  final auto = <SecretItem>[];
  for (final i in group) {
    if (hasOwnTitle(i)) {
      named.putIfAbsent(i.title.trim().toLowerCase(), () => []).add(i);
    } else {
      auto.add(i);
    }
  }
  if (named.length < 2) return [group];
  final rest = <SecretItem>[];
  for (final a in auto) {
    final at = named.values
        .where((l) => l.any((i) => _plainHost(i.url) == _plainHost(a.url)))
        .toList();
    at.length == 1 ? at.single.add(a) : rest.add(a);
  }
  return [...named.values, rest];
}

/// Titlul a fost dat de om (nu e doar numele site-ului / adresa, cum îl
/// pun salvarea automată și importurile).
bool hasOwnTitle(SecretItem i) {
  String fold(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
  final t = fold(i.title);
  if (t.isEmpty) return false;
  final host = hostOf(i.url).split(':').first;
  // fără adresă, un titlu care e chiar o adresă („www.exemplu.ro”) e automat
  if (host.isEmpty && RegExp(r'^[\w-]+(\.[\w-]+)+$').hasMatch(i.title.trim())) {
    return false;
  }
  final labels = {
    siteBase(i),
    fold(host),
    fold(host.replaceFirst(RegExp(r'^www\.'), '')),
    for (final l in host.split('.')) l,
  }.map(fold);
  return !labels.contains(t);
}

/// Unește un grup de dubluri în intrarea cea mai completă; întoarce
/// intrarea păstrată (cu datele adunate de la celelalte) și cele de șters.
({SecretItem keep, List<SecretItem> remove}) mergeDuplicates(
  List<SecretItem> group, {
  bool Function(SecretItem)? hasAttachments,
}) {
  int richness(SecretItem i) =>
      (hasAttachments?.call(i) == true ? 1000 : 0) +
      (i.favorite ? 50 : 0) +
      (i.totp.isNotEmpty ? 40 : 0) +
      i.custom.length * 10 +
      i.passwordHistory.length * 5 +
      (i.notes.isNotEmpty ? 5 : 0) +
      (i.url.isNotEmpty ? 3 : 0) +
      (i.title.isNotEmpty ? 2 : 0);
  final sorted = [...group]
    ..sort((a, b) {
      final r = richness(b).compareTo(richness(a));
      return r != 0 ? r : a.createdAt.compareTo(b.createdAt);
    });
  final keep = sorted.first.copy();
  // numele: cel dat de om cel mai recent („Apple Adi”), nu cel automat;
  // celelalte nume proprii rămân scrise în notițe
  final named = [...group.where(hasOwnTitle)]
    ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  if (named.isNotEmpty) keep.title = named.first.title;
  final others = {
    for (final o in named)
      if (o.title.trim() != keep.title.trim()) o.title.trim(),
  };
  for (final o in sorted.skip(1)) {
    keep.favorite = keep.favorite || o.favorite;
    if (keep.username.trim().isEmpty) keep.username = o.username;
    if (keep.totp.isEmpty) keep.totp = o.totp;
    if (keep.url.isEmpty) keep.url = o.url;
    if (keep.title.isEmpty) keep.title = o.title;
    if (keep.category.isEmpty) keep.category = o.category;
    final n = o.notes.trim();
    if (n.isNotEmpty && !keep.notes.contains(n)) {
      keep.notes = keep.notes.trim().isEmpty ? n : '${keep.notes.trim()}\n\n$n';
    }
    for (final f in o.custom) {
      if (!keep.custom.any((k) => k.label == f.label && k.value == f.value)) {
        keep.custom.add(f);
      }
    }
    for (final p in o.passwordHistory) {
      if (!keep.passwordHistory.any((k) => k.password == p.password)) {
        keep.passwordHistory.add(p);
      }
    }
  }
  if (others.isNotEmpty) {
    final line = 'Alte denumiri: ${others.join(', ')}';
    if (!keep.notes.contains(line)) {
      keep.notes = keep.notes.trim().isEmpty
          ? line
          : '${keep.notes.trim()}\n\n$line';
    }
  }
  // parola valabilă = cea schimbată cel mai recent; celelalte → istoric.
  // O intrare doar importată are data importului, deci pare „nouă” deși
  // parola poate fi veche: una pusă de tine (schimbată în Notițe sau salvată
  // din browser) trece mereu înaintea ei.
  int mine(SecretItem i) =>
      i.passwordChangedAt.isAfter(i.createdAt) ||
          i.notes.contains('extensia Notițe')
      ? 1
      : 0;
  final newest = [...group]
    ..sort((a, b) {
      final r = mine(b).compareTo(mine(a));
      return r != 0 ? r : b.passwordChangedAt.compareTo(a.passwordChangedAt);
    });
  final current = newest.first;
  if (keep.password != current.password) {
    keep.password = current.password;
    keep.passwordChangedAt = current.passwordChangedAt;
  }
  for (final o in newest.skip(1)) {
    if (o.password != keep.password &&
        !keep.passwordHistory.any((k) => k.password == o.password)) {
      keep.passwordHistory.add(
        PasswordVersion(o.password, current.passwordChangedAt),
      );
    }
  }
  keep.passwordHistory
    ..removeWhere((p) => p.password == keep.password)
    ..sort((a, b) => b.until.compareTo(a.until));
  keep.passwordHistory = keep.passwordHistory.take(10).toList();
  return (keep: keep, remove: sorted.skip(1).toList());
}

/// Copiere în clipboard cu ștergere automată după 30 de secunde.
class SecureClipboard {
  static Timer? _timer;
  static const clearAfter = Duration(seconds: 30);

  static Future<void> copy(String value, {Duration? keepFor}) async {
    await Clipboard.setData(ClipboardData(text: value));
    _timer?.cancel();
    _timer = Timer(keepFor ?? clearAfter, () async {
      try {
        // Ștergem doar dacă între timp nu s-a copiat altceva.
        final now = await Clipboard.getData(Clipboard.kTextPlain);
        if (now?.text == value) {
          await Clipboard.setData(const ClipboardData(text: ''));
        }
      } catch (_) {
        await Clipboard.setData(const ClipboardData(text: ''));
      }
    });
  }
}

/// Validare număr de card (algoritmul Luhn).
bool luhnValid(String digits) {
  if (digits.length < 12) return false;
  var sum = 0;
  var alt = false;
  for (var i = digits.length - 1; i >= 0; i--) {
    var n = int.parse(digits[i]);
    if (alt) {
      n *= 2;
      if (n > 9) n -= 9;
    }
    sum += n;
    alt = !alt;
  }
  return sum % 10 == 0;
}

String cardBrand(String digits) {
  if (digits.startsWith('4')) return 'Visa';
  if (RegExp(r'^(5[1-5]|2[2-7])').hasMatch(digits)) return 'Mastercard';
  if (RegExp(r'^3[47]').hasMatch(digits)) return 'American Express';
  if (RegExp(r'^(50|5[6-9]|6)').hasMatch(digits)) return 'Maestro';
  return '';
}

/// Textul codului QR de conectare la Wi-Fi (scanabil de camera telefonului).
String wifiQrPayload(SecretItem w) {
  String esc(String s) =>
      s.replaceAllMapped(RegExp(r'([\\;,:"])'), (m) => '\\${m[1]}');
  return 'WIFI:T:${w.wifiSecurity};S:${esc(w.username)};'
      'P:${esc(w.password)};${w.wifiHidden ? 'H:true;' : ''};';
}
