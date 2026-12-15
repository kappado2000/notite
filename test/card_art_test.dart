import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:notite/services/card_art.dart';

void main() {
  test('o imagine mare devine un card 320×202, mică', () async {
    final big = img.Image(width: 1600, height: 1200);
    img.fill(big, color: img.ColorRgb8(200, 30, 30));
    final text = await CardArt.fromBytes(img.encodePng(big));
    expect(text, isNotNull);
    expect(text!.length, lessThan(CardArt.maxChars));
    final bytes = CardArt.decode(text)!;
    final out = img.decodeJpg(bytes)!;
    expect(out.width, 320);
    expect(out.height, 202);
  });

  test('un fișier care nu e imagine e refuzat', () async {
    expect(await CardArt.fromBytes(Uint8List.fromList([1, 2, 3])), isNull);
    expect(CardArt.decode('data:text/html;base64,AAAA'), isNull);
  });
}
