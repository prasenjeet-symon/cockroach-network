import 'dart:typed_data';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:convert/convert.dart';

// Pure-Dart CIDv1 computation.
// No IPFS daemon or external libraries needed.

// CIDv1 with raw codec (0x55) — for video bytes
String cidFromBytes(Uint8List bytes) {
  return cidFromHash(sha256.convert(bytes).bytes);
}

// CIDv1 with raw codec (0x55) — from a pre-computed SHA-256 digest.
// Use this when you already have the hash (e.g., from a streaming computation).
String cidFromHash(List<int> sha256Digest) {
  final mh = Uint8List(34);
  mh[0] = 0x12; mh[1] = 0x20;
  mh.setRange(2, 34, sha256Digest);
  final cid = Uint8List(2 + 34);
  cid[0] = 0x01; cid[1] = 0x55;
  cid.setRange(2, cid.length, mh);
  return _base32Lower(cid);
}

// CIDv1 with json codec (0x0200) — for JSON objects.
// Uses plain JSON encoding so @helia/json can round-trip it.
// CIDv1 = varint(1) + varint(0x0200) + multihash
// varint(0x0200=512): 0x80 0x04  (little-endian base-128)
String cidFromJson(Map<String, dynamic> obj) {
  final bytes  = Uint8List.fromList(utf8.encode(jsonEncode(obj)));
  final digest = sha256.convert(bytes).bytes;
  final mh = Uint8List(34);
  mh[0] = 0x12; mh[1] = 0x20;
  mh.setRange(2, 34, digest);
  final cidFull = Uint8List(3 + 34);
  cidFull[0] = 0x01; cidFull[1] = 0x80; cidFull[2] = 0x04;
  cidFull.setRange(3, cidFull.length, mh);
  return _base32Lower(cidFull);
}

// Bytes of a JSON object encoded the same way as cidFromJson
Uint8List jsonBytes(Map<String, dynamic> obj) =>
    Uint8List.fromList(utf8.encode(jsonEncode(obj)));

String _base32Lower(Uint8List data) {
  const alphabet = 'abcdefghijklmnopqrstuvwxyz234567';
  final sb = StringBuffer();
  var bits = 0, value = 0;
  for (final byte in data) {
    value = (value << 8) | byte;
    bits += 8;
    while (bits >= 5) {
      sb.write(alphabet[(value >> (bits - 5)) & 0x1F]);
      bits -= 5;
    }
  }
  if (bits > 0) {
    sb.write(alphabet[(value << (5 - bits)) & 0x1F]);
  }
  return 'b${sb.toString()}'; // CIDv1 base32lower multibase prefix
}

// Verify that a given CID matches the bytes (raw codec)
bool verifyCid(String cid, Uint8List bytes) {
  try {
    return cidFromBytes(bytes) == cid;
  } catch (_) {
    return false;
  }
}
