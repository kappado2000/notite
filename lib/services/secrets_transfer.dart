import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import '../models/secret_item.dart';
import 'full_backup.dart';

/// Un cont care există deja la cel ce primește, dar cu alte date (de obicei
/// o parolă schimbată). [existing] e intrarea lui, [incoming] cea primită.
class TransferUpdate {
  TransferUpdate(this.existing, this.incoming);
  final SecretItem existing;
  final SecretItem incoming;
}

/// Rezultatul citirii unui fișier de parole primit.
class TransferResult {
  TransferResult(this.items, this.skipped, {this.updates = const []});

  /// Intrările noi (cu id-uri proprii, gata de adăugat).
  final List<SecretItem> items;

  /// Câte erau deja în contul tău, neschimbate.
  final int skipped;

  /// Conturi pe care le ai deja, dar la care expeditorul a schimbat parola
  /// (sau alte date secrete).
  final List<TransferUpdate> updates;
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
            if (!i.isTrashed)
              // cui am mai trimis nu are ce căuta în fișierul altcuiva
              (i.toMap()..remove('sentTo')),
        ],
      }, password);

  /// Câmpurile care contează la „s-a schimbat de când l-am trimis”: ce e
  /// secret și se schimbă în timp.
  static List<String> _secretFields(SecretItem i) => [
    i.password,
    i.totp,
    i.recoveryCodes,
    i.cardNumber,
    i.cardExpiry,
    i.cardCvv,
    i.cardPin,
    i.iban,
  ];

  /// Amprenta conținutului secret al unui cont, legată de id-ul lui (două
  /// conturi cu aceeași parolă nu dau aceeași amprentă). Nu se poate reface
  /// parola din ea.
  static String fingerprint(SecretItem i) => sha256
      .convert(utf8.encode([i.id, ..._secretFields(i)].join('\u0001')))
      .toString();

  /// Destinatarii cărora li s-a mai trimis ceva (din amprentele ținute minte).
  static List<String> recipients(Iterable<SecretItem> items) {
    final out = <String>{};
    for (final i in items) {
      out.addAll(i.sentTo.keys);
    }
    return out.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }

  /// Starea unui cont față de ce i s-a trimis lui [to].
  static SentStatus statusFor(SecretItem i, String to) {
    final sent = i.sentTo[to];
    if (sent == null) return SentStatus.never;
    return sent == fingerprint(i) ? SentStatus.same : SentStatus.changed;
  }

  /// Ține minte că [items] au fost trimise lui [to] în starea de acum.
  static void markSent(Iterable<SecretItem> items, String to) {
    for (final i in items) {
      i.sentTo[to] = fingerprint(i);
    }
  }

  /// Identitatea unei intrări, ca să nu o adăugăm a doua oară.
  static String _key(SecretItem i) => [
    i.type.name,
    i.displayTitle.toLowerCase(),
    i.username.trim().toLowerCase(),
    i.url.trim().toLowerCase(),
    i.last4,
  ].join('|');

  /// Datele secrete diferă între cele două conturi (același cont).
  static bool _secretsDiffer(SecretItem a, SecretItem b) {
    final x = _secretFields(a), y = _secretFields(b);
    for (var n = 0; n < x.length; n++) {
      // un câmp gol în fișier nu șterge ce ai deja
      if (y[n].isNotEmpty && x[n] != y[n]) return true;
    }
    return false;
  }

  /// Pune pe [target] datele secrete primite (cele goale în fișier rămân
  /// cum erau la tine). Parola veche intră în „Parole anterioare” la salvare.
  static void applyUpdate(SecretItem target, SecretItem incoming) {
    if (incoming.password.isNotEmpty) target.password = incoming.password;
    if (incoming.totp.isNotEmpty) target.totp = incoming.totp;
    if (incoming.recoveryCodes.isNotEmpty) {
      target.recoveryCodes = incoming.recoveryCodes;
    }
    if (incoming.cardNumber.isNotEmpty) target.cardNumber = incoming.cardNumber;
    if (incoming.cardExpiry.isNotEmpty) target.cardExpiry = incoming.cardExpiry;
    if (incoming.cardCvv.isNotEmpty) target.cardCvv = incoming.cardCvv;
    if (incoming.cardPin.isNotEmpty) target.cardPin = incoming.cardPin;
    if (incoming.iban.isNotEmpty) target.iban = incoming.iban;
  }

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
    final have = <String, SecretItem>{};
    for (final i in existing) {
      have.putIfAbsent(_key(i), () => i);
    }
    final out = <SecretItem>[];
    final updates = <TransferUpdate>[];
    var skipped = 0;
    for (final raw in (data['items'] as List? ?? const [])) {
      final m = Map<String, dynamic>.from(raw as Map)
        ..['id'] = const Uuid().v4()
        ..remove('deletedAt')
        ..remove('deletedFrom')
        ..remove('deletedWhy')
        ..remove('sentTo');
      final item = SecretItem.fromMap(m);
      final mine = have[_key(item)];
      if (mine == null) {
        have[_key(item)] = item;
        out.add(item);
      } else if (_secretsDiffer(mine, item)) {
        updates.add(TransferUpdate(mine, item));
      } else {
        skipped++;
      }
    }
    return TransferResult(out, skipped, updates: updates);
  }
}

/// Un cont față de ce i s-a trimis unui anumit destinatar.
enum SentStatus { never, same, changed }
