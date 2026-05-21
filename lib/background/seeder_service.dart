import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import '../storage/storage_service.dart';
import '../discovery/nostr_client.dart';

// ─── Background service entry point ───────────────────────────────
// Runs in a separate Dart isolate on Android.
// IMPORTANT: Only use packages that are safe in a background isolate.
// flutter_webrtc requires the main UI thread — never call it here.
// This service handles IPNS heartbeat (Nostr) only.

@pragma('vm:entry-point')
Future<void> onStart(ServiceInstance service) async {
  // Must initialise bindings in the background isolate
  WidgetsFlutterBinding.ensureInitialized();

  // Connect Nostr relays for heartbeat
  try { await NostrClient.instance.connect(); } catch (_) {}

  service.on('stop').listen((_) async {
    await service.stopSelf();
  });

  // Heartbeat: re-announce HAVE list every 5 minutes
  // so Nostr relays keep us indexed.
  while (true) {
    await Future.delayed(const Duration(minutes: 5));
    try {
      final cids = await getOwnedCids();
      if (cids.isNotEmpty) {
        await NostrClient.instance.publishHaveList(cids);
      }
      final pins = (await getPins()).length;
      service.invoke('notification', {
        'title': '🪳 CockroachNet',
        'body':  'Seeding $pins videos',
      });
    } catch (_) {}
  }
}

@pragma('vm:entry-point')
Future<bool> _onIosBackground(ServiceInstance service) async => true;

// ─── Service lifecycle ────────────────────────────────────────────

Future<void> initBackgroundService() async {
  final svc = FlutterBackgroundService();
  await svc.configure(
    androidConfiguration: AndroidConfiguration(
      onStart: onStart,
      isForegroundMode: true,
      autoStart: false,
      notificationChannelId: 'cockroachnet_seeder',
      initialNotificationTitle: '🪳 CockroachNet',
      initialNotificationContent: 'Seeding to the network',
      foregroundServiceNotificationId: 888,
      foregroundServiceTypes: [AndroidForegroundType.dataSync],
    ),
    iosConfiguration: IosConfiguration(
      onForeground: onStart,
      onBackground: _onIosBackground,
      autoStart: false,
    ),
  );
}

Future<void> startBackgroundService() async {
  try {
    final svc = FlutterBackgroundService();
    if (await svc.isRunning()) return;
    await svc.startService();
  } catch (_) {}
}

Future<void> stopBackgroundService() async {
  try {
    final svc = FlutterBackgroundService();
    if (!await svc.isRunning()) return;
    svc.invoke('stop');
  } catch (_) {}
}

Future<bool> isBackgroundServiceRunning() async {
  try { return FlutterBackgroundService().isRunning(); }
  catch (_) { return false; }
}

// Start the background service only if there is content to seed.
Future<void> startServiceIfNeeded() async {
  try {
    final cids = await getOwnedCids();
    if (cids.isNotEmpty && !await isBackgroundServiceRunning()) {
      await startBackgroundService();
    }
  } catch (_) {}
}
