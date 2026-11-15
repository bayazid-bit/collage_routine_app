import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'info_pages.dart';
import 'services.dart';

/// Blocks the app until the Location PERMISSION is granted.
/// If the phone's location switch is off, the app still opens (no redirect to settings):
/// it shows a small hint and records opens without a location until it is turned on.
class LocationGate extends StatefulWidget {
  final Widget child;
  const LocationGate({super.key, required this.child});
  @override
  State<LocationGate> createState() => _LocationGateState();
}

class _LocationGateState extends State<LocationGate>
    with WidgetsBindingObserver {
  bool? _ok;
  bool _forever = false, _synced = false, _hinted = false;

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
    final svcOn = await Geolocator.isLocationServiceEnabled();
    final p = await Geolocator.checkPermission();
    final ok =
        p == LocationPermission.whileInUse || p == LocationPermission.always;
    if (!mounted) return;
    setState(() {
      _ok = ok;
      _forever = p == LocationPermission.deniedForever;
    });
    if (ok && !_synced) {
      _synced = true;
      recordAppOpen();
    }
    if (ok && !svcOn && !_hinted) {
      _hinted = true;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        duration: const Duration(seconds: 10),
        content: const Text(
            'Location is turned off on your phone. Turn it on so the app can record your location.'),
        action: SnackBarAction(
            label: 'Turn on',
            onPressed: () => Geolocator.openLocationSettings()),
      ));
    }
  }

  Future<void> _allow() async {
    if (_forever) {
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
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            children: [
              const Spacer(),
              Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                    color: cs.primaryContainer, shape: BoxShape.circle),
                child: Icon(Icons.location_on_rounded,
                    size: 56, color: cs.primary),
              ),
              const SizedBox(height: 24),
              const Text('Location permission is required',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
              const SizedBox(height: 12),
              Text(
                _forever
                    ? 'Location permission was blocked. Open app settings and allow Location.'
                    : 'This app records your approximate (coarse) location when you open it and when you read a notice. It is used only to improve the app in the future and is not sold or shared with advertisers.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 16)),
                  onPressed: _allow,
                  child:
                      Text(_forever ? 'Open app settings' : 'Allow location'),
                ),
              ),
              const Spacer(),
              TextButton(
                onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const PrivacyPage())),
                child: const Text('Read the Privacy Policy'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
