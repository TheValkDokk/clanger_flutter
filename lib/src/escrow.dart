import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// Leaves the server a copy of a report key, wrapped to its X25519 public key,
/// so the dashboard inbox can open reports. The upload attaches it as a header;
/// if the server cannot keep it the report is still readable from its link.
class Escrow {
  Escrow._();

  static Future<Uint8List?>? _publicKey;
  static String? _endpoint;

  /// The key the server published, fetched once per endpoint.
  static Future<Uint8List?> publicKey(String endpoint) {
    if (_endpoint == endpoint && _publicKey != null) return _publicKey!;
    _endpoint = endpoint;
    return _publicKey = _fetch(endpoint);
  }

  static Future<Uint8List?> _fetch(String endpoint) async {
    final base = endpoint.endsWith('/')
        ? endpoint.substring(0, endpoint.length - 1)
        : endpoint;
    final client = HttpClient();
    try {
      final request = await client.getUrl(Uri.parse('$base/api/escrow-key'));
      final response = await request.close();
      if (response.statusCode != 200) return null;
      final body = await response.transform(utf8.decoder).join();
      final json = jsonDecode(body) as Map<String, Object?>;
      final value = json['public'] as String?;
      if (value == null) return null;
      final padded = value.padRight((value.length + 3) ~/ 4 * 4, '=');
      return Uint8List.fromList(base64Url.decode(padded));
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// `[ephemeral public 32][nonce 12][AES-256-GCM ciphertext + tag]`, or null
  /// when the server has no key (older build) or escrow is off.
  static Future<String?> sealKey({
    required String endpoint,
    required Uint8List key,
  }) async {
    final serverKey = await publicKey(endpoint);
    if (serverKey == null || serverKey.length != 32) return null;
    final ephemeral = await X25519().newKeyPair();
    final ephemeralPublic = (await ephemeral.extractPublicKey()).bytes;
    final shared = await X25519().sharedSecretKey(
      keyPair: ephemeral,
      remotePublicKey: SimplePublicKey(serverKey, type: KeyPairType.x25519),
    );
    final nonce = _randomBytes(12);
    final label = <int>[...ephemeralPublic, ...nonce];
    final derived = await Hkdf(hmac: Hmac.sha256(), outputLength: 32).deriveKey(
      secretKey: shared,
      nonce: nonce,
      info: const [
        0x73,
        0x71,
        0x6b,
        0x2d,
        0x65,
        0x73,
        0x63,
        0x72,
        0x6f,
        0x77,
        0x2d,
        0x31,
      ],
    );
    final box = await AesGcm.with256bits().encrypt(
      key,
      secretKey: derived,
      nonce: nonce,
      aad: label,
    );
    final sealed = <int>[
      ...ephemeralPublic,
      ...nonce,
      ...box.cipherText,
      ...box.mac.bytes,
    ];
    return base64Url.encode(sealed).replaceAll('=', '');
  }

  static Uint8List _randomBytes(int length) {
    final source = Random.secure();
    return Uint8List.fromList(
      List<int>.generate(length, (_) => source.nextInt(256)),
    );
  }
}
