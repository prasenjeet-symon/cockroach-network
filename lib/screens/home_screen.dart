import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import '../storage/storage_service.dart';
import '../ipfs/ipfs_service.dart';
import '../models/models.dart';
import '../background/seeder_service.dart';
import '../widgets/playable_video.dart';
import '../p2p/swarm.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  LocalIdentity? _identity;
  List<(String cid, Post post)> _posts = [];
  bool _refreshing = false;
  bool _bgRunning  = false;
  String _address  = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final id = await loadIdentity();
    setState(() { _identity = id; });
    if (id != null) {
      await _loadPosts(id);
      _bgRunning = await isBackgroundServiceRunning();
      try { _address = await getIPNSAddress(); } catch (_) {}
      try {
        final owned = await getOwnedCids();
        if (owned.isNotEmpty) {
          startSeeding(owned).ignore();
        }
      } catch (_) {}
      setState(() {});
    }
  }

  Future<void> _loadPosts(LocalIdentity id) async {
    if (id.latestPostCid == null) { setState(() { _posts = []; }); return; }
    final chain = <(String, Post)>[];
    String? cid = id.latestPostCid;
    while (cid != null && chain.length < 50) {
      try {
        final raw  = await fetchJson(cid);
        final post = Post.fromJson(raw);
        chain.add((cid, post));
        cid = post.prev;
      } catch (_) { break; }
    }
    setState(() { _posts = chain; });
  }

  Future<void> _refresh() async {
    setState(() { _refreshing = true; });
    final id = await loadIdentity();
    if (id != null) await _loadPosts(id);
    setState(() { _refreshing = false; });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _refresh,
          color: const Color(0xFF6C63FF),
          child: CustomScrollView(
            slivers: [
              SliverToBoxAdapter(child: _header()),
              SliverToBoxAdapter(child: _banner()),
              SliverToBoxAdapter(child: _profileCard()),
              if (_posts.isEmpty)
                const SliverFillRemaining(child: Center(child: _EmptyState()))
              else
                SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (ctx, i) => _PostCard(post: _posts[i].$2, cid: _posts[i].$1),
                    childCount: _posts.length,
                  ),
                ),
            ],
          ),
        ),
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => Navigator.pushNamed(context, '/record').then((_) => _load()),
        backgroundColor: const Color(0xFF6C63FF),
        child: const Icon(Icons.add, size: 28),
      ),
    );
  }

  Widget _header() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
      child: Row(
        children: [
          const Text('🪳 CockroachNet',
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: Color(0xFFE0E0E0))),
          const Spacer(),
          IconButton(icon: const Icon(Icons.search, color: Color(0xFFE0E0E0)),
            onPressed: () => Navigator.pushNamed(context, '/view', arguments: '')),
          IconButton(icon: const Icon(Icons.settings, color: Color(0xFFE0E0E0)),
            onPressed: () => Navigator.pushNamed(context, '/settings').then((_) => _load())),
        ],
      ),
    );
  }

  Widget _banner() {
    return GestureDetector(
      onTap: () async {
        if (_bgRunning) {
          Navigator.pushNamed(context, '/settings');
        } else {
          await startBackgroundService();
          setState(() { _bgRunning = true; });
        }
      },
      child: Container(
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: _bgRunning ? const Color(0xFF0D1F0D) : const Color(0xFF1A1A1A),
          borderRadius: BorderRadius.circular(10),
          border: _bgRunning ? null : Border.all(color: const Color(0xFF2A2A2A)),
        ),
        child: Text(
          _bgRunning
              ? '🟢 Seeding to the network — tap to configure'
              : '⚪ Tap to start seeding and keep the network alive',
          style: const TextStyle(color: Color(0xFFAAAAAA), fontSize: 13),
        ),
      ),
    );
  }

  Widget _profileCard() {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF111111),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _address.isNotEmpty ? '${_address.substring(0, 24)}...' : 'Loading...',
            style: const TextStyle(color: Color(0xFF888888), fontSize: 12, fontFamily: 'monospace'),
          ),
          const SizedBox(height: 10),
          GestureDetector(
            onTap: () => _address.isNotEmpty
                ? Share.share(_address)
                : null,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFF1E1E3F),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Text('Share my address',
                style: TextStyle(color: Color(0xFF6C63FF), fontSize: 13, fontWeight: FontWeight.w600)),
            ),
          ),
        ],
      ),
    );
  }
}

class _PostCard extends StatelessWidget {
  final Post post;
  final String cid;
  const _PostCard({required this.post, required this.cid});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => Navigator.pushNamed(context, '/watch', arguments: cid),
      child: Container(
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        decoration: BoxDecoration(color: const Color(0xFF111111), borderRadius: BorderRadius.circular(12)),
        clipBehavior: Clip.hardEdge,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PlayableVideo(cid: post.videoCid, height: 200),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (post.caption.isNotEmpty)
                    Text(post.caption, style: const TextStyle(color: Color(0xFFDDDDDD), fontSize: 14),
                      maxLines: 2, overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 4),
                  Text(
                    DateTime.fromMillisecondsSinceEpoch(post.timestamp * 1000).toLocal().toString().substring(0, 16),
                    style: const TextStyle(color: Color(0xFF555555), fontSize: 12),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();
  @override
  Widget build(BuildContext context) {
    return const Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text('No videos yet.', style: TextStyle(color: Color(0xFF555555), fontSize: 18, fontWeight: FontWeight.w600)),
        SizedBox(height: 8),
        Text('Tap + to record your first video.', style: TextStyle(color: Color(0xFF444444), fontSize: 13)),
      ],
    );
  }
}
