import 'dart:async';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'home_screen.dart';
import 'location_gate.dart';
import 'login_screen.dart';
import 'matrix_rain.dart';
import 'share_gate.dart';
import 'theme.dart';
import 'updater.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});
  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1200))
    ..forward();

  @override
  void initState() {
    super.initState();
    Timer(const Duration(milliseconds: 2600), () {
      if (!mounted) return;
      Navigator.of(context)
          .pushReplacement(MaterialPageRoute(builder: (_) => const AuthGate()));
    });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ac = AppColors.of(context);
    final hacker = ac.deco == '>_';
    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: ac.header),
            ),
          ),
          if (hacker) const Positioned.fill(child: Opacity(opacity: .55, child: MatrixRain())),
          SafeArea(
            child: FadeTransition(
              opacity: CurvedAnimation(parent: _c, curve: Curves.easeIn),
              child: DefaultTextStyle(
                style: const TextStyle(color: Colors.white),
                child: Column(
                  children: [
                    const Spacer(),
                    Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(28),
                        boxShadow: [
                          if (hacker)
                            BoxShadow(
                                color: ac.glow.withValues(alpha: .55),
                                blurRadius: 36,
                                spreadRadius: 2),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(28),
                        child: Image.asset('assets/logo.png',
                            width: 112,
                            height: 112,
                            errorBuilder: (_, __, ___) => const Icon(
                                Icons.calendar_month_rounded,
                                size: 96,
                                color: Colors.white)),
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Text('RGC Routine',
                        style: TextStyle(fontSize: 28, fontWeight: FontWeight.bold)),
                    if (hacker)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Text('> system online_',
                            style: TextStyle(color: ac.glow, fontSize: 14, letterSpacing: 1)),
                      )
                    else if (ac.deco.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(ac.deco * 3, style: const TextStyle(fontSize: 26)),
                      ),
                    const Spacer(),
                    const Text('Developed by MD.Bayazid', style: TextStyle(fontSize: 15)),
                    const SizedBox(height: 4),
                    const Text('CEO, AlienTech BD',
                        style: TextStyle(fontSize: 13, color: Colors.white70)),
                    const SizedBox(height: 32),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class AuthGate extends StatelessWidget {
  const AuthGate({super.key});
  @override
  Widget build(BuildContext context) {
    return StreamBuilder<User?>(
      stream: FirebaseAuth.instance.authStateChanges(),
      builder: (context, snap) {
        if (snap.connectionState == ConnectionState.waiting) {
          return const Scaffold(
              body: Center(child: CircularProgressIndicator()));
        }
        return UpdateGate(
          child: snap.data == null
              ? const LoginScreen()
              : const LocationGate(
                  child: InstallPermissionGate(child: ShareGate(child: HomeScreen()))),
        );
      },
    );
  }
}
