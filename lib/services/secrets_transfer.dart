import 'dart:typed_data';

import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import '../models/secret_item.dart';
import 'full_backup.dart';

/// Rezultatul citirii unui fișier de parole primit.
class TransferResult {
  TransferResult(this.items, this.skipped);

  /// Intrările noi (cu id-uri proprii, gata de adăugat).
  final List<SecretItem> items;

  /// Câte erau deja în contul tău (le păstrezi pe ale tale).
  final int skipped;
}

/// „Trimite parole în alt cont Notițe”: intrările alese, într-un fișier
/// criptat cu o parolă de transfer (aceeași criptare ca backup-ul: PBKDF2 +
/// AES-256-GCM). Cealaltă persoană îl importă în propriul cont.
class SecretsTransfer {
  static const kind = 'secrets-share';
  static const minPasswordLength = 8;

  static String fileName([DateTime? at]) =>
      'Parole-partajate-${DateFormat('yyyy-MM-dd').format(at ?? DateTime.now())}.notite';

  static Future<Uint8List> build(List<SecretItem> items, String password) =>
      FullBackup.encryptWithPassword({
        'kind': kind,
        'v': 1,
        'items': [
          for (final i in items)
            if (!i.isTrashed) i.toMap(),
        ],
      }, password);

  /// Identitatea unei intrări, ca să nu o adăugăm a doua oară.
  static String _key(SecretItem i) => [
    i.type.name,
    i.displayTitle.toLowerCase(),
    i.username.trim().toLowerCase(),
    i.url.trim().toLowerCase(),
    i.last4,
  ].join('|');

  /// Aruncă [FormatException] la parolă greșită sau alt fel de fișier.
  static Future<TransferResult> read(
    Uint8List bytes,
    String password, {
    required Iterable<SecretItem> existing,
  }) async {
    final data = await FullBackup.decrypt(bytes, password);
    if (data['kind'] != kind) {
      throw const FormatException(
        'Fișierul nu e o listă de parole trimisă. Un backup complet se '
        'restaurează din Cont → Backup și spațiu.',
      );
    }
    final have = {for (final i in existing) _key(i)};
    final out = <SecretItem>[];
    var skipped = 0;
    for (final raw in (data['items'] as List? ?? const [])) {
      final m = Map<String, dynamic>.from(raw as Map)
        ..['id'] = const Uuid().v4()
        ..remove('deletedAt')
        ..remove('deletedFrom')
        ..remove('deletedWhy');
      final item = SecretItem.fromMap(m);
      if (!have.add(_key(item))) {
        skipped++;
        continue;
      }
      out.add(item);
    }
    return TransferResult(out, skipped);
  }
}
