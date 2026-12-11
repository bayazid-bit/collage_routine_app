import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'info_pages.dart';
import 'theme.dart';
import 'analytics.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  bool _busy = false;

  Future<void> _signIn() async {
    Analytics.track('tap_sign_in');
    setState(() => _busy = true);
    try {
      final g = await GoogleSignIn().signIn();
      if (g == null) return;
      final a = await g.authentication;
      final cred = GoogleAuthProvider.credential(
          accessToken: a.accessToken, idToken: a.idToken);
      await FirebaseAuth.instance.signInWithCredential(cred);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content:
                Text('Sign-in failed. Check your internet and try again.')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _themeDot(AppThemeMode m, String emoji, AppThemeMode current) {
    final sel = m == current;
    final cs = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: () => ThemeController.set(m),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        margin: const EdgeInsets.symmetric(horizontal: 6),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: sel ? cs.primaryContainer : Colors.transparent,
          border: Border.all(
              color: sel ? cs.primary : cs.outlineVariant, width: sel ? 2 : 1),
        ),
        child: Text(emoji, style: const TextStyle(fontSize: 20)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ac = AppColors.of(context);
    return Scaffold(
      body: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: ac.header),
        ),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Container(
                padding: const EdgeInsets.all(28),
                decoration: BoxDecoration(
                  color: cs.surface,
                  borderRadius: BorderRadius.circular(28),
                  boxShadow: [
                    BoxShadow(
                        color: Colors.black.withValues(alpha: .25),
                        blurRadius: 30,
                        offset: const Offset(0, 12)),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(22),
                      child: Image.asset('assets/logo.png',
                          width: 84,
                          height: 84,
                          errorBuilder: (_, __, ___) => Icon(
                              Icons.calendar_month_rounded,
                              size: 48,
                              color: cs.primary)),
                    ),
                    const SizedBox(height: 14),
                    Text('RGC Routine ${ac.deco}',
                        style: const TextStyle(
                            fontSize: 24, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 8),
                    Text('Sign in to see your class routine and notices.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: cs.onSurfaceVariant)),
                    const SizedBox(height: 24),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 14)),
                        onPressed: _busy ? null : _signIn,
                        icon: const Icon(Icons.login),
                        label: Text(
                            _busy ? 'Signing in...' : 'Sign in with Google'),
                      ),
                    ),
                    const SizedBox(height: 20),
                    ValueListenableBuilder<AppThemeMode>(
                      valueListenable: ThemeController.mode,
                      builder: (_, cur, __) => Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          _themeDot(AppThemeMode.day, '☀️', cur),
                          _themeDot(AppThemeMode.dark, '🌙', cur),
                          _themeDot(AppThemeMode.pink, '🌸', cur),
                          _themeDot(AppThemeMode.hacker, '💻', cur),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text.rich(
                      TextSpan(
                        style:
                            TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                        children: [
                          const TextSpan(
                              text: 'By signing in you agree to our '),
                          WidgetSpan(
                            alignment: PlaceholderAlignment.baseline,
                            baseline: TextBaseline.alphabetic,
                            child: GestureDetector(
                              onTap: () => Navigator.of(context).push(
                                  MaterialPageRoute(
                                      builder: (_) => const PrivacyPage())),
                              child: Text('Privacy Policy',
                                  style: TextStyle(
                                      fontSize: 12,
                                      color: cs.primary,
                                      decoration: TextDecoration.underline)),
                            ),
                          ),
                          const TextSpan(
                              text: ' (what information the app collects).'),
                        ],
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 10),
                    Text(
                        'এটি শিক্ষার্থীদের তৈরি একটি অনানুষ্ঠানিক (unofficial) অ্যাপ। রামগঞ্জ সরকারি কলেজ কর্তৃপক্ষের সাথে এর কোনো সম্পর্ক বা অনুমোদন নেই।',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
                    const SizedBox(height: 10),
                    const Text(
                        "when the whole space is dark why the stars alone spark",
                        style: TextStyle(fontStyle: FontStyle.italic)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
