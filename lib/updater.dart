import 'dart:async';
import 'dart:io' show Platform;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:ota_update/ota_update.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'analytics.dart';
import 'constants.dart';
import 'links.dart';

/// true  = every user must switch on "Install unknown apps" for this app (needed for self-update).
/// false = only asked when an update is installed.
/// NOTE: Google Play does not allow apps that install other APKs. Set this to false and remove
/// the updater before ever publishing to the Play Store.
const kRequireInstallPermission = false; // asked only when the user taps Update

// Talks to MainActivity.kt (see apply_installer_channel.sh) to ask Android whether this app
// may install other apps ("Install unknown apps"), and to open that settings page.
const _installChannel = MethodChannel('rgc/install');

Future<bool> canInstallApps() async {
  try {
    return await _installChannel.invokeMethod<bool>('canInstall') ?? false;
  } catch (_) {
    return true; // if the check is unavailable, never lock people out
  }
}

Future<void> openInstallSettings() async {
  try {
    await _installChannel.invokeMethod('openSettings');
  } catch (_) {}
}

class UpdateInfo {
  final int code, minCode;
  final String name, notes, url, sha256;
  const UpdateInfo(
      {required this.code,
      required this.minCode,
      required this.name,
      required this.notes,
      required this.url,
      required this.sha256});
}

int _n(dynamic v) => v is num ? v.toInt() : (int.tryParse('$v') ?? 0);

/// The version published on the website (admin panel > App download). Null when offline.
Future<UpdateInfo?> fetchUpdateInfo() async {
  try {
    final snap = await FirebaseFirestore.instance
        .collection('app_config')
        .doc('download')
        .get(const GetOptions(source: Source.server))
        .timeout(const Duration(seconds: 8));
    final d = snap.data();
    if (d == null) return null;
    var url = '${d['url'] ?? '/downloads/college-routine.apk'}'.trim();
    if (url.startsWith('/')) url = '$kSiteUrl$url';
    return UpdateInfo(
      code: _n(d['versionCode']),
      minCode: _n(d['minVersionCode']),
      name: '${d['version'] ?? ''}',
      notes: '${d['notes'] ?? ''}',
      url: url,
      sha256: '${d['sha256'] ?? ''}'.trim().toLowerCase(),
    );
  } catch (_) {
    return null;
  }
}

Future<int> currentBuild() async {
  try {
    return int.tryParse((await PackageInfo.fromPlatform()).buildNumber) ?? 0;
  } catch (_) {
    return 0;
  }
}

/// Checks for a new version when the app starts. Optional updates show a dialog once per run;
/// updates below "minimum version" replace the app with a screen that cannot be skipped.
class UpdateGate extends StatefulWidget {
  final Widget child;
  const UpdateGate({super.key, required this.child});
  @override
  State<UpdateGate> createState() => _UpdateGateState();
}

class _UpdateGateState extends State<UpdateGate> {
  static bool _askedThisRun = false;
  UpdateInfo? _force;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    if (!Platform.isAndroid) return;
    final info = await fetchUpdateInfo();
    if (info == null || info.code <= 0 || !mounted) return;
    final now = await currentBuild();
    if (info.code <= now || !mounted) return;
    if (info.minCode > now) {
      setState(() => _force = info);
      return;
    }
    if (_askedThisRun) return;
    _askedThisRun = true;
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('নতুন আপডেট এসেছে'),
        content: SingleChildScrollView(
          child: Text('ভার্সন ${info.name}${info.notes.trim().isEmpty ? '' : '\n\n${info.notes}'}'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('পরে')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('আপডেট করুন')),
        ],
      ),
    );
    if (go == true && mounted) {
      Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => UpdateScreen(info: info, forced: false)));
    }
  }

  @override
  Widget build(BuildContext context) =>
      _force != null ? UpdateScreen(info: _force!, forced: true) : widget.child;
}

/// Downloads the new APK inside the app and opens Android's installer.
class UpdateScreen extends StatefulWidget {
  final UpdateInfo info;
  final bool forced;
  const UpdateScreen({super.key, required this.info, required this.forced});
  @override
  State<UpdateScreen> createState() => _UpdateScreenState();
}

class _UpdateScreenState extends State<UpdateScreen> with WidgetsBindingObserver {
  StreamSubscription<OtaEvent>? _sub;
  bool _busy = false, _error = false, _waiting = false;
  int _progress = 0;
  String _msg = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _sub?.cancel();
    super.dispose();
  }

  /// Back from the "Install unknown apps" settings page: continue automatically.
  @override
  void didChangeAppLifecycleState(AppLifecycleState s) async {
    if (s == AppLifecycleState.resumed && _waiting) {
      if (await canInstallApps()) {
        _waiting = false;
        _start();
      } else {
        _waiting = false;
        _fail('আপডেট করতে "Install unknown apps" অনুমতি চালু করতে হবে। বাটনে চাপ দিয়ে আবার চেষ্টা করুন।');
      }
    }
  }

  void _fail(String m) {
    if (mounted) {
      setState(() {
        _busy = false;
        _error = true;
        _msg = m;
      });
    }
  }

  Future<void> _start() async {
    Analytics.track('tap_update', {'to': widget.info.code});
    setState(() {
      _busy = true;
      _error = false;
      _msg = '';
      _progress = 0;
    });
    // 1) the phone must allow this app to install apps
    if (!await canInstallApps()) {
      _waiting = true;
      if (mounted) setState(() => _msg = '"Allow from this source" চালু করে ব্যাক করুন।');
      await openInstallSettings();
      return;
    }
    // remember that this update was started from inside the app (admin can see "in-app")
    SharedPreferences.getInstance().then((p) => p.setInt('pending_update_to', widget.info.code));
    // 2) download, check, and hand over to the installer
    try {
      _sub?.cancel();
      _sub = OtaUpdate()
          .execute(
            widget.info.url,
            destinationFilename: 'rgc-routine-${widget.info.code}.apk',
            sha256checksum: widget.info.sha256.isEmpty ? null : widget.info.sha256,
          )
          .listen(
        (e) {
          final s = e.status.toString().split('.').last;
          if (s == 'DOWNLOADING') {
            if (mounted) setState(() => _progress = int.tryParse('${e.value}') ?? _progress);
          } else if (s == 'INSTALLING') {
            if (mounted) {
              setState(() {
                _progress = 100;
                _msg = 'ইনস্টল করা হচ্ছে... আসা স্ক্রিনে "Install" চাপুন।';
              });
            }
          } else if (s == 'CHECKSUM_ERROR') {
            _fail('ডাউনলোড করা ফাইলটি ঠিক নেই। আবার চেষ্টা করুন।');
          } else if (s.contains('ERROR')) {
            _fail('আপডেট করা যায়নি। ইন্টারনেট দেখে আবার চেষ্টা করুন।');
          }
        },
        onError: (_) => _fail('আপডেট করা যায়নি। ইন্টারনেট দেখে আবার চেষ্টা করুন।'),
      );
    } catch (_) {
      _fail('আপডেট শুরু করা যায়নি।');
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final info = widget.info;
    return PopScope(
      canPop: !widget.forced,
      child: Scaffold(
        appBar: widget.forced ? null : AppBar(title: const Text('আপডেট')),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              children: [
                const Spacer(),
                Container(
                  padding: const EdgeInsets.all(24),
                  decoration: BoxDecoration(color: cs.primaryContainer, shape: BoxShape.circle),
                  child: Icon(Icons.system_update_rounded, size: 56, color: cs.primary),
                ),
                const SizedBox(height: 24),
                Text(widget.forced ? 'আপডেট করা জরুরি' : 'নতুন ভার্সন এসেছে',
                    style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                Text('ভার্সন ${info.name}',
                    style: TextStyle(color: cs.onSurfaceVariant, fontWeight: FontWeight.w600)),
                if (info.notes.trim().isNotEmpty) ...[
                  const SizedBox(height: 14),
                  Flexible(
                    child: SingleChildScrollView(
                        child: Text(info.notes, textAlign: TextAlign.center)),
                  ),
                ],
                const SizedBox(height: 22),
                if (_busy) ...[
                  LinearProgressIndicator(value: _progress > 0 ? _progress / 100 : null),
                  const SizedBox(height: 8),
                  Text('$_progress%'),
                ],
                if (_msg.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(_msg,
                        textAlign: TextAlign.center,
                        style: TextStyle(color: _error ? cs.error : cs.primary)),
                  ),
                const SizedBox(height: 22),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 16)),
                    onPressed: _busy && !_error ? null : _start,
                    icon: const Icon(Icons.download_rounded),
                    label: Text(_error ? 'আবার চেষ্টা করুন' : 'আপডেট করুন'),
                  ),
                ),
                if (_error)
                  TextButton(
                    onPressed: () => openLink(widget.info.url),
                    child: const Text('ব্রাউজার দিয়ে ডাউনলোড করুন'),
                  ),
                const Spacer(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Makes the user switch on "Install unknown apps" for this app, so it can update itself.
class InstallPermissionGate extends StatefulWidget {
  final Widget child;
  const InstallPermissionGate({super.key, required this.child});
  @override
  State<InstallPermissionGate> createState() => _InstallPermissionGateState();
}

class _InstallPermissionGateState extends State<InstallPermissionGate>
    with WidgetsBindingObserver {
  bool? _ok;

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
    var ok = true;
    if (kRequireInstallPermission && Platform.isAndroid) {
      try {
        ok = await canInstallApps();
      } catch (_) {
        ok = true; // never lock people out because of a check that failed
      }
    }
    if (mounted) setState(() => _ok = ok);
  }

  Future<void> _allow() async {
    Analytics.track('tap_allow_install');
    try {
      await openInstallSettings();
    } catch (_) {}
    _check();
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
                decoration: BoxDecoration(color: cs.primaryContainer, shape: BoxShape.circle),
                child: Icon(Icons.security_update_good_rounded, size: 56, color: cs.primary),
              ),
              const SizedBox(height: 24),
              const Text('অটো আপডেটের অনুমতি দিন',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
              const SizedBox(height: 12),
              Text(
                'নতুন ভার্সন এলে অ্যাপ নিজেই আপডেট হবে। এজন্য "Install unknown apps" অনুমতি চালু করতে হবে। '
                'আসা স্ক্রিনে "Allow from this source" চালু করে ব্যাক করুন।\n\n'
                'Allow "Install unknown apps" for RGC Routine so the app can update itself.',
                textAlign: TextAlign.center,
                style: TextStyle(color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 16)),
                  onPressed: _allow,
                  child: const Text('অনুমতি দিন'),
                ),
              ),
              const Spacer(),
            ],
          ),
        ),
      ),
    );
  }
}
