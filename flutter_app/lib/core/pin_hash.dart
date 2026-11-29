import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// PIN hashing for the on-device lock: PBKDF2-HMAC-SHA256 with a random
/// 16-byte salt. Stored as `pbkdf2$<iterations>$<salt>$<hash>` (base64).
///
/// A 4–6 digit PIN can never resist an offline attack on a stolen device's
/// storage — what it does is stop the person at the counter from opening
/// owner screens. Server-side, staff PINs are separately bcrypt-hashed and
/// rate-limited by the API.
abstract final class PinHash {
  static const defaultIterations = 20000;
  static final _random = Random.secure();

  static bool isValidPin(String pin) => RegExp(r'^\d{4,6}$').hasMatch(pin);

  static String hash(String pin, {int iterations = defaultIterations}) {
    if (!isValidPin(pin)) {
      throw ArgumentError('A PIN is 4 to 6 digits.');
    }
    final salt = Uint8List.fromList(
      List<int>.generate(16, (_) => _random.nextInt(256)),
    );
    final key = _pbkdf2(utf8.encode(pin), salt, iterations);
    return 'pbkdf2\$$iterations\$${base64Encode(salt)}\$${base64Encode(key)}';
  }

  static bool verify(String pin, String stored) {
    final parts = stored.split(r'$');
    if (parts.length != 4 || parts[0] != 'pbkdf2') return false;
    final iterations = int.tryParse(parts[1]);
    if (iterations == null || iterations < 1 || iterations > 1000000) {
      return false;
    }
    final List<int> salt;
    final List<int> expected;
    try {
      salt = base64Decode(parts[2]);
      expected = base64Decode(parts[3]);
    } on FormatException {
      return false;
    }
    final actual = _pbkdf2(utf8.encode(pin), salt, iterations);
    // Constant-time comparison.
    if (actual.length != expected.length) return false;
    var diff = 0;
    for (var i = 0; i < actual.length; i++) {
      diff |= actual[i] ^ expected[i];
    }
    return diff == 0;
  }

  /// One 32-byte block of PBKDF2-HMAC-SHA256 (RFC 8018).
  static List<int> _pbkdf2(List<int> password, List<int> salt, int iterations) {
    final hmac = Hmac(sha256, password);
    var u = hmac.convert([...salt, 0, 0, 0, 1]).bytes;
    final out = List<int>.from(u);
    for (var i = 1; i < iterations; i++) {
      u = hmac.convert(u).bytes;
      for (var j = 0; j < out.length; j++) {
        out[j] ^= u[j];
      }
    }
    return out;
  }
}
