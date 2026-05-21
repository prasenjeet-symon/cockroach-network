import 'package:flutter/material.dart';
import '../ipfs/ipfs_service.dart';
import '../models/models.dart';
import '../widgets/playable_video.dart';
import 'watch_screen.dart';

class ViewProfileScreen extends StatefulWidget {
  final String npub;
  const ViewProfileScreen({super.key, required this.npub});
  @override State<ViewProfileScreen> createState() => _ViewProfileScreenState();
}

class _ViewProfileScreenState extends State<ViewProfileScreen> {
  final _inputCtrl = TextEditingController();
  Profile? _profile;
  List<(String, Post)> _posts = [];
  bool _loading = false;
  String? _errMsg;

  @override
  void initState() {
    super.initState();
    if (widget.npub.isNotEmpty) {
      _inputCtrl.text = widget.npub;
      _loadFromNpub(widget.npub);
    }
  }

  @override
  void dispose() { _inputCtrl.dispose(); super.dispose(); }

  Future<void> _loadFromNpub(String npub) async {
    setState(() { _loading = true; _errMsg = null; _posts = []; _profile = null; });
    try {
      final cid = await resolveIPNS(npub);
      if (cid == null) {
        setState(() { _errMsg = 'Could not reach this user.\nThey may be offline or the address is unknown to relays.'; _loading = false; });
        return;
      }
      await _loadChain(cid);
    } catch (e) {
      setState(() { _errMsg = e.toString(); });
    } finally {
      setState(() { _loading = false; });
    }
  }

  Future<void> _loadChain(String latestCid) async {
    final chain = <(String, Post)>[];
    String? cid = latestCid;
    while (cid != null && chain.length < 50) {
      try {
        final raw  = await fetchJson(cid);
        final post = Post.fromJson(raw);
        chain.add((cid, post));
        if (chain.length == 1 && post.profileCid.isNotEmpty) {
          try {
            final pRaw = await fetchJson(post.profileCid);
            setState(() { _profile = Profile.fromJson(pRaw); });
          } catch (_) {}
        }
        cid = post.prev;
      } catch (_) { break; }
    }
    setState(() { _posts = chain; });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Find someone')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(children: [
              Expanded(
                child: TextField(
                  controller: _inputCtrl,
                  style: const TextStyle(color: Color(0xFFE0E0E0)),
                  decoration: InputDecoration(
                    hintText: 'npub1...',
                    hintStyle: const TextStyle(color: Color(0xFF555555)),
                    filled: true,
                    fillColor: const Color(0xFF161616),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFF2A2A2A))),
                    suffixIcon: IconButton(
                      icon: const Icon(Icons.search, color: Color(0xFF6C63FF)),
                      onPressed: () => _loadFromNpub(_inputCtrl.text.trim()),
                    ),
                  ),
                  onSubmitted: (v) => _loadFromNpub(v.trim()),
                ),
              ),
            ]),
          ),
          Expanded(child: _body()),
        ],
      ),
    );
  }

  Widget _body() {
    if (_loading) return const Center(child: CircularProgressIndicator(color: Color(0xFF6C63FF)));
    if (_errMsg != null) return Center(child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(_errMsg!, textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFF888888), height: 1.5)),
        const SizedBox(height: 16),
        TextButton(onPressed: () => _loadFromNpub(_inputCtrl.text.trim()),
          child: const Text('Try again', style: TextStyle(color: Color(0xFF6C63FF)))),
      ]),
    ));

    return ListView(children: [
      if (_profile != null) _profileHeader(),
      ..._posts.map((p) => _postCard(p.$1, p.$2)),
      if (_posts.isEmpty && _profile != null)
        const Center(child: Padding(
          padding: EdgeInsets.all(32),
          child: Text('No videos yet.', style: TextStyle(color: Color(0xFF555555))),
        )),
    ]);
  }

  Widget _profileHeader() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(_profile!.name, style: const TextStyle(color: Color(0xFFE0E0E0), fontSize: 24, fontWeight: FontWeight.w800)),
        if (_profile!.bio.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(_profile!.bio, style: const TextStyle(color: Color(0xFF888888), fontSize: 14)),
        ],
        const SizedBox(height: 8),
        Text('${_profile!.pubkey.substring(0, 24)}...', style: const TextStyle(color: Color(0xFF444444), fontSize: 11, fontFamily: 'monospace')),
      ]),
    );
  }

  Widget _postCard(String cid, Post post) {
    return GestureDetector(
      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => WatchScreen(postCid: cid))),
      child: Container(
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        decoration: BoxDecoration(color: const Color(0xFF111111), borderRadius: BorderRadius.circular(12)),
        clipBehavior: Clip.hardEdge,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          PlayableVideo(cid: post.videoCid, height: 200),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (post.caption.isNotEmpty)
                Text(post.caption, style: const TextStyle(color: Color(0xFFDDDDDD), fontSize: 14), maxLines: 2, overflow: TextOverflow.ellipsis),
              Text(
                DateTime.fromMillisecondsSinceEpoch(post.timestamp * 1000).toLocal().toString().substring(0, 16),
                style: const TextStyle(color: Color(0xFF555555), fontSize: 12),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}
