import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import '../storage/storage_service.dart';
import '../ipfs/ipfs_service.dart';
import '../background/seeder_service.dart';
import '../models/models.dart';

const _storageOptions = [0, 100*1024*1024, 500*1024*1024, 1024*1024*1024, 5*1024*1024*1024];
const _storageLabels  = ['Off', '100 MB', '500 MB', '1 GB', '5 GB'];

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});
  @override State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  LocalIdentity? _id;
  Map<String, dynamic> _stats = {};
  List<PinnedItem> _pins = [];
  bool _bgRunning = false;
  int _storageIdx = 0;
  String _address = '';

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    try {
      final id    = await loadIdentity();
      final stats = await getStats();
      final pins  = await getPins();
      final bg    = await isBackgroundServiceRunning();
      String addr = '';
      try { addr = await getIPNSAddress(); } catch (_) {}
      if (!mounted) return;
      if (id != null) {
        final idx = _storageOptions.indexOf(id.donatedBytes);
        setState(() { _storageIdx = idx < 0 ? 0 : idx; });
      }
      setState(() { _id = id; _stats = stats; _pins = pins; _bgRunning = bg; _address = addr; });
    } catch (_) {}
  }

  Future<void> _toggleBg() async {
    try {
      if (_bgRunning) {
        await stopBackgroundService();
        setState(() { _bgRunning = false; });
      } else {
        await startBackgroundService();
        final running = await isBackgroundServiceRunning();
        setState(() { _bgRunning = running; });
        if (!running && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Could not start background service. Check notification permissions.')));
        }
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error: $e')));
    }
  }

  Future<void> _setStorage(int idx) async {
    setState(() { _storageIdx = idx; });
    try { await setDonatedBytes(_storageOptions[idx]); } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          _section('Your Identity'),
          _card([
            _label('Shareable address (npub)'),
            SelectableText(_address, style: const TextStyle(color: Color(0xFFAAAAAA), fontSize: 11, fontFamily: 'monospace')),
            const SizedBox(height: 10),
            _label('Content public key (Ed25519)'),
            SelectableText(_id?.pubkey ?? '—', style: const TextStyle(color: Color(0xFFAAAAAA), fontSize: 11, fontFamily: 'monospace')),
            const SizedBox(height: 12),
            _btn('Share my address', () => _address.isNotEmpty ? Share.share(_address) : null),
          ]),

          _section('Network Contribution'),
          _card([
            const Text(
              'Donate local storage to preserve videos even when creators are offline. Your device seeds to peers while the background service runs.',
              style: TextStyle(color: Color(0xFF666666), fontSize: 13, height: 1.5),
            ),
            const SizedBox(height: 16),
            _label('Donate storage'),
            Wrap(
              spacing: 8, runSpacing: 8,
              children: List.generate(_storageLabels.length, (i) => _chip(i)),
            ),
            const SizedBox(height: 16),
            _btn(
              _bgRunning ? '⏹ Stop background node' : '▶ Start background node',
              _toggleBg,
              color: _bgRunning ? const Color(0xFF4D1A1A) : const Color(0xFF1A4D2E),
            ),
            const SizedBox(height: 20),
            Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
              _stat('${_stats['pinned_count'] ?? 0}', 'Videos preserved'),
              _stat(_fmtBytes(((_stats['pinned_bytes'] as num?) ?? 0).toInt()), 'Storage used'),
              _stat('${_stats['peers_served'] ?? 0}', 'Peers served'),
            ]),
          ]),

          if (_pins.isNotEmpty) ...[
            _section('Preserved Videos (${_pins.length})'),
            ..._pins.map((pin) => _pinRow(pin)),
          ],
        ],
      ),
    );
  }

  Widget _section(String title) => Padding(
    padding: const EdgeInsets.only(top: 24, bottom: 10),
    child: Text(title, style: const TextStyle(color: Color(0xFFE0E0E0), fontSize: 16, fontWeight: FontWeight.w700)),
  );

  Widget _card(List<Widget> children) => Container(
    padding: const EdgeInsets.all(16),
    margin: const EdgeInsets.only(bottom: 4),
    decoration: BoxDecoration(color: const Color(0xFF111111), borderRadius: BorderRadius.circular(14)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
  );

  Widget _label(String t) => Padding(
    padding: const EdgeInsets.only(top: 10, bottom: 4),
    child: Text(t, style: const TextStyle(color: Color(0xFF666666), fontSize: 12)),
  );

  Widget _btn(String label, VoidCallback? onTap, {Color? color}) => GestureDetector(
    onTap: onTap,
    child: Container(
      padding: const EdgeInsets.all(14),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color ?? const Color(0xFF6C63FF),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(label, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 14)),
    ),
  );

  Widget _chip(int i) => GestureDetector(
    onTap: () => _setStorage(i),
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: _storageIdx == i ? const Color(0xFF1A1A3F) : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: _storageIdx == i ? const Color(0xFF6C63FF) : const Color(0xFF2A2A2A)),
      ),
      child: Text(_storageLabels[i], style: TextStyle(
        color: _storageIdx == i ? const Color(0xFF6C63FF) : const Color(0xFF666666),
        fontWeight: _storageIdx == i ? FontWeight.w600 : FontWeight.normal,
        fontSize: 13,
      )),
    ),
  );

  Widget _stat(String val, String label) => Column(children: [
    Text(val, style: const TextStyle(color: Color(0xFF6C63FF), fontSize: 22, fontWeight: FontWeight.w800)),
    const SizedBox(height: 2),
    Text(label, style: const TextStyle(color: Color(0xFF555555), fontSize: 11)),
  ]);

  Widget _pinRow(PinnedItem pin) => Container(
    margin: const EdgeInsets.only(bottom: 8),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: const Color(0xFF111111),
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: const Color(0xFF1E1E1E)),
    ),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(pin.cid, style: const TextStyle(color: Color(0xFF888888), fontSize: 11, fontFamily: 'monospace'), maxLines: 1, overflow: TextOverflow.ellipsis),
      const SizedBox(height: 4),
      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        Text('${DateTime.fromMillisecondsSinceEpoch(pin.pinnedAt * 1000).toLocal().toString().substring(0, 16)}',
          style: const TextStyle(color: Color(0xFF555555), fontSize: 11)),
        GestureDetector(
          onTap: () async {
            await unpinItem(pin.cid);
            await _load();
          },
          child: const Text('Remove', style: TextStyle(color: Color(0xFFFF4444), fontSize: 12)),
        ),
      ]),
    ]),
  );

  String _fmtBytes(int b) {
    if (b == 0) return 'Off';
    if (b >= 1024*1024*1024) return '${(b/1024/1024/1024).toStringAsFixed(1)} GB';
    if (b >= 1024*1024) return '${(b/1024/1024).toStringAsFixed(0)} MB';
    return '$b B';
  }
}
