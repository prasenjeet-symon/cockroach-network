import 'dart:typed_data';
import 'dart:convert';

const chunkSize = 16 * 1024; // 16 KB

// ─── Control messages (sent as JSON text frames) ──────────────────

sealed class ControlMsg {
  Map<String, dynamic> toJson();
  String encode() => jsonEncode(toJson());
}

class RequestMsg extends ControlMsg {
  final String cid;
  final int start, end;
  RequestMsg(this.cid, this.start, this.end);
  @override Map<String, dynamic> toJson() =>
      {'type': 'request', 'cid': cid, 'start': start, 'end': end};
}

class ManifestMsg extends ControlMsg {
  final String cid;
  final int totalBytes, totalChunks;
  ManifestMsg(this.cid, this.totalBytes, this.totalChunks);
  @override Map<String, dynamic> toJson() => {
    'type': 'manifest', 'cid': cid,
    'total_bytes': totalBytes, 'total_chunks': totalChunks,
  };
}

class EndMsg extends ControlMsg {
  @override Map<String, dynamic> toJson() => {'type': 'end'};
}

class ErrorMsg extends ControlMsg {
  final String reason;
  ErrorMsg(this.reason);
  @override Map<String, dynamic> toJson() => {'type': 'error', 'reason': reason};
}

ControlMsg? decodeControl(String text) {
  try {
    final m = jsonDecode(text) as Map<String, dynamic>;
    switch (m['type'] as String?) {
      case 'request':
        return RequestMsg(m['cid'] as String, m['start'] as int, m['end'] as int);
      case 'manifest':
        return ManifestMsg(m['cid'] as String, m['total_bytes'] as int, m['total_chunks'] as int);
      case 'end':   return EndMsg();
      case 'error': return ErrorMsg(m['reason'] as String? ?? '');
    }
  } catch (_) {}
  return null;
}

bool isControlFrame(Uint8List data) =>
    data.isNotEmpty && data[0] == 0x7b; // '{'

// ─── Chunk frames (binary, first 4 bytes = big-endian index) ──────

Uint8List encodeChunk(int index, Uint8List payload) {
  final out = Uint8List(4 + payload.length);
  out[0] = (index >> 24) & 0xff;
  out[1] = (index >> 16) & 0xff;
  out[2] = (index >>  8) & 0xff;
  out[3] =  index        & 0xff;
  out.setRange(4, out.length, payload);
  return out;
}

// Returns null if the frame is too short.
(int index, Uint8List payload)? decodeChunk(Uint8List data) {
  if (data.length < 4) return null;
  final index = (data[0] << 24) | (data[1] << 16) | (data[2] << 8) | data[3];
  return (index, data.sublist(4));
}

List<Uint8List> chunkify(Uint8List bytes) {
  final chunks = <Uint8List>[];
  for (var i = 0; i < bytes.length; i += chunkSize) {
    chunks.add(bytes.sublist(i, (i + chunkSize).clamp(0, bytes.length)));
  }
  return chunks;
}
