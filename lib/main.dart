import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'firebase_options.dart';
import 'splash_screen.dart';
import 'theme.dart';

final _messenger = GlobalKey<ScaffoldMessengerState>();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  await ThemeController.load();
  runApp(const RoutineApp());
  _setupPush(); // not awaited: must never block start-up (it hangs when offline)
}

/// A web link sent with the notification (Custom data key "url" or "link").
Uri? _linkOf(RemoteMessage m) {
  final raw = m.data['url'] ?? m.data['link'];
  if (raw is! String) return null;
  final uri = Uri.tryParse(raw.trim());
  return (uri != null && uri.scheme == 'https' && uri.host.isNotEmpty)
      ? uri
      : null;
}

Future<void> _openLink(RemoteMessage m) async {
  final uri = _linkOf(m);
  if (uri == null) return;
  try {
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {}
}

/// Notification already showing in the app (system does not draw it while the app is open).
void _onForeground(RemoteMessage m) {
  final n = m.notification;
  if (n == null) return;
  _messenger.currentState?.showSnackBar(SnackBar(
    content: Text([n.title, n.body].whereType<String>().join('\n')),
    duration: const Duration(seconds: 8),
    action: _linkOf(m) == null
        ? null
        : SnackBarAction(label: 'Open', onPressed: () => _openLink(m)),
  ));
}

/// Push notifications. Runs in the background and retries on the next launch.
Future<void> _setupPush() async {
  try {
    final m = FirebaseMessaging.instance;
    // These need no internet, so register them first.
    FirebaseMessaging.onMessageOpenedApp
        .listen(_openLink); // tapped while app was in background
    FirebaseMessaging.onMessage
        .listen(_onForeground); // received while app is open
    final first = await m.getInitialMessage(); // tapped while app was closed
    if (first != null) _openLink(first);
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
        scaffoldMessengerKey: _messenger,
        debugShowCheckedModeBanner: false,
        theme: buildTheme(mode),
        home: const SplashScreen(),
      ),
    );
  }
}
