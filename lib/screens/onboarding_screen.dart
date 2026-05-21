import 'package:flutter/material.dart';
import '../identity/identity_service.dart';
import '../ipfs/ipfs_service.dart';
import '../storage/storage_service.dart';
import '../models/models.dart';

class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key});
  @override State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  final _nameCtrl = TextEditingController();
  final _bioCtrl  = TextEditingController();
  bool _loading   = false;
  String _status  = '';

  @override
  void dispose() {
    _nameCtrl.dispose();
    _bioCtrl.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Name is required')));
      return;
    }
    setState(() { _loading = true; _status = 'Generating your keypairs...'; });
    try {
      final ed = await generateEd25519Keypair();
      await ensureNostrKeypair();
      final npub = await getNostrNpub() ?? ed['pubkey']!;

      setState(() { _status = 'Creating your profile...'; });
      final profileData = {
        'name': name,
        'bio': _bioCtrl.text.trim(),
        'avatar_cid': '',
        'pubkey': ed['pubkey']!,
        'created_at': DateTime.now().millisecondsSinceEpoch ~/ 1000,
      };
      final sig = signContent(ed['privkey']!, profileData);
      profileData['sig'] = sig;

      final profileCid = await addJson(profileData);

      await saveIdentity(LocalIdentity(
        pubkey:    ed['pubkey']!,
        profileCid: profileCid,
        ipnsKey:   npub,
      ));

      if (!mounted) return;
      Navigator.pushReplacementNamed(context, '/home');
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error: $e')));
    } finally {
      if (mounted) setState(() { _loading = false; _status = ''; });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 40),
              const Text('🪳 CockroachNet',
                style: TextStyle(fontSize: 32, fontWeight: FontWeight.w800, color: Color(0xFFE0E0E0))),
              const SizedBox(height: 6),
              const Text('Decentralized. Uncensorable. Yours.',
                style: TextStyle(fontSize: 14, color: Color(0xFF666666))),
              const SizedBox(height: 48),
              const Text('Create your identity',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: Color(0xFFE0E0E0))),
              const SizedBox(height: 12),
              const Text(
                'Your profile is stored on the IPFS network — no account, no server.\n\n'
                'A keypair is generated on your device. You own it entirely.',
                style: TextStyle(fontSize: 13, color: Color(0xFF777777), height: 1.5),
              ),
              const SizedBox(height: 24),
              _field(_nameCtrl, 'Name *', maxLength: 40),
              const SizedBox(height: 14),
              _field(_bioCtrl, 'Bio (optional)', maxLines: 3, maxLength: 160),
              const SizedBox(height: 24),
              if (_loading) ...[
                const Center(child: CircularProgressIndicator(color: Color(0xFF6C63FF))),
                const SizedBox(height: 12),
                Center(child: Text(_status, style: const TextStyle(color: Color(0xFF888888)))),
              ] else
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: _create,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF6C63FF),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    child: const Text('Generate identity & join network',
                      style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                  ),
                ),
              const SizedBox(height: 40),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: const Color(0xFF111111),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFF1E1E1E)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: const [
                    Text('No account needed',
                      style: TextStyle(color: Color(0xFF6C63FF), fontWeight: FontWeight.w700, fontSize: 13)),
                    SizedBox(height: 8),
                    Text(
                      'CockroachNet runs a full IPFS node on your device. Your videos live on the peer-to-peer network — not on any company\'s server.',
                      style: TextStyle(color: Color(0xFF666666), fontSize: 12, height: 1.5),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _field(TextEditingController ctrl, String hint, {int maxLines = 1, int? maxLength}) {
    return TextField(
      controller: ctrl,
      maxLines: maxLines,
      maxLength: maxLength,
      style: const TextStyle(color: Color(0xFFE0E0E0), fontSize: 15),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: const TextStyle(color: Color(0xFF555555)),
        filled: true,
        fillColor: const Color(0xFF161616),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFF2A2A2A))),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFF2A2A2A))),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFF6C63FF))),
        counterStyle: const TextStyle(color: Color(0xFF444444)),
      ),
    );
  }
}
