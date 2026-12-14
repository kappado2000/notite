import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../models/secret_item.dart';
import 'password_tools.dart';

/// Verifică dacă o parolă apare în scurgeri de date publice
/// (Have I Been Pwned, „k-anonymity”): se trimit DOAR primele 5 caractere
/// din amprenta SHA-1 a parolei; parola și amprenta completă nu părăsesc
/// telefonul. Răspunsul e completat cu rânduri false („Add-Padding”), ca
/// nici mărimea lui să nu dezvăluie nimic.
class BreachCheck {
  BreachCheck({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  /// Comun tuturor verificărilor, cât rulează aplicația (doar în memorie):
  /// a doua deschidere a „Repară parolele” nu mai întreabă serviciul.
  static final _cache = <String, Map<String, int>>{};
  static final _cachedAt = <String, DateTime>{};

  /// După o zi întrebăm din nou: o parolă curată ieri poate fi scursă azi.
  static const recheckAfter = Duration(hours: 24);

  /// Conturile cu parola apărută în scurgeri (aceleași reguli ca în
  /// „Repară parolele”: fără aparatele din casă și fără cele ignorate).
  Future<List<SecretItem>> compromisedAccounts(
    Iterable<SecretItem> items,
  ) async {
    final byPassword = <String, List<SecretItem>>{};
    for (final i in items) {
      if ((i.type == SecretType.login || i.type == SecretType.subscription) &&
          i.password.isNotEmpty &&
          !i.ignoreHealth &&
          !isLocalAccount(i)) {
        byPassword.putIfAbsent(i.password, () => []).add(i);
      }
    }
    final entries = byPassword.entries.toList();
    final found = <SecretItem>[];
    for (var k = 0; k < entries.length; k += 8) {
      final batch = entries.skip(k).take(8).toList();
      final counts = await Future.wait(batch.map((e) => timesPwned(e.key)));
      for (var j = 0; j < batch.length; j++) {
        if (counts[j] > 0) found.addAll(batch[j].value);
      }
    }
    return found;
  }

  static String sha1Hex(String password) =>
      sha1.convert(utf8.encode(password)).toString().toUpperCase();

  /// De câte ori a apărut parola în scurgeri (0 = niciodată).
  Future<int> timesPwned(String password) async {
    if (password.isEmpty) return 0;
    final hash = sha1Hex(password);
    final prefix = hash.substring(0, 5);
    final at = _cachedAt[prefix];
    if (at == null || DateTime.now().difference(at) >= recheckAfter) {
      _cache[prefix] = await _range(prefix);
      _cachedAt[prefix] = DateTime.now();
    }
    final suffixes = _cache[prefix]!;
    return suffixes[hash.substring(5)] ?? 0;
  }

  Future<Map<String, int>> _range(String prefix) async {
    final res = await _client
        .get(
          Uri.parse('https://api.pwnedpasswords.com/range/$prefix'),
          headers: {'Add-Padding': 'true'},
        )
        .timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) {
      throw Exception('Serviciul a răspuns cu ${res.statusCode}');
    }
    return parseRange(res.body);
  }

  /// „SUFIX:NUMĂR” pe fiecare rând; rândurile de umplutură au numărul 0.
  static Map<String, int> parseRange(String body) => {
    for (final line in const LineSplitter().convert(body))
      if (line.split(':') case [final s, final n]
          when (int.tryParse(n.trim()) ?? 0) > 0)
        s.trim().toUpperCase(): int.parse(n.trim()),
  };
}
