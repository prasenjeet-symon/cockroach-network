import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:convert';
import 'dart:math';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:crypto/crypto.dart';
import '../storage/storage_service.dart';
import '../discovery/nostr_client.dart';
import '../identity/identity_service.dart';
import 'protocol.dart';

// ─── Internal result types ────────────────────────────────────────

class _Manifest {
  final int totalBytes;
  final int totalChunks;
  const _Manifest(this.totalBytes, this.totalChunks);
}

class _PeerOffer {
  final String from;
  final String sessionId;
  final String sdp;
  const _PeerOffer(this.from, this.sessionId, this.sdp);
}

class _FetchResult {
  final bool ok;
  final _Manifest? manifest;
  final List<(int, Uint8List)> chunks;
  const _FetchResult({required this.ok, this.manifest, required this.chunks});
}

// ─── Helpers ──────────────────────────────────────────────────────

final _rng = Random.secure();
String _newSessionId() =>
    List.generate(8, (_) => _rng.nextInt(36).toRadixString(36)).join();

const _iceServers = [
  {'urls': 'stun:stun.l.google.com:19302'},
  {'urls': 'stun:stun1.l.google.com:19302'},
  {'urls': 'stun:stun.cloudflare.com:3478'},
];

bool _verifyCid(String cid, Uint8List bytes) {
  try {
    final digest   = sha256.convert(bytes).bytes;
    final mh       = Uint8List(34)..[0] = 0x12..[1] = 0x20;
    mh.setRange(2, 34, digest);
    final cidBytes = Uint8List(2 + 34)..[0] = 0x01..[1] = 0x55;
    cidBytes.setRange(2, cidBytes.length, mh);
    const alpha = 'abcdefghijklmnopqrstuvwxyz234567';
    final sb = StringBuffer('b');
    var bits = 0, value = 0;
    for (final byte in cidBytes) {
      value = (value << 8) | byte;
      bits += 8;
      while (bits >= 5) { sb.write(alpha[(value >> (bits - 5)) & 0x1F]); bits -= 5; }
    }
    if (bits > 0) sb.write(alpha[(value << (5 - bits)) & 0x1F]);
    return sb.toString() == cid;
  } catch (_) { return false; }
}

RTCIceCandidate _iceFromMap(Map<String, dynamic> m) => RTCIceCandidate(
  m['candidate'] as String? ?? '',
  m['sdpMid'] as String?,
  m['sdpMLineIndex'] as int?,
);

// ─── Leecher ──────────────────────────────────────────────────────

typedef ProgressFn = void Function(int received, int total);

Future<Uint8List?> fetchByCID(
  String cid, {
  ProgressFn? onProgress,
  int maxPeers = 4,
}) async {
  final cached = await readBlock(cid);
  if (cached != null) return cached;

  final myKp     = await ensureNostrKeypair();
  final myPubHex = myKp['pubkey']!;
  final offers   = <_PeerOffer>[];

  final offerUnsub = await NostrClient.instance.onSignalingForMe((ev) {
    if (ev.kind != 20101) return;
    final c = ev.tag('cid');
    if (c != cid) return;
    final s = ev.tag('session');
    if (s == null) return;
    offers.add(_PeerOffer(ev.pubkey, s, ev.content));
  });

  await NostrClient.instance.publishWant(cid);
  await Future.delayed(const Duration(milliseconds: 3500));
  offerUnsub();

  if (offers.isEmpty) return null;

  // De-duplicate and limit
  final seen  = <String>{};
  final peers = <_PeerOffer>[];
  for (final o in offers) {
    if (seen.contains(o.from)) continue;
    seen.add(o.from);
    peers.add(o);
    if (peers.length >= maxPeers) break;
  }

  // Probe first peer for manifest
  final probe = await _fetchFromPeer(cid, peers[0], myPubHex, -1, -1, onProgress);
  if (!probe.ok || probe.manifest == null) return null;

  final totalChunks = probe.manifest!.totalChunks;
  final totalBytes  = probe.manifest!.totalBytes;
  final chunksMap   = <int, Uint8List>{};
  for (final c in probe.chunks) chunksMap[c.$1] = c.$2;

  // Range requests to remaining peers
  final remaining = peers.sublist(1);
  if (remaining.isNotEmpty && chunksMap.length < totalChunks) {
    final missing   = <int>[for (var i = 0; i < totalChunks; i++) if (!chunksMap.containsKey(i)) i];
    final slice     = (missing.length / (remaining.length + 1)).ceil();
    await Future.wait(List.generate(remaining.length, (idx) async {
      final start = idx * slice;
      if (start >= missing.length) return;
      final end = ((idx + 1) * slice - 1).clamp(0, missing.length - 1) as int;
      final res = await _fetchFromPeer(cid, remaining[idx], myPubHex, missing[start], missing[end], onProgress);
      if (res.ok) for (final c in res.chunks) chunksMap[c.$1] = c.$2;
    }));
  }

  if (chunksMap.length < totalChunks) return null;

  // Reassemble
  final out = Uint8List(totalBytes);
  var off = 0;
  for (var i = 0; i < totalChunks; i++) {
    final chunk = chunksMap[i];
    if (chunk == null) return null;
    out.setRange(off, off + chunk.length, chunk);
    off += chunk.length;
  }

  if (!_verifyCid(cid, out)) return null;

  await writeBlock(cid, out);
  await writeVideoFile(cid, out);
  unawaited(_promoteToSeeder(cid));
  return out;
}

Future<_FetchResult> _fetchFromPeer(
  String cid,
  _PeerOffer peer,
  String myPubHex,
  int start,
  int end,
  ProgressFn? onProgress,
) async {
  final chunks  = <(int, Uint8List)>[];
  _Manifest? manifest;
  final pc      = await createPeerConnection({'iceServers': _iceServers});
  final channelCompleter = Completer<RTCDataChannel?>();

  pc.onDataChannel = (ch) => channelCompleter.complete(ch);
  pc.onIceCandidate = (cand) async {
    if (cand.candidate != null) {
      await NostrClient.instance.publishIce(
          peer.from, cid, peer.sessionId, jsonEncode(cand.toMap()));
    }
  };

  await pc.setRemoteDescription(RTCSessionDescription(peer.sdp, 'offer'));
  final answer = await pc.createAnswer();
  await pc.setLocalDescription(answer);
  await NostrClient.instance.publishAnswer(peer.from, cid, peer.sessionId, answer.sdp ?? '');

  final iceUnsub = await NostrClient.instance.onSignalingForMe((ev) {
    if (ev.kind != 20103 || ev.tag('session') != peer.sessionId) return;
    try { pc.addCandidate(_iceFromMap(jsonDecode(ev.content) as Map<String, dynamic>)); }
    catch (_) {}
  });

  final channel = await channelCompleter.future.timeout(
    const Duration(seconds: 12), onTimeout: () => null);

  if (channel == null) {
    iceUnsub(); await pc.close();
    return _FetchResult(ok: false, chunks: chunks);
  }

  final done = Completer<bool>();

  channel.onMessage = (RTCDataChannelMessage msg) {
    try {
      final Uint8List bytes = msg.isBinary
          ? msg.binary
          : Uint8List.fromList(utf8.encode(msg.text));
      if (isControlFrame(bytes)) {
        final ctrl = decodeControl(utf8.decode(bytes));
        if (ctrl is ManifestMsg) manifest = _Manifest(ctrl.totalBytes, ctrl.totalChunks);
        else if (ctrl is EndMsg && !done.isCompleted)   done.complete(true);
        else if (ctrl is ErrorMsg && !done.isCompleted) done.complete(false);
      } else {
        final decoded = decodeChunk(bytes);
        if (decoded != null) {
          chunks.add(decoded);
          if (onProgress != null && manifest != null) {
            onProgress(chunks.fold(0, (s, c) => s + c.$2.length), manifest!.totalBytes);
          }
        }
      }
    } catch (_) {}
  };

  channel.onDataChannelState = (state) {
    if (state == RTCDataChannelState.RTCDataChannelOpen) {
      channel.send(RTCDataChannelMessage(RequestMsg(cid, start, end).encode()));
    } else if (state == RTCDataChannelState.RTCDataChannelClosed && !done.isCompleted) {
      done.complete(chunks.isNotEmpty);
    }
  };

  final ok = await done.future.timeout(const Duration(seconds: 45), onTimeout: () => false);
  iceUnsub(); await pc.close();
  return _FetchResult(ok: ok, manifest: manifest, chunks: chunks);
}

// ─── Seeder ───────────────────────────────────────────────────────

void Function()? _seedingUnsub;
void Function()? _signalingUnsub;
final _sessions = <String, RTCPeerConnection>{};

Future<void> startSeeding(List<String> cids) async {
  await stopSeeding();
  if (cids.isEmpty) return;

  await NostrClient.instance.publishHaveList(cids);
  final myPubHex = (await ensureNostrKeypair())['pubkey']!;

  _seedingUnsub = await NostrClient.instance.onIncomingWant(cids, (ev) async {
    final c = ev.tag('cid');
    if (c == null || !cids.contains(c) || ev.pubkey == myPubHex) return;
    unawaited(_serveToLeecher(c, ev.pubkey));
  });

  _signalingUnsub = await NostrClient.instance.onSignalingForMe((ev) async {
    final session = ev.tag('session');
    if (session == null) return;
    final pc = _sessions[session];
    if (pc == null) return;
    try {
      if (ev.kind == 20102) {
        await pc.setRemoteDescription(RTCSessionDescription(ev.content, 'answer'));
      } else if (ev.kind == 20103) {
        await pc.addCandidate(_iceFromMap(jsonDecode(ev.content) as Map<String, dynamic>));
      }
    } catch (_) {}
  });
}

Future<void> stopSeeding() async {
  _seedingUnsub?.call();   _seedingUnsub = null;
  _signalingUnsub?.call(); _signalingUnsub = null;
  for (final pc in _sessions.values) { try { await pc.close(); } catch (_) {} }
  _sessions.clear();
}

Future<void> _serveToLeecher(String cid, String leecherPubkey) async {
  // Check file exists and read its size — never load the full video into RAM.
  final blockPath = await blockFilePath(cid);
  final blockFile = File(blockPath);
  if (!await blockFile.exists()) return;

  final totalBytes  = await blockFile.length();
  final totalChunks = (totalBytes / chunkSize).ceil();

  final pc      = await createPeerConnection({'iceServers': _iceServers});
  final session = _newSessionId();
  _sessions[session] = pc;

  final channel = await pc.createDataChannel('cn', RTCDataChannelInit()..ordered = true);

  pc.onIceCandidate = (cand) async {
    if (cand.candidate != null) {
      await NostrClient.instance.publishIce(
          leecherPubkey, cid, session, jsonEncode(cand.toMap()));
    }
  };

  channel.onDataChannelState = (state) {
    if (state == RTCDataChannelState.RTCDataChannelOpen) {
      channel.send(RTCDataChannelMessage(
          ManifestMsg(cid, totalBytes, totalChunks).encode()));
    }
  };

  channel.onMessage = (msg) {
    try {
      final text = msg.isBinary ? utf8.decode(msg.binary) : msg.text;
      final ctrl = decodeControl(text);
      if (ctrl is! RequestMsg) return;
      final s = ctrl.start < 0 ? 0 : ctrl.start;
      final e = ctrl.end   < 0 ? totalChunks - 1 : ctrl.end.clamp(0, totalChunks - 1);
      channel.send(RTCDataChannelMessage(
          ManifestMsg(cid, totalBytes, totalChunks).encode()));
      // Stream chunks from disk — 16 KB at a time, not the whole file at once.
      _sendChunks(blockFile, totalBytes, s, e, channel);
    } catch (_) {}
  };

  final offer = await pc.createOffer();
  await pc.setLocalDescription(offer);
  await NostrClient.instance.publishOffer(leecherPubkey, cid, session, offer.sdp ?? '');

  Future.delayed(const Duration(seconds: 60), () {
    _sessions.remove(session);
    try { pc.close(); } catch (_) {}
  });
}

Future<void> _sendChunks(
  File file,
  int totalBytes,
  int startChunk,
  int endChunk,
  RTCDataChannel channel,
) async {
  RandomAccessFile? raf;
  try {
    raf = await file.open();
    for (var i = startChunk; i <= endChunk; i++) {
      await raf.setPosition(i * chunkSize);
      final size  = min<int>(chunkSize, totalBytes - i * chunkSize);
      final chunk = Uint8List.fromList(await raf.read(size));
      channel.send(RTCDataChannelMessage.fromBinary(encodeChunk(i, chunk)));
    }
    channel.send(RTCDataChannelMessage(EndMsg().encode()));
  } catch (_) {
    try { channel.send(RTCDataChannelMessage(ErrorMsg('read error').encode())); } catch (_) {}
  } finally {
    await raf?.close();
  }
}

Future<void> _promoteToSeeder(String cid) async {
  await addOwnedCid(cid);
  final owned = await getOwnedCids();
  await NostrClient.instance.publishHaveList(owned);
  if (_seedingUnsub != null) await startSeeding(owned);
}
