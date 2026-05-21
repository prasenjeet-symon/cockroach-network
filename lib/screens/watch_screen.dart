import 'dart:io';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';
import '../ipfs/ipfs_service.dart';
import '../storage/storage_service.dart';
import '../models/models.dart';

class WatchScreen extends StatefulWidget {
  final String postCid;
  const WatchScreen({super.key, required this.postCid});
  @override State<WatchScreen> createState() => _WatchScreenState();
}

class _WatchScreenState extends State<WatchScreen> {
  Post? _post;
  bool _loading   = true;
  bool _pinned    = false;
  String? _errMsg;
  VideoPlayerController? _vpCtrl;
  int _received   = 0, _totalBytes = 0;

  @override
  void initState() { super.initState(); _load(); }

  @override
  void dispose() { _vpCtrl?.dispose(); super.dispose(); }

  Future<void> _load() async {
    try {
      final raw  = await fetchJson(widget.postCid);
      final post = Post.fromJson(raw);
      setState(() { _post = post; });
      final pins = await getPins();
      setState(() { _pinned = pins.any((p) => p.cid == widget.postCid); });
      await _initVideo(post.videoCid);
    } catch (e) {
      setState(() { _errMsg = e.toString(); });
    } finally {
      setState(() { _loading = false; });
    }
  }

  Future<void> _initVideo(String videoCid) async {
    final uri = await getPlayableVideoUriWithSwarm(
      videoCid,
      onProgress: (r, t) => setState(() { _received = r; _totalBytes = t; }),
    );
    final c = uri.startsWith('http')
        ? VideoPlayerController.networkUrl(Uri.parse(uri))
        : VideoPlayerController.file(File(uri));
    await c.initialize();
    await c.setLooping(true);
    await c.play();
    if (mounted) setState(() { _vpCtrl = c; });
  }

  Future<void> _pin() async {
    if (_post == null || _pinned) return;
    await pinItem(PinnedItem(
      cid: widget.postCid,
      sizeBytes: 0,
      pinnedAt: DateTime.now().millisecondsSinceEpoch ~/ 1000,
      type: 'post',
      authorPubkey: _post!.profileCid,
    ));
    await addOwnedCid(_post!.videoCid);
    setState(() { _pinned = true; });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Scaffold(body: Center(child: CircularProgressIndicator(color: Color(0xFF6C63FF))));
    if (_errMsg != null) return Scaffold(body: Center(child: Text(_errMsg!, style: const TextStyle(color: Colors.red))));

    final post = _post!;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Column(
        children: [
          Expanded(
            flex: 6,
            child: _vpCtrl == null
                ? _buildVideoPlaceholder()
                : Stack(children: [
                    Positioned.fill(child: VideoPlayer(_vpCtrl!)),
                    Positioned(
                      bottom: 8, left: 8,
                      child: IconButton(
                        icon: Icon(_vpCtrl!.value.isPlaying ? Icons.pause : Icons.play_arrow, color: Colors.white),
                        onPressed: () => setState(() {
                          _vpCtrl!.value.isPlaying ? _vpCtrl!.pause() : _vpCtrl!.play();
                        }),
                      ),
                    ),
                  ]),
          ),
          Expanded(
            flex: 4,
            child: Container(
              color: const Color(0xFF0A0A0A),
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (post.caption.isNotEmpty)
                    Text(post.caption, style: const TextStyle(color: Color(0xFFE0E0E0), fontSize: 16)),
                  Text(
                    DateTime.fromMillisecondsSinceEpoch(post.timestamp * 1000).toLocal().toString().substring(0, 16),
                    style: const TextStyle(color: Color(0xFF555555), fontSize: 12),
                  ),
                  const SizedBox(height: 20),
                  _actionBtn(
                    _pinned ? '📌 Pinned to network' : '📌 Pin (preserve this video)',
                    _pinned ? const Color(0xFF1A1A3A) : null,
                    _pinned ? null : _pin,
                  ),
                  const SizedBox(height: 10),
                  _actionBtn('🔗 Share CID', null,
                    () => Share.share('ipfs://${post.videoCid}')),
                  if (post.prev != null) ...[
                    const SizedBox(height: 20),
                    GestureDetector(
                      onTap: () => Navigator.pushReplacement(context,
                        MaterialPageRoute(builder: (_) => WatchScreen(postCid: post.prev!))),
                      child: const Text('← Previous video',
                        style: TextStyle(color: Color(0xFF6C63FF), fontSize: 14)),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildVideoPlaceholder() {
    final pct = _totalBytes > 0 ? (_received / _totalBytes * 100).toInt() : null;
    return Container(
      color: const Color(0xFF0D0D0D),
      child: Center(child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const CircularProgressIndicator(color: Color(0xFF6C63FF)),
          const SizedBox(height: 12),
          if (pct != null)
            Text('Fetching from peers... $pct%',
              style: const TextStyle(color: Color(0xFF6C63FF), fontSize: 13))
          else
            const Text('Loading...', style: TextStyle(color: Color(0xFF888888))),
        ],
      )),
    );
  }

  Widget _actionBtn(String label, Color? bg, VoidCallback? onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(
          color: bg ?? const Color(0xFF161616),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: bg != null ? const Color(0xFF6C63FF) : const Color(0xFF2A2A2A)),
        ),
        child: Text(label, style: const TextStyle(color: Color(0xFFBBBBBB), fontSize: 14)),
      ),
    );
  }
}
