import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'analytics.dart';

/// Lets any screen (and the push-notification code) show a message.
final messengerKey = GlobalKey<ScaffoldMessengerState>();

/// Lets the push-notification code open screens.
final navigatorKey = GlobalKey<NavigatorState>();

/// Turns "example.com/page" or "https://example.com/page" into a web address.
/// Returns null when it is empty or not a web link (so nothing else can be opened).
Uri? safeLink(dynamic raw) {
  if (raw is! String) return null;
  var s = raw.trim();
  if (s.isEmpty) return null;
  if (!s.contains('://')) s = 'https://$s';
  final uri = Uri.tryParse(s);
  if (uri == null || uri.host.isEmpty) return null;
  if (uri.scheme != 'https' && uri.scheme != 'http') return null;
  return uri;
}

/// Opens a link in the browser, or in the matching app (WhatsApp, YouTube, Facebook...).
Future<bool> openLink(dynamic raw) async {
  final uri = safeLink(raw);
  if (uri == null) return false;
  Analytics.track('open_link', {'host': uri.host});
  var ok = false;
  try {
    ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {}
  if (!ok) {
    messengerKey.currentState
        ?.showSnackBar(const SnackBar(content: Text('লিংকটি খোলা যায়নি।')));
  }
  return ok;
}
