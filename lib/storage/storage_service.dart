import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path_provider/path_provider.dart';
import '../models/models.dart';

const _identityKey = 'cn_identity';
const _pinsKey     = 'cn_pins';
const _statsKey    = 'cn_stats';
const _ownedCids   = 'cn_owned_cids';

// ─── Paths ────────────────────────────────────────────────────────

Future<Directory> _docDir() => getApplicationDocumentsDirectory();

Future<String> blockFilePath(String cid) async =>
    '${(await _docDir()).path}/cn_b_$cid';

Future<String> videoFilePath(String cid) async =>
    '${(await _docDir()).path}/cn_v_${cid}.mp4';

// ─── Block I/O ────────────────────────────────────────────────────

Future<void> writeBlock(String cid, Uint8List bytes) async {
  final path = await blockFilePath(cid);
  final f = File(path);
  if (await f.exists()) return;
  await f.writeAsBytes(bytes);
}

Future<Uint8List?> readBlock(String cid) async {
  final path = await blockFilePath(cid);
  final f = File(path);
  if (!await f.exists()) return null;
  return f.readAsBytes();
}

Future<void> deleteBlockFiles(String cid) async {
  try { await File(await blockFilePath(cid)).delete(); } catch (_) {}
  try { await File(await videoFilePath(cid)).delete(); } catch (_) {}
}

Future<bool> videoFileExists(String cid) async {
  return File(await videoFilePath(cid)).exists();
}

Future<String?> localVideoUri(String cid) async {
  final path = await videoFilePath(cid);
  if (await File(path).exists()) return path;
  return null;
}

Future<void> writeVideoFile(String cid, Uint8List bytes) async {
  final path = await videoFilePath(cid);
  final f = File(path);
  if (!await f.exists()) await f.writeAsBytes(bytes);
}

Future<void> copyVideoFile(String sourcePath, String cid) async {
  final dest = await videoFilePath(cid);
  if (!await File(dest).exists()) await File(sourcePath).copy(dest);
}

// ─── Identity ─────────────────────────────────────────────────────

Future<void> saveIdentity(LocalIdentity id) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(_identityKey, jsonEncode(id.toJson()));
}

Future<LocalIdentity?> loadIdentity() async {
  final prefs = await SharedPreferences.getInstance();
  final raw = prefs.getString(_identityKey);
  if (raw == null) return null;
  try { return LocalIdentity.fromJson(jsonDecode(raw)); } catch (_) { return null; }
}

// ─── Owned CIDs (P2P registry) ────────────────────────────────────

Future<List<String>> getOwnedCids() async {
  final prefs = await SharedPreferences.getInstance();
  return prefs.getStringList(_ownedCids) ?? [];
}

Future<void> addOwnedCid(String cid) async {
  final prefs = await SharedPreferences.getInstance();
  final list = prefs.getStringList(_ownedCids) ?? [];
  if (!list.contains(cid)) {
    list.add(cid);
    await prefs.setStringList(_ownedCids, list);
  }
}

Future<void> setOwnedCids(List<String> cids) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setStringList(_ownedCids, cids.toSet().toList());
}

// ─── Pins ─────────────────────────────────────────────────────────

Future<List<PinnedItem>> getPins() async {
  final prefs = await SharedPreferences.getInstance();
  final raw = prefs.getString(_pinsKey);
  if (raw == null) return [];
  try {
    return (jsonDecode(raw) as List)
        .map((e) => PinnedItem.fromJson(e as Map<String, dynamic>))
        .toList();
  } catch (_) { return []; }
}

Future<void> pinItem(PinnedItem item) async {
  final prefs = await SharedPreferences.getInstance();
  final pins = await getPins();
  if (pins.any((p) => p.cid == item.cid)) return;
  pins.add(item);
  await prefs.setString(_pinsKey, jsonEncode(pins.map((p) => p.toJson()).toList()));
}

Future<void> unpinItem(String cid) async {
  final prefs = await SharedPreferences.getInstance();
  final pins  = await getPins();
  final updated = pins.where((p) => p.cid != cid).toList();
  await prefs.setString(_pinsKey, jsonEncode(updated.map((p) => p.toJson()).toList()));
  await deleteBlockFiles(cid);
}

// ─── Stats ────────────────────────────────────────────────────────

Future<Map<String, dynamic>> getStats() async {
  final prefs = await SharedPreferences.getInstance();
  final raw   = prefs.getString(_statsKey);
  final pins  = await getPins();
  final base  = raw != null
      ? (jsonDecode(raw) as Map<String, dynamic>)
      : <String, dynamic>{'peers_served': 0, 'donated_bytes': 0};
  base['pinned_count'] = pins.length;
  base['pinned_bytes'] = pins.fold(0, (s, p) => s + p.sizeBytes);
  return base;
}

Future<void> incrementPeersServed() async {
  final prefs = await SharedPreferences.getInstance();
  final stats = await getStats();
  stats['peers_served'] = ((stats['peers_served'] as int?) ?? 0) + 1;
  await prefs.setString(_statsKey, jsonEncode(stats));
}

Future<void> setDonatedBytes(int bytes) async {
  final prefs = await SharedPreferences.getInstance();
  final stats = await getStats();
  stats['donated_bytes'] = bytes;
  await prefs.setString(_statsKey, jsonEncode(stats));
  final id = await loadIdentity();
  if (id != null) {
    id.donatedBytes = bytes;
    await saveIdentity(id);
  }
}
