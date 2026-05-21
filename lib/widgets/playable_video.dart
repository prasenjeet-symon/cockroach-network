import 'dart:io';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import '../ipfs/ipfs_service.dart';

class PlayableVideo extends StatefulWidget {
  final String cid;
  final double? height;
  final BoxFit fit;
  final bool autoPlay;
  final bool muted;

  const PlayableVideo({
    super.key,
    required this.cid,
    this.height,
    this.fit = BoxFit.cover,
    this.autoPlay = false,
    this.muted = true,
  });

  @override
  State<PlayableVideo> createState() => _PlayableVideoState();
}

class _PlayableVideoState extends State<PlayableVideo> {
  VideoPlayerController? _ctrl;
  bool _loading = true;
  int _received = 0, _total = 0;

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    _ctrl?.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    try {
      final uri = await getPlayableVideoUriWithSwarm(
        widget.cid,
        onProgress: (r, t) { if (mounted) setState(() { _received = r; _total = t; }); },
      );
      final VideoPlayerController c;
      if (uri.startsWith('http')) {
        c = VideoPlayerController.networkUrl(Uri.parse(uri));
      } else {
        c = VideoPlayerController.file(File(uri));
      }
      await c.initialize();
      if (widget.muted) await c.setVolume(0);
      if (widget.autoPlay) await c.play();
      if (!mounted) { c.dispose(); return; }
      setState(() { _ctrl = c; _loading = false; });
    } catch (_) {
      if (mounted) setState(() { _loading = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    final h = widget.height ?? double.infinity;
    if (_loading) {
      final pct = _total > 0 ? (_received / _total * 100).toInt() : null;
      return Container(
        height: h == double.infinity ? 200 : h,
        color: const Color(0xFF0D0D0D),
        child: Center(child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(color: Color(0xFF6C63FF)),
            if (pct != null) ...[
              const SizedBox(height: 8),
              Text('$pct%', style: const TextStyle(color: Color(0xFF6C63FF), fontSize: 12)),
            ],
          ],
        )),
      );
    }
    if (_ctrl == null) {
      return Container(
        height: h == double.infinity ? 200 : h,
        color: const Color(0xFF0D0D0D),
        child: const Center(child: Icon(Icons.broken_image, color: Color(0xFF444444), size: 48)),
      );
    }
    return SizedBox(
      height: h == double.infinity ? null : h,
      child: AspectRatio(
        aspectRatio: _ctrl!.value.aspectRatio,
        child: VideoPlayer(_ctrl!),
      ),
    );
  }
}
