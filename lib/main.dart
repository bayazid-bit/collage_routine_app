import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'firebase_options.dart';
import 'splash_screen.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  await ThemeController.load();
  runApp(const RoutineApp());
  _setupPush(); // not awaited: must never block start-up (it hangs when offline)
}

/// Push notifications need internet. Runs in the background and retries on the next launch.
Future<void> _setupPush() async {
  try {
    final m = FirebaseMessaging.instance;
    await m.requestPermission().timeout(const Duration(seconds: 30));
    // Send pushes from Firebase Console to topic "all"
    await m.subscribeToTopic('all').timeout(const Duration(seconds: 30));
  } catch (_) {}
}

class RoutineApp extends StatelessWidget {
  const RoutineApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AppThemeMode>(
      valueListenable: ThemeController.mode,
      builder: (_, mode, __) => MaterialApp(
        title: 'RGC Routine',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(mode),
        home: const SplashScreen(),
      ),
    );
  }
}
