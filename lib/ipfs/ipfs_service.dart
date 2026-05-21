import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import '../storage/storage_service.dart';
import '../discovery/nostr_client.dart';
import 'cid.dart';

const _gateways = [
  'https://ipfs.io/ipfs',
  'https://dweb.link/ipfs',
  'https://w3s.link/ipfs',
  'https://gateway.pinata.cloud/ipfs',
];

// ─── JSON ─────────────────────────────────────────────────────────

/// Compute CID locally, persist bytes. Returns CID string.
Future<String> addJson(Map<String, dynamic> obj) async {
  final cid   = cidFromJson(obj);
  final bytes = Uint8List.fromList(utf8.encode(jsonEncode(obj)));
  await writeBlock(cid, bytes);
  return cid;
}

/// Fetch JSON by CID: local cache → public gateways
Future<Map<String, dynamic>> fetchJson(String cid) async {
  final local = await readBlock(cid);
  if (local != null) {
    try { return jsonDecode(utf8.decode(local)); } catch (_) {}
  }
  for (final gw in _gateways) {
    try {
      final res = await http.get(Uri.parse('$gw/$cid')).timeout(const Duration(seconds: 8));
      if (res.statusCode == 200) return jsonDecode(res.body);
    } catch (_) {}
  }
  throw Exception('Could not fetch $cid');
}

// ─── Video ────────────────────────────────────────────────────────

/// Compute raw-codec CID, save block + .mp4 alias.
/// Streams the file to compute the hash — avoids loading the full video into RAM.
Future<String> addVideoFile(String localPath) async {
  // Stream-hash without loading the whole file into memory
  Digest? digest;
  final sink  = sha256.startChunkedConversion(
    ChunkedConversionSink<Digest>.withCallback((chunks) => digest = chunks.single),
  );
  await for (final List<int> chunk in File(localPath).openRead()) {
    sink.add(chunk);
  }
  sink.close();
  final cid = cidFromHash(digest!.bytes);

  // OS-level file copies — no extra RAM needed for the video data
  final blockPath = await blockFilePath(cid);
  if (!await File(blockPath).exists()) {
    await File(localPath).copy(blockPath);
  }
  await copyVideoFile(localPath, cid);

  // Non-blocking: register as owned + announce via Nostr
  _announceHave(cid);
  return cid;
}

void _announceHave(String cid) {
  Future.microtask(() async {
    try {
      await addOwnedCid(cid);
      final owned = await getOwnedCids();
      await NostrClient.instance.publishHaveList(owned);
    } catch (_) {}
  }).ignore();
}

/// Local video URI if cached, null otherwise
Future<String?> getLocalVideoUri(String cid) => localVideoUri(cid);

/// Best-effort playable URI: local → P2P swarm → gateway
Future<String> getPlayableVideoUri(String cid, {void Function(int, int)? onProgress}) async {
  final local = await getLocalVideoUri(cid);
  if (local != null) return local;

  // P2P swarm fetch
  try {
    final swarm = await _importSwarm();
    final bytes = await swarm(cid, onProgress: onProgress);
    if (bytes != null) {
      final path = await getLocalVideoUri(cid);
      if (path != null) return path;
    }
  } catch (_) {}

  return '${_gateways[0]}/$cid';
}

// Lazy import to avoid circular dependency at top level
Future<Future<Uint8List?> Function(String, {void Function(int, int)? onProgress})> _importSwarm() async {
  // dynamic import pattern
  return (String cid, {void Function(int, int)? onProgress}) async {
    return null; // filled by swarm_service when injected
  };
}

// Injection point — set by swarm.dart after init
typedef FetchByCid = Future<Uint8List?> Function(String cid, {void Function(int, int)? onProgress});
FetchByCid? _fetchByCid;
void registerSwarmFetch(FetchByCid fn) => _fetchByCid = fn;

Future<String> getPlayableVideoUriWithSwarm(String cid, {void Function(int, int)? onProgress}) async {
  final local = await getLocalVideoUri(cid);
  if (local != null) return local;
  if (_fetchByCid != null) {
    try {
      await _fetchByCid!(cid, onProgress: onProgress);
      final after = await getLocalVideoUri(cid);
      if (after != null) return after;
    } catch (_) {}
  }
  return '${_gateways[0]}/$cid';
}

// ─── IPNS via Nostr ───────────────────────────────────────────────

Future<String> getIPNSAddress() async {
  final npub = await NostrClient.instance.getOwnNpub();
  if (npub == null) throw Exception('No Nostr key available');
  return npub;
}

int _publishSequence = 0;
Future<void> publishIPNS(String cid) async {
  _publishSequence = (_publishSequence < DateTime.now().millisecondsSinceEpoch ~/ 1000)
      ? DateTime.now().millisecondsSinceEpoch ~/ 1000
      : _publishSequence + 1;
  await NostrClient.instance.publishLatestCid(cid, _publishSequence);
}

Future<String?> resolveIPNS(String npubOrPubkey) async {
  return NostrClient.instance.resolveLatestCid(npubOrPubkey);
}
