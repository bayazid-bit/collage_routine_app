import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'info_pages.dart';
import 'services.dart';

/// Blocks the app until location service and permission are on.
class LocationGate extends StatefulWidget {
  final Widget child;
  const LocationGate({super.key, required this.child});
  @override
  State<LocationGate> createState() => _LocationGateState();
}

class _LocationGateState extends State<LocationGate> with WidgetsBindingObserver {
  bool? _ok;
  bool _serviceOff = false, _forever = false, _synced = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) _check();
  }

  Future<void> _check() async {
    final svc = await Geolocator.isLocationServiceEnabled();
    final p = await Geolocator.checkPermission();
    final ok = svc && (p == LocationPermission.whileInUse || p == LocationPermission.always);
    if (!mounted) return;
    setState(() {
      _ok = ok;
      _serviceOff = !svc;
      _forever = p == LocationPermission.deniedForever;
    });
    if (ok && !_synced) {
      _synced = true;
      recordAppOpen();
    }
  }

  Future<void> _allow() async {
    if (_serviceOff) {
      await Geolocator.openLocationSettings();
    } else if (_forever) {
      await Geolocator.openAppSettings();
    } else {
      await Geolocator.requestPermission();
      _check();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_ok == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (_ok == true) return widget.child;

    final cs = Theme.of(context).colorScheme;
    final label = _serviceOff
        ? 'Turn on location'
        : _forever
            ? 'Open app settings'
            : 'Allow location';
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            children: [
              const Spacer(),
              Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(color: cs.primaryContainer, shape: BoxShape.circle),
                child: Icon(Icons.location_on_rounded, size: 56, color: cs.primary),
              ),
              const SizedBox(height: 24),
              const Text('Location access is required',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
              const SizedBox(height: 12),
              Text(
                _serviceOff
                    ? 'Your phone\'s location is turned off. Please turn it on to continue.'
                    : _forever
                        ? 'Location permission was blocked. Open app settings and allow Location.'
                        : 'This app records your approximate (coarse) location when you open it and when you read a notice. It is used only to improve the app in the future and is not sold or shared with advertisers.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 16)),
                  onPressed: _allow,
                  child: Text(label),
                ),
              ),
              const Spacer(),
              TextButton(
                onPressed: () => Navigator.of(context)
                    .push(MaterialPageRoute(builder: (_) => const PrivacyPage())),
                child: const Text('Read the Privacy Policy'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
