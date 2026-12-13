import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'analytics.dart';
import 'constants.dart';

/// Public profile of a student: shown in chats, likes and notifications.
/// The picture is a small 128x128 JPEG stored inside the profile document, so showing
/// someone costs exactly one read (and none while it is in the phone's cache).
class Profile {
  final String uid, name;
  final String? photo, googlePhoto, group;
  /// Who may see this person's photo: all | class | none (their privacy choice)
  final String? pvPhoto;
  Profile({required this.uid, required this.name, this.photo, this.googlePhoto, this.group, this.pvPhoto});

  late final Uint8List? bytes = _decode(photo);

  static Uint8List? _decode(String? v) {
    if (v == null || v.isEmpty) return null;
    try {
      final i = v.indexOf(',');
      return base64Decode(i >= 0 ? v.substring(i + 1) : v);
    } catch (_) {
      return null;
    }
  }

  factory Profile.fromMap(String uid, Map<String, dynamic> m) => Profile(
        uid: uid,
        name: '${m['name'] ?? 'ব্যবহারকারী'}',
        photo: m['photo'] as String?,
        googlePhoto: m['googlePhoto'] as String?,
        group: m['group'] as String?,
        pvPhoto: m['pvPhoto'] as String?,
      );
}

/// Square-crops and shrinks a picture to a 128x128 JPEG (runs in the background).
Uint8List? avatarJpeg(Uint8List bytes) {
  final d = img.decodeImage(bytes);
  if (d == null) return null;
  final src = img.bakeOrientation(d);
  final side = math.min(src.width, src.height);
  final sq = img.copyCrop(src,
      x: (src.width - side) ~/ 2, y: (src.height - side) ~/ 2, width: side, height: side);
  final small = img.copyResize(sq, width: 128, height: 128);
  return Uint8List.fromList(img.encodeJpg(small, quality: 68));
}

class ProfileService {
  static final Map<String, Profile> _mem = {};
  static const _ttlMs = 12 * 3600 * 1000;
  static Profile? _mine;
  /// My own class (used by the privacy choices "my class only").
  static String? get myGroup => _mine?.group;
  static Future<Profile>? _fut;

  static Profile? peek(String uid) => _mem[uid];

  static Future<String?> customName(String uid) async =>
      (await SharedPreferences.getInstance()).getString('custom_name_$uid');

  static void _remember(SharedPreferences p, Profile pr) {
    _mem[pr.uid] = pr;
    p.setInt('profat_${pr.uid}', DateTime.now().millisecondsSinceEpoch);
  }

  /// Someone's profile. Uses the phone's cache for 12 hours, so it rarely costs a read.
  static Future<Profile> get(String uid, {bool force = false}) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final m = _mem[uid];
    final p = await SharedPreferences.getInstance();
    final at = p.getInt('profat_$uid') ?? 0;
    if (!force && m != null && now - at < _ttlMs) return m;
    final ref = FirebaseFirestore.instance.collection('profiles').doc(uid);
    if (!force && now - at < _ttlMs) {
      try {
        final c = await ref.get(const GetOptions(source: Source.cache));
        if (c.exists && c.data() != null) {
          final pr = Profile.fromMap(uid, c.data()!);
          _mem[uid] = pr;
          return pr;
        }
      } catch (_) {}
    }
    try {
      final s = await ref.get().timeout(const Duration(seconds: 8));
      final d = s.data();
      final pr = d == null ? Profile(uid: uid, name: 'ব্যবহারকারী') : Profile.fromMap(uid, d);
      _remember(p, pr);
      return pr;
    } catch (_) {
      return m ?? Profile(uid: uid, name: 'ব্যবহারকারী');
    }
  }

  static Future<Profile> mine() {
    if (_mine != null) return Future.value(_mine!);
    return _fut ??= ensureMine().whenComplete(() => _fut = null);
  }

  /// Makes sure the signed-in user has a profile (created from the Google account the first time).
  static Future<Profile> ensureMine() async {
    final u = FirebaseAuth.instance.currentUser;
    if (u == null) return Profile(uid: '', name: 'User');
    final p = await SharedPreferences.getInstance();
    final fallback = Profile(
      uid: u.uid,
      name: p.getString('custom_name_${u.uid}') ?? u.displayName ?? u.email?.split('@').first ?? 'User',
      googlePhoto: u.photoURL,
      group: p.getString('group'),
    );
    try {
      final ref = FirebaseFirestore.instance.collection('profiles').doc(u.uid);
      final s = await ref.get().timeout(const Duration(seconds: 8));
      if (s.exists && s.data() != null) {
        final pr = Profile.fromMap(u.uid, s.data()!);
        _mine = pr;
        _remember(p, pr);
        return pr;
      }
      ref.set({
        'name': fallback.name,
        'nameLower': fallback.name.toLowerCase(),
        'photo': null,
        'googlePhoto': u.photoURL,
        'group': fallback.group,
        'updatedAt': FieldValue.serverTimestamp(),
      }).then((_) {}, onError: (_) {});
      _mine = fallback;
      _remember(p, fallback);
      return fallback;
    } catch (_) {
      return fallback;
    }
  }

  static Future<Profile> updateMine({String? name, Uint8List? photoJpeg, bool removePhoto = false}) async {
    final u = FirebaseAuth.instance.currentUser!;
    final cur = await mine();
    final newName = (name ?? cur.name).trim();
    final photo = removePhoto
        ? null
        : (photoJpeg != null ? 'data:image/jpeg;base64,${base64Encode(photoJpeg)}' : cur.photo);
    final db = FirebaseFirestore.instance;
    await db.collection('profiles').doc(u.uid).set({
      'name': newName,
      'nameLower': newName.toLowerCase(),
      'photo': photo,
      'googlePhoto': u.photoURL,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true)).timeout(const Duration(seconds: 15));
    // the admin panel shows the same name
    db.collection('users').doc(u.uid).set({'name': newName}, SetOptions(merge: true)).then((_) {}, onError: (_) {});
    final p = await SharedPreferences.getInstance();
    await p.setString('custom_name_${u.uid}', newName);
    final pr = Profile(uid: u.uid, name: newName, photo: photo, googlePhoto: u.photoURL, group: cur.group);
    _mine = pr;
    _remember(p, pr);
    return pr;
  }

  /// Keeps the class in the profile so classmates can be found in chat.
  static void setGroup(String g) {
    final u = FirebaseAuth.instance.currentUser;
    if (u == null) return;
    FirebaseFirestore.instance
        .collection('profiles')
        .doc(u.uid)
        .set({'group': g}, SetOptions(merge: true)).then((_) {}, onError: (_) {});
    final m = _mine;
    if (m != null) {
      _mine = Profile(uid: m.uid, name: m.name, photo: m.photo, googlePhoto: m.googlePhoto, group: g);
    }
  }
}

class AvatarView extends StatelessWidget {
  final Profile p;
  final double size;
  const AvatarView(this.p, {super.key, this.size = 40});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    ImageProvider? image;
    final me = FirebaseAuth.instance.currentUser?.uid;
    final hidden = p.uid != me && (p.pvPhoto == 'none' || (p.pvPhoto == 'class' && p.group != ProfileService.myGroup));
    if (hidden) {
      image = null;
    } else if (p.bytes != null) {
      image = MemoryImage(p.bytes!);
    } else if ((p.googlePhoto ?? '').isNotEmpty) {
      image = NetworkImage(p.googlePhoto!);
    }
    return CircleAvatar(
      radius: size / 2,
      backgroundColor: cs.primaryContainer,
      foregroundColor: cs.primary,
      backgroundImage: image,
      child: image == null
          ? Text(p.name.isEmpty ? '?' : String.fromCharCode(p.name.runes.first).toUpperCase(),
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: size * .4))
          : null,
    );
  }
}

/// Avatar for any user id (loads the profile when needed).
class UserAvatar extends StatelessWidget {
  final String uid;
  final double size;
  const UserAvatar({super.key, required this.uid, this.size = 40});

  @override
  Widget build(BuildContext context) {
    final known = ProfileService.peek(uid);
    if (known != null) return AvatarView(known, size: size);
    return FutureBuilder<Profile>(
      future: ProfileService.get(uid),
      builder: (_, s) => s.hasData
          ? AvatarView(s.data!, size: size)
          : CircleAvatar(
              radius: size / 2, backgroundColor: Theme.of(context).colorScheme.primaryContainer),
    );
  }
}

class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key});
  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  final _name = TextEditingController();
  Profile? _p;
  Uint8List? _newPhoto;
  bool _remove = false, _busy = false;
  String _msg = '';

  @override
  void initState() {
    super.initState();
    Analytics.track('open_profile');
    ProfileService.mine().then((p) {
      if (mounted) {
        setState(() {
          _p = p;
          _name.text = p.name;
        });
      }
    });
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    try {
      final f = await ImagePicker()
          .pickImage(source: ImageSource.gallery, maxWidth: 900, maxHeight: 900, imageQuality: 85);
      if (f == null) return;
      final out = await compute(avatarJpeg, await f.readAsBytes());
      if (out == null) {
        setState(() => _msg = 'ছবিটি পড়া যায়নি।');
        return;
      }
      setState(() {
        _newPhoto = out;
        _remove = false;
        _msg = '';
      });
    } catch (_) {
      if (mounted) setState(() => _msg = 'ছবি নেওয়া যায়নি।');
    }
  }

  Future<void> _save() async {
    final n = _name.text.trim();
    if (n.length < 2 || n.length > 40) {
      setState(() => _msg = 'নাম ২ থেকে ৪০ অক্ষরের মধ্যে হতে হবে।');
      return;
    }
    setState(() {
      _busy = true;
      _msg = '';
    });
    try {
      await ProfileService.updateMine(name: n, photoJpeg: _newPhoto, removePhoto: _remove);
      Analytics.track('edit_profile');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('প্রোফাইল সেভ হয়েছে।')));
        Navigator.pop(context);
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _msg = 'সেভ করা যায়নি। ইন্টারনেট দেখে আবার চেষ্টা করুন।';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final p = _p;
    Widget avatar;
    if (_newPhoto != null) {
      avatar = CircleAvatar(radius: 56, backgroundImage: MemoryImage(_newPhoto!));
    } else if (p != null) {
      avatar = AvatarView(
          _remove
              ? Profile(uid: p.uid, name: _name.text, googlePhoto: p.googlePhoto)
              : p,
          size: 112);
    } else {
      avatar = const CircleAvatar(radius: 56);
    }
    return Scaffold(
      appBar: AppBar(title: const Text('আমার প্রোফাইল')),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Center(
            child: GestureDetector(
              onTap: _busy ? null : _pick,
              child: Stack(children: [
                avatar,
                Positioned(
                  right: 0,
                  bottom: 0,
                  child: CircleAvatar(
                      radius: 18,
                      backgroundColor: cs.primary,
                      child: Icon(Icons.photo_camera, size: 18, color: cs.onPrimary)),
                ),
              ]),
            ),
          ),
          if (_newPhoto != null || (p?.photo ?? '').isNotEmpty)
            Center(
              child: TextButton(
                onPressed: _busy
                    ? null
                    : () => setState(() {
                          _newPhoto = null;
                          _remove = true;
                        }),
                child: const Text('ছবি মুছুন'),
              ),
            ),
          const SizedBox(height: 16),
          TextField(
            controller: _name,
            maxLength: 40,
            decoration: const InputDecoration(labelText: 'আপনার নাম', border: OutlineInputBorder()),
          ),
          if (p?.group != null && kGroups[p!.group] != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text('ক্লাস: ${kGroups[p.group]}', style: TextStyle(color: cs.onSurfaceVariant)),
            ),
          Text('আপনার নাম ও ছবি চ্যাট, লাইক ও নোটে অন্য শিক্ষার্থীরা দেখতে পাবে।',
              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12)),
          if (_msg.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(_msg, style: TextStyle(color: cs.error)),
            ),
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: _busy || p == null ? null : _save,
            icon: _busy
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.check),
            label: const Text('সেভ করুন'),
          ),
        ],
      ),
    );
  }
}
