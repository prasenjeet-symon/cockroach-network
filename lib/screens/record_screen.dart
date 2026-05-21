import 'dart:io';
import 'package:flutter/material.dart';
import 'package:camera/camera.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:video_compress/video_compress.dart';
import '../storage/storage_service.dart';
import '../ipfs/ipfs_service.dart';
import '../identity/identity_service.dart';
import '../models/models.dart';
import '../background/seeder_service.dart';

class RecordScreen extends StatefulWidget {
  const RecordScreen({super.key});
  @override State<RecordScreen> createState() => _RecordScreenState();
}

class _RecordScreenState extends State<RecordScreen> {
  CameraController? _cam;
  String? _videoPath;
  final _captionCtrl = TextEditingController();
  bool _recording  = false;
  bool _uploading  = false;
  String _status   = '';
  int _countdown   = 15;
  bool _mounted    = true;

  @override
  void initState() { super.initState(); _init(); }

  @override
  void dispose() { _mounted = false; _cam?.dispose(); _captionCtrl.dispose(); super.dispose(); }

  Future<void> _init() async {
    final camOk  = await Permission.camera.request().isGranted;
    final micOk  = await Permission.microphone.request().isGranted;
    if (!camOk || !micOk) return;
    final cameras = await availableCameras();
    if (cameras.isEmpty) return;
    final ctrl = CameraController(cameras[0], ResolutionPreset.medium, enableAudio: true);
    await ctrl.initialize();
    if (!_mounted) { ctrl.dispose(); return; }
    setState(() { _cam = ctrl; });
  }

  Future<void> _startRec() async {
    if (_cam == null || _recording) return;
    await _cam!.startVideoRecording();
    setState(() { _recording = true; _countdown = 15; });
    _tick();
  }

  void _tick() {
    if (!_recording) return;
    Future.delayed(const Duration(seconds: 1), () async {
      if (!_mounted || !_recording) return;
      setState(() { _countdown--; });
      if (_countdown <= 0) await _stopRec();
      else _tick();
    });
  }

  Future<void> _stopRec() async {
    if (!_recording) return;
    final file = await _cam!.stopVideoRecording();
    if (!_mounted) return;
    setState(() { _recording = false; _videoPath = file.path; });
  }

  Future<void> _post() async {
    if (_videoPath == null) return;
    setState(() { _uploading = true; _status = 'Compressing video...'; });
    try {
      // Compress — fall back to raw file if compression crashes
      String videoFilePath = _videoPath!;
      try {
        final info = await VideoCompress.compressVideo(
          _videoPath!,
          quality: VideoQuality.MediumQuality,
          deleteOrigin: false,
        );
        if (info?.file?.path != null) {
          videoFilePath = info!.file!.path;
        }
      } catch (_) {
        // Compression failed — use the raw camera file
      }

      setState(() { _status = 'Saving video locally...'; });
      final videoCid = await addVideoFile(videoFilePath);

      setState(() { _status = 'Publishing post...'; });
      final id  = await loadIdentity();
      final kp  = await loadEd25519Keypair();
      if (id == null || kp == null) throw Exception('No identity found');

      final postData = <String, dynamic>{
        'profile_cid':  id.profileCid,
        'video_cid':    videoCid,
        'thumbnail_cid':'',
        'caption':      _captionCtrl.text.trim(),
        'timestamp':    DateTime.now().millisecondsSinceEpoch ~/ 1000,
        'prev':         id.latestPostCid,
      };
      postData['sig'] = signContent(kp['privkey']!, postData);
      final postCid = await addJson(postData);

      id.latestPostCid = postCid;
      await saveIdentity(id);

      // Fire-and-forget network tasks — errors must NEVER propagate back here
      publishIPNS(postCid).ignore();
      startServiceIfNeeded().ignore();

      if (_mounted) Navigator.pop(context);
    } catch (e) {
      if (_mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Post failed: $e')));
      }
    } finally {
      if (_mounted) setState(() { _uploading = false; _status = ''; });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_videoPath != null) return _reviewView();
    if (_cam == null) return const Scaffold(body: Center(child: Text('Requesting camera...', style: TextStyle(color: Colors.white))));

    return Scaffold(
      appBar: AppBar(title: const Text('Record')),
      body: Stack(
        children: [
          Positioned.fill(child: CameraPreview(_cam!)),
          if (_recording)
            Positioned(top: 20, right: 20,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(8)),
                child: Text('${_countdown}s', style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold)),
              )),
          Positioned(bottom: 60, left: 0, right: 0,
            child: Center(child: GestureDetector(
              onTap: _recording ? _stopRec : _startRec,
              child: Container(
                width: 72, height: 72,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: _recording ? Colors.red : Colors.white, width: 4),
                ),
                child: Center(child: Container(
                  width: _recording ? 30 : 48,
                  height: _recording ? 30 : 48,
                  decoration: BoxDecoration(
                    color: Colors.red,
                    borderRadius: BorderRadius.circular(_recording ? 6 : 24),
                  ),
                )),
              ),
            ))),
          Positioned(bottom: 20, left: 0, right: 0,
            child: Center(child: Text('Hold up to 15 seconds',
              style: TextStyle(color: Colors.white.withOpacity(0.6), fontSize: 13)))),
        ],
      ),
    );
  }

  Widget _reviewView() {
    return Scaffold(
      appBar: AppBar(title: const Text('Post video')),
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            TextField(
              controller: _captionCtrl,
              maxLines: 3,
              maxLength: 120,
              style: const TextStyle(color: Color(0xFFE0E0E0)),
              decoration: const InputDecoration(
                hintText: 'Add a caption...',
                hintStyle: TextStyle(color: Color(0xFF555555)),
                filled: true,
                fillColor: Color(0xFF161616),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            if (_uploading) ...[
              const CircularProgressIndicator(color: Color(0xFF6C63FF)),
              const SizedBox(height: 12),
              Text(_status, style: const TextStyle(color: Color(0xFF888888))),
            ] else
              Row(children: [
                Expanded(child: OutlinedButton(
                  onPressed: () => setState(() { _videoPath = null; }),
                  child: const Text('Retake'),
                )),
                const SizedBox(width: 12),
                Expanded(flex: 2, child: ElevatedButton(
                  onPressed: _post,
                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF6C63FF)),
                  child: const Text('Post to network', style: TextStyle(fontWeight: FontWeight.w700)),
                )),
              ]),
          ],
        ),
      ),
    );
  }
}
