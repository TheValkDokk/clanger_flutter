import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// Hard cap for one sealed report (screenshot included).
const int maxEnvelopeBytes = 4 * 1024 * 1024;

const List<int> _magic = [0x53, 0x51, 0x4b, 0x31]; // SQK1
const int _version = 1;
const int _headerLength = 18;
const int _nonceLength = 12;

/// A report ready to be uploaded, with the key that opens it.
class SealedReport {
  SealedReport({required this.envelope, required this.key});

  /// `SQK1 | version | flags | nonce | AES-256-GCM ciphertext + tag`.
  final Uint8List envelope;

  /// 32 random bytes; travels only in the link's `#k=` fragment.
  final Uint8List key;
}

/// Why a report could not be sealed.
class EnvelopeTooLargeException implements Exception {
  EnvelopeTooLargeException(this.bytes);

  final int bytes;

  @override
  String toString() =>
      'EnvelopeTooLargeException: $bytes bytes (limit $maxEnvelopeBytes)';
}

Uint8List randomBytes(int length) {
  final source = Random.secure();
  return Uint8List.fromList(
    List<int>.generate(length, (_) => source.nextInt(256)),
  );
}

/// `[uint32_be json_length][json][png]`, so the viewer can find both without
/// parsing the picture.
Uint8List buildPayload(Uint8List json, Uint8List? png) {
  final out = Uint8List(4 + json.length + (png?.length ?? 0));
  ByteData.sublistView(out).setUint32(0, json.length, Endian.big);
  out.setRange(4, 4 + json.length, json);
  if (png != null) out.setRange(4 + json.length, out.length, png);
  return out;
}

/// Encrypts [plain] with AES-256-GCM. The first six header bytes are the
/// additional authenticated data, so the version and flags cannot be edited
/// without breaking the tag.
Future<Uint8List> sealPayload({
  required Uint8List plain,
  required Uint8List key,
  required Uint8List nonce,
  int flags = 0,
}) async {
  final header = Uint8List(_headerLength)
    ..setRange(0, 4, _magic)
    ..[4] = _version
    ..[5] = flags
    ..setRange(6, _headerLength, nonce);
  final box = await AesGcm.with256bits().encrypt(
    plain,
    secretKey: SecretKey(key),
    nonce: nonce,
    aad: header.sublist(0, 6),
  );
  final body = box.concatenation(nonce: false);
  final envelope = Uint8List(_headerLength + body.length)
    ..setRange(0, _headerLength, header)
    ..setRange(_headerLength, _headerLength + body.length, body);
  if (envelope.length > maxEnvelopeBytes) {
    throw EnvelopeTooLargeException(envelope.length);
  }
  return envelope;
}

/// Opens a sealed report. Used by tests; the real reader is the web viewer.
Future<Uint8List> openPayload(Uint8List envelope, Uint8List key) async {
  if (envelope.length <= _headerLength) {
    throw ArgumentError('Not a clanger envelope');
  }
  final header = envelope.sublist(0, _headerLength);
  final concatenated = envelope.sublist(_headerLength);
  if (concatenated.length <= 16) throw ArgumentError('Not a clanger envelope');
  // The envelope keeps ciphertext and tag concatenated; SecretBox wants them
  // apart.
  final box = SecretBox(
    concatenated.sublist(0, concatenated.length - 16),
    nonce: envelope.sublist(6, _headerLength),
    mac: Mac(concatenated.sublist(concatenated.length - 16)),
  );
  final clear = await AesGcm.with256bits().decrypt(
    box,
    secretKey: SecretKey(key),
    aad: header.sublist(0, 6),
  );
  return Uint8List.fromList(clear);
}

/// Seals a manifest and the screenshot together with a fresh key.
Future<SealedReport> sealReport({
  required Map<String, Object?> manifest,
  required Uint8List? png,
}) async {
  final payload = buildPayload(
    Uint8List.fromList(utf8.encode(jsonEncode(manifest))),
    png,
  );
  final key = randomBytes(32);
  final envelope = await sealPayload(
    plain: payload,
    key: key,
    nonce: randomBytes(_nonceLength),
  );
  return SealedReport(envelope: envelope, key: key);
}

/// `<origin>/r/<id>#k=<base64url key, no padding>`. Browsers never send the
/// fragment to a server, so the key stays out of the backend.
String buildReportLink({
  required String origin,
  required String id,
  required Uint8List key,
}) {
  final base = origin.endsWith('/')
      ? origin.substring(0, origin.length - 1)
      : origin;
  final k = base64Url.encode(key).replaceAll('=', '');
  return '$base/r/${Uri.encodeComponent(id)}#k=$k';
}
