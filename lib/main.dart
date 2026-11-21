import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'firebase_options.dart';
import 'links.dart';
import 'splash_screen.dart';
import 'theme.dart';
import 'analytics.dart';
import 'notifications.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  await ThemeController.load();
  Analytics.init();
  runApp(const RoutineApp());
  _setupPush(); // not awaited: must never block start-up (it hangs when offline)
}

/// The link sent with a push notification: Custom data key "url" (or "link").
Uri? _pushLink(RemoteMessage m) => safeLink(m.data['url'] ?? m.data['link']);

/// User tapped a push notification (app was in the background or closed).
void _onTap(RemoteMessage m) {
  final u = _pushLink(m);
  if (u != null) openLink(u.toString());
  // push for a like or a mention: open the notifications or the chat
  if (m.data['type'] != null) PendingOpen.set(Map<String, dynamic>.from(m.data));
}

/// Push arrived while the app is open: the system draws no notification, so show one here.
void _onForeground(RemoteMessage m) {
  final n = m.notification;
  if (n == null) return;
  final hasLink = _pushLink(m) != null;
  messengerKey.currentState?.showSnackBar(SnackBar(
    content: Text([n.title, n.body].whereType<String>().join('\n')),
    duration: const Duration(seconds: 8),
    action: hasLink ? SnackBarAction(label: 'খুলুন', onPressed: () => _onTap(m)) : null,
  ));
}

/// Push notifications. Runs in the background and retries on the next launch.
Future<void> _setupPush() async {
  try {
    final m = FirebaseMessaging.instance;
    // These need no internet, so register them first.
    FirebaseMessaging.onMessageOpenedApp.listen(_onTap); // tapped while app was in background
    FirebaseMessaging.onMessage.listen(_onForeground); // received while the app is open
    final first = await m.getInitialMessage(); // tapped while the app was closed
    if (first != null) _onTap(first);
    // These need internet.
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
        scaffoldMessengerKey: messengerKey,
        navigatorKey: navigatorKey,
        debugShowCheckedModeBanner: false,
        theme: buildTheme(mode),
        home: const SplashScreen(),
      ),
    );
  }
}
