import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:math';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:crypto/crypto.dart';
import 'package:convert/convert.dart' as cvt;
import '../identity/identity_service.dart';

// ─── Nostr relay pool + signaling for CockroachNet ─────────────────
// Wire protocol mirrors the TypeScript nostr.ts + signaling.ts in the
// React Native codebase.

const _relays = [
  'wss://relay.damus.io',
  'wss://nos.lol',
  'wss://relay.nostr.band',
  'wss://relay.snort.social',
  'wss://relay.primal.net',
];

const _appTag         = 'cockroachnet-ipns';
const _kindIpns       = 30078;
const _kindHave       = 30079;
const _kindWant       = 20100;
const _kindOffer      = 20101;
const _kindAnswer     = 20102;
const _kindIce        = 20103;

class NostrEvent {
  final String id;
  final String pubkey;
  final int createdAt;
  final int kind;
  final List<List<String>> tags;
  final String content;
  final String sig;

  const NostrEvent({
    required this.id,
    required this.pubkey,
    required this.createdAt,
    required this.kind,
    required this.tags,
    required this.content,
    required this.sig,
  });

  factory NostrEvent.fromJson(Map<String, dynamic> j) => NostrEvent(
    id:        j['id'] as String,
    pubkey:    j['pubkey'] as String,
    createdAt: j['created_at'] as int,
    kind:      j['kind'] as int,
    tags:      (j['tags'] as List).map((t) => List<String>.from(t as List)).toList(),
    content:   j['content'] as String,
    sig:       j['sig'] as String,
  );

  Map<String, dynamic> toJson() => {
    'id': id, 'pubkey': pubkey, 'created_at': createdAt,
    'kind': kind, 'tags': tags, 'content': content, 'sig': sig,
  };

  String? tag(String name) {
    for (final t in tags) {
      if (t.isNotEmpty && t[0] == name && t.length > 1) return t[1];
    }
    return null;
  }
}

// ─── Single relay connection ───────────────────────────────────────

class _Relay {
  final String url;
  WebSocketChannel? _ws;
  final _controller = StreamController<NostrEvent>.broadcast();
  bool _alive = false;

  _Relay(this.url);

  Stream<NostrEvent> get events => _controller.stream;

  Future<void> connect() async {
    if (_alive) return;
    try {
      _ws = WebSocketChannel.connect(Uri.parse(url));
      _alive = true;
      _ws!.stream.listen(
        (data) {
          try {
            final msg = jsonDecode(data as String) as List;
            if (msg[0] == 'EVENT' && msg.length >= 3) {
              _controller.add(NostrEvent.fromJson(msg[2] as Map<String, dynamic>));
            }
          } catch (_) {}
        },
        onDone: () { _alive = false; },
        onError: (_) { _alive = false; },
      );
    } catch (_) { _alive = false; }
  }

  void send(dynamic data) {
    if (!_alive || _ws == null) return;
    try { _ws!.sink.add(jsonEncode(data)); } catch (_) {}
  }

  void subscribe(String subId, Map<String, dynamic> filter) {
    send(['REQ', subId, filter]);
  }

  void publish(Map<String, dynamic> event) {
    send(['EVENT', event]);
  }

  void close() {
    _alive = false;
    _ws?.sink.close();
  }
}

// ─── Pool ─────────────────────────────────────────────────────────

class NostrClient {
  NostrClient._();
  static final instance = NostrClient._();

  final _relayList = _relays.map(_Relay.new).toList();
  final _subscriptions = <String, StreamSubscription>{};

  String _newSubId() =>
      List.generate(8, (_) => Random().nextInt(36).toRadixString(36)).join();

  Future<void> connect() async {
    for (final r in _relayList) {
      await r.connect().catchError((_) {});
    }
  }

  void _publishToAll(Map<String, dynamic> event) {
    for (final r in _relayList) {
      r.publish(event);
    }
  }

  void _subscribeAll(String subId, Map<String, dynamic> filter, void Function(NostrEvent) handler) {
    for (final r in _relayList) {
      r.subscribe(subId, filter);
      final sub = r.events.listen(handler);
      _subscriptions[subId] = sub;
    }
  }

  // ─── Signing ──────────────────────────────────────────────────

  Future<Map<String, dynamic>> _buildEvent({
    required int kind,
    required List<List<String>> tags,
    required String content,
  }) async {
    final kp = await ensureNostrKeypair();
    final event = {
      'pubkey':     kp['pubkey'],
      'created_at': DateTime.now().millisecondsSinceEpoch ~/ 1000,
      'kind':       kind,
      'tags':       tags,
      'content':    content,
    };
    final id  = nostrEventId(event);
    final sig = signNostrEvent(kp['privkey']!, id);
    return {...event, 'id': id, 'sig': sig};
  }

  // ─── IPNS (discovery) ─────────────────────────────────────────

  Future<String?> getOwnNpub() => getNostrNpub();

  Future<void> publishLatestCid(String cid, int sequence) async {
    final ev = await _buildEvent(
      kind: _kindIpns,
      tags: [['d', _appTag], ['cid', cid]],
      content: jsonEncode({'cid': cid, 'seq': sequence, 'ts': DateTime.now().millisecondsSinceEpoch ~/ 1000}),
    );
    _publishToAll(ev);
  }

  Future<String?> resolveLatestCid(String npubOrPubkey) async {
    final pub = npubToPubkey(npubOrPubkey);
    if (pub == null) return null;
    final events = <NostrEvent>[];
    final subId  = _newSubId();
    final done   = Completer<void>();

    for (final r in _relayList) {
      r.subscribe(subId, {'kinds': [_kindIpns], 'authors': [pub], '#d': [_appTag], 'limit': 5});
      r.events.where((e) => e.kind == _kindIpns && e.pubkey == pub).listen((e) {
        events.add(e);
      });
      r.send(['CLOSE', subId]);
    }
    await Future.delayed(const Duration(seconds: 6));

    if (events.isEmpty) return null;
    events.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    final cidTag = events[0].tag('cid');
    if (cidTag != null) return cidTag;
    try {
      final parsed = jsonDecode(events[0].content) as Map<String, dynamic>;
      return parsed['cid'] as String?;
    } catch (_) {
      return null;
    }
  }

  // ─── HAVE list (P2P seeder advertisement) ─────────────────────

  Future<void> publishHaveList(List<String> cids) async {
    if (cids.isEmpty) return;
    final tags = <List<String>>[['d', 'cockroachnet-have'], ...cids.map((c) => ['cid', c])];
    final ev = await _buildEvent(kind: _kindHave, tags: tags, content: '');
    _publishToAll(ev);
  }

  Future<List<String>> findHavers(String cid, {int timeoutMs = 4000}) async {
    final pubkeys = <String>{};
    final subId   = _newSubId();

    for (final r in _relayList) {
      r.subscribe(subId, {'kinds': [_kindHave], '#cid': [cid], 'limit': 20});
      r.events.where((e) => e.kind == _kindHave).listen((e) {
        if (e.tags.any((t) => t.length >= 2 && t[0] == 'cid' && t[1] == cid)) {
          pubkeys.add(e.pubkey);
        }
      });
    }
    await Future.delayed(Duration(milliseconds: timeoutMs));
    for (final r in _relayList) r.send(['CLOSE', subId]);
    return pubkeys.toList();
  }

  // ─── Signaling (WebRTC handshake events) ──────────────────────

  Future<void> publishWant(String cid) async {
    final ev = await _buildEvent(
      kind: _kindWant,
      tags: [['cid', cid]],
      content: '',
    );
    _publishToAll(ev);
  }

  Future<void> publishOffer(String toPubkey, String cid, String sessionId, String sdp) async {
    final ev = await _buildEvent(
      kind: _kindOffer,
      tags: [['p', toPubkey], ['cid', cid], ['session', sessionId]],
      content: sdp,
    );
    _publishToAll(ev);
  }

  Future<void> publishAnswer(String toPubkey, String cid, String sessionId, String sdp) async {
    final ev = await _buildEvent(
      kind: _kindAnswer,
      tags: [['p', toPubkey], ['cid', cid], ['session', sessionId]],
      content: sdp,
    );
    _publishToAll(ev);
  }

  Future<void> publishIce(String toPubkey, String cid, String sessionId, String candidate) async {
    final ev = await _buildEvent(
      kind: _kindIce,
      tags: [['p', toPubkey], ['cid', cid], ['session', sessionId]],
      content: candidate,
    );
    _publishToAll(ev);
  }

  /// Subscribe to WANT events for CIDs in [myCids]. Returns unsubscribe fn.
  Future<void Function()> onIncomingWant(List<String> myCids, void Function(NostrEvent) handler) async {
    if (myCids.isEmpty) return () {};
    final subId = _newSubId();
    final since = DateTime.now().millisecondsSinceEpoch ~/ 1000 - 5;
    final subs  = <StreamSubscription>[];
    for (final r in _relayList) {
      r.subscribe(subId, {'kinds': [_kindWant], '#cid': myCids, 'since': since});
      subs.add(r.events.where((e) => e.kind == _kindWant).listen(handler));
    }
    return () {
      for (final s in subs) s.cancel();
      for (final r in _relayList) r.send(['CLOSE', subId]);
    };
  }

  /// Subscribe to OFFER/ANSWER/ICE events addressed to me. Returns unsubscribe fn.
  Future<void Function()> onSignalingForMe(void Function(NostrEvent) handler) async {
    final kp    = await ensureNostrKeypair();
    final myPub = kp['pubkey']!;
    final subId = _newSubId();
    final since = DateTime.now().millisecondsSinceEpoch ~/ 1000 - 5;
    final subs  = <StreamSubscription>[];
    for (final r in _relayList) {
      r.subscribe(subId, {
        'kinds': [_kindOffer, _kindAnswer, _kindIce],
        '#p': [myPub],
        'since': since,
      });
      subs.add(r.events
          .where((e) => [_kindOffer, _kindAnswer, _kindIce].contains(e.kind))
          .listen(handler));
    }
    return () {
      for (final s in subs) s.cancel();
      for (final r in _relayList) r.send(['CLOSE', subId]);
    };
  }
}
