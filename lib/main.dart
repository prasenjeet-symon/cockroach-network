import 'package:flutter/material.dart';
import 'background/seeder_service.dart';
import 'discovery/nostr_client.dart';
import 'screens/splash_screen.dart';
import 'screens/onboarding_screen.dart';
import 'screens/home_screen.dart';
import 'screens/record_screen.dart';
import 'screens/watch_screen.dart';
import 'screens/view_profile_screen.dart';
import 'screens/settings_screen.dart';
import 'ipfs/ipfs_service.dart';
import 'p2p/swarm.dart';
import 'storage/storage_service.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Register the P2P Swarm fetch function to enable peer-to-peer sharing
  registerSwarmFetch(fetchByCID);

  // Wrap in try/catch so a background-service configuration error
  // never prevents the app from starting.
  try { await initBackgroundService(); } catch (_) {}
  NostrClient.instance.connect();

  // Start seeding owned files in the P2P swarm on the main thread
  try {
    final owned = await getOwnedCids();
    if (owned.isNotEmpty) {
      await startSeeding(owned);
    }
  } catch (_) {}

  runApp(const CockroachNetApp());
}

class CockroachNetApp extends StatelessWidget {
  const CockroachNetApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'CockroachNet',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF6C63FF),
          brightness: Brightness.dark,
        ),
        scaffoldBackgroundColor: const Color(0xFF0A0A0A),
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFF0A0A0A),
          foregroundColor: Color(0xFFE0E0E0),
          elevation: 0,
          surfaceTintColor: Colors.transparent,
        ),
        useMaterial3: true,
      ),
      initialRoute: '/',
      routes: {
        '/':           (_) => const SplashScreen(),
        '/onboarding': (_) => const OnboardingScreen(),
        '/home':       (_) => const HomeScreen(),
        '/record':     (_) => const RecordScreen(),
        '/settings':   (_) => const SettingsScreen(),
      },
      onGenerateRoute: (settings) {
        if (settings.name == '/watch') {
          final cid = settings.arguments as String;
          return MaterialPageRoute(builder: (_) => WatchScreen(postCid: cid));
        }
        if (settings.name == '/view') {
          final npub = settings.arguments as String? ?? '';
          return MaterialPageRoute(builder: (_) => ViewProfileScreen(npub: npub));
        }
        return null;
      },
    );
  }
}
