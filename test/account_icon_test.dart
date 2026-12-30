import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:notite/models/secret_item.dart';
import 'package:notite/services/card_art.dart';

void main() {
  test(
    'iconița contului: poză dreptunghiulară -> pătrat PNG mic, dus-întors',
    () async {
      final src = img.Image(width: 300, height: 180);
      img.fill(src, color: img.ColorRgb8(200, 30, 30));
      final text = await AccountIcon.fromBytes(img.encodePng(src));
      expect(text, isNotNull);
      expect(text!.startsWith('data:image/png;base64,'), isTrue);
      expect(text.length <= AccountIcon.maxChars, isTrue);
      final bytes = AccountIcon.decode(text)!;
      expect(identical(bytes, AccountIcon.decode(text)), isTrue);
      final back = img.decodePng(bytes)!;
      expect(back.width, back.height);

      final now = DateTime(2026, 12, 30);
      final item = SecretItem(
        id: 'x',
        type: SecretType.login,
        createdAt: now,
        updatedAt: now,
      )..customIcon = text;
      expect(item.copy().customIcon, text);
      expect(
        SecretItem(
          id: 'y',
          type: SecretType.login,
          createdAt: now,
          updatedAt: now,
        ).toMap().containsKey('customIcon'),
        isFalse,
      );
    },
  );

  test('fișier care nu e imagine -> null', () async {
    expect(await AccountIcon.fromBytes(Uint8List.fromList([1, 2, 3])), isNull);
  });
}
