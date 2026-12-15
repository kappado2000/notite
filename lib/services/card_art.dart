import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

/// Imaginea unui card (poză sau captură din Google Pay), tăiată la forma unui
/// card (85,6 × 54 mm) și micșorată, ca să încapă în intrarea criptată.
/// Rezultatul e un text `data:image/jpeg;base64,…` (câteva zeci de KB).
class CardArt {
  static const width = 320;
  static const height = 202; // raport 1,586, ca un card real
  static const maxChars = 60000;

  /// Textul imaginii sau `null` dacă fișierul nu e o imagine.
  static Future<String?> fromBytes(Uint8List bytes) => compute(_process, bytes);

  static String? _process(Uint8List bytes) {
    final src = img.decodeImage(bytes);
    if (src == null || src.width < 16 || src.height < 16) return null;
    final ratio = width / height;
    var w = src.width;
    var h = (w / ratio).round();
    if (h > src.height) {
      h = src.height;
      w = (h * ratio).round();
    }
    // mijlocul imaginii, în forma cardului
    final cropped = img.copyCrop(
      src,
      x: (src.width - w) ~/ 2,
      y: (src.height - h) ~/ 2,
      width: w,
      height: h,
    );
    final small = img.copyResize(
      cropped,
      width: width,
      height: height,
      interpolation: img.Interpolation.average,
    );
    for (final quality in [82, 70, 58]) {
      final text =
          'data:image/jpeg;base64,'
          '${base64Encode(img.encodeJpg(small, quality: quality))}';
      if (text.length <= maxChars) return text;
    }
    return null;
  }

  /// Octeții imaginii din text, sau `null` dacă nu e o imagine acceptată.
  static Uint8List? decode(String data) {
    const prefix = 'data:image/jpeg;base64,';
    if (!data.startsWith(prefix) || data.length > maxChars) return null;
    try {
      return base64Decode(data.substring(prefix.length));
    } catch (_) {
      return null;
    }
  }
}
