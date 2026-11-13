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
  try {
    await FirebaseMessaging.instance.requestPermission();
    // Send pushes from Firebase Console to topic "all"
    await FirebaseMessaging.instance.subscribeToTopic('all');
  } catch (_) {}
  runApp(const RoutineApp());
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
