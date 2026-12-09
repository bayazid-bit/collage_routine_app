import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:gal/gal.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'constants.dart';
import 'analytics.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'features.dart';
import 'notifications.dart';
import 'profiles.dart';
import 'services.dart';
import 'notifications.dart';
import 'profiles.dart';

Uint8List? _decode(dynamic v) {
  try {
    final s = '$v';
    final i = s.indexOf(',');
    return base64Decode(i >= 0 ? s.substring(i + 1) : s);
  } catch (_) {
    return null;
  }
}

String _uri(Uint8List b) => 'data:image/jpeg;base64,${base64Encode(b)}';

String _by(Map<String, dynamic> n) =>
    '${n['uid'] ?? ''}'.isEmpty ? 'অ্যাডমিন' : '${n['by'] ?? 'শিক্ষার্থী'}';

// ---- picture preparation (runs in a background isolate so the app does not freeze) ----
img.Image _fit(img.Image s, int side) {
  if (s.width <= side && s.height <= side) return s;
  return s.width >= s.height
      ? img.copyResize(s, width: side)
      : img.copyResize(s, height: side);
}

/// Returns a compressed full picture (under ~650 KB) and a small thumbnail.
Map<String, Uint8List> _prepare(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) throw const FormatException('bad image');
  final src = img.bakeOrientation(decoded);
  var side = 1600, q = 72;
  var full = Uint8List(0);
  for (var i = 0; i < 8; i++) {
    full = Uint8List.fromList(img.encodeJpg(_fit(src, side), quality: q));
    if ((full.length * 4 / 3).ceil() <= 880000) break; // Firestore document limit is 1 MB
    q = math.max(40, q - 8);
    side = (side * .85).round();
  }
  final thumb = Uint8List.fromList(img.encodeJpg(_fit(src, 360), quality: 60));
  return {'full': full, 'thumb': thumb};
}

Future<bool> _confirm(BuildContext context, String text) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(text),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('না')),
        TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('হ্যাঁ')),
      ],
    ),
  );
  return r == true;
}

/// Daily class notes (pictures) posted by the admin and by students.
/// Small thumbnails are in class_notes; the full picture is loaded only when opened.
class NotesPage extends StatefulWidget {
  final String group;
  const NotesPage({super.key, required this.group});
  @override
  State<NotesPage> createState() => _NotesPageState();
}

class _NotesPageState extends State<NotesPage> {
  late String _group = widget.group;

  @override
  void initState() {
    super.initState();
    Analytics.track('view_notes');
  }

  Future<void> _post() async {
    final r = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
        child: _PostSheet(group: _group),
      ),
    );
    if (r != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(r == 'ok'
              ? 'নোট পোস্ট হয়েছে।'
              : 'ইন্টারনেট ধীর। নোট পরে নিজে থেকেই আপলোড হয়ে যাবে।')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('ক্লাস নোট')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _post,
        icon: const Icon(Icons.add_a_photo_outlined),
        label: const Text('নোট পোস্ট করুন'),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: DropdownButtonFormField<String>(
              initialValue: _group,
              decoration: const InputDecoration(
                  border: OutlineInputBorder(), prefixIcon: Icon(Icons.school_outlined)),
              items: [
                for (final e in kGroups.entries)
                  DropdownMenuItem(value: e.key, child: Text(e.value)),
              ],
              onChanged: (v) => setState(() => _group = v ?? _group),
            ),
          ),
          Expanded(
            child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: FirebaseFirestore.instance
                  .collection('class_notes')
                  .where('group', whereIn: [_group, 'all']).snapshots(),
              builder: (context, snap) {
                if (snap.hasError) return const Center(child: Text('নোট লোড করা যায়নি।'));
                if (!snap.hasData) return const Center(child: CircularProgressIndicator());
                final notes = snap.data!.docs
                    .map((d) => <String, dynamic>{...d.data(), '_id': d.id})
                    .toList()
                  ..sort((a, b) {
                    final c = '${b['date']}'.compareTo('${a['date']}');
                    if (c != 0) return c;
                    final ta = a['createdAt'] is Timestamp ? (a['createdAt'] as Timestamp).seconds : 1 << 40;
                    final tb = b['createdAt'] is Timestamp ? (b['createdAt'] as Timestamp).seconds : 1 << 40;
                    return tb.compareTo(ta);
                  });
                if (notes.isEmpty) {
                  return Center(
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.photo_library_outlined, size: 56, color: cs.outline),
                      const SizedBox(height: 10),
                      Text('এখনো কোনো নোট নেই। প্রথম নোটটি আপনি পোস্ট করুন!',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: cs.outline, fontSize: 16)),
                    ]),
                  );
                }
                final byDate = <String, List<Map<String, dynamic>>>{};
                for (final n in notes) {
                  byDate.putIfAbsent('${n['date']}', () => []).add(n);
                }
                return ListView(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
                  children: [
                    for (final e in byDate.entries) ...[
                      Padding(
                        padding: const EdgeInsets.only(top: 6, bottom: 8),
                        child: Text('${dayBn(e.key)}, ${dmy(e.key)}',
                            style: TextStyle(
                                fontSize: 16, fontWeight: FontWeight.w800, color: cs.primary)),
                      ),
                      GridView.count(
                        crossAxisCount: 2,
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        mainAxisSpacing: 10,
                        crossAxisSpacing: 10,
                        childAspectRatio: 1.05,
                        children: [for (final n in e.value) _tile(context, n)],
                      ),
                      const SizedBox(height: 10),
                    ],
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _tile(BuildContext context, Map<String, dynamic> n) {
    final bytes = _decode(n['thumb']);
    final title = '${n['title'] ?? ''}'.trim();
    return GestureDetector(
      onTap: () => Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => NoteViewer(note: n))),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Stack(
          fit: StackFit.expand,
          children: [
            bytes == null
                ? Container(color: Colors.black12, child: const Icon(Icons.broken_image))
                : Image.memory(bytes, fit: BoxFit.cover, gaplessPlayback: true),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
                padding: const EdgeInsets.fromLTRB(10, 18, 10, 8),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.transparent, Colors.black87]),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (title.isNotEmpty)
                      Text(title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: Colors.white, fontWeight: FontWeight.w600)),
                    Text(_by(n),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white70, fontSize: 11)),
                    if (Features.likes)
                      Text('♥ ${n['likes'] ?? 0}   👁 ${n['views'] ?? 0}',
                          style: const TextStyle(color: Colors.white70, fontSize: 11)),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Bottom sheet where a student picks pictures and posts them to the class.
class _PostSheet extends StatefulWidget {
  final String group;
  const _PostSheet({required this.group});
  @override
  State<_PostSheet> createState() => _PostSheetState();
}

class _PostSheetState extends State<_PostSheet> {
  static const _max = 5;
  final _title = TextEditingController();
  final _picker = ImagePicker();
  final List<Uint8List> _imgs = [];
  DateTime _date = DateTime.now();
  bool _busy = false;
  String _msg = '';

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  Future<void> _fromGallery() async {
    try {
      final files = await _picker.pickMultiImage(
          maxWidth: 1800, maxHeight: 1800, imageQuality: 80);
      for (final f in files) {
        if (_imgs.length >= _max) break;
        _imgs.add(await f.readAsBytes());
      }
      if (mounted) setState(() => _msg = '');
    } catch (_) {
      if (mounted) setState(() => _msg = 'ছবি নেওয়া যায়নি।');
    }
  }

  Future<void> _fromCamera() async {
    try {
      final f = await _picker.pickImage(
          source: ImageSource.camera, maxWidth: 1800, maxHeight: 1800, imageQuality: 80);
      if (f != null && _imgs.length < _max) _imgs.add(await f.readAsBytes());
      if (mounted) setState(() => _msg = '');
    } catch (_) {
      if (mounted) setState(() => _msg = 'ক্যামেরা খোলা যায়নি।');
    }
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: now.subtract(const Duration(days: 60)),
      lastDate: now.add(const Duration(days: 1)),
    );
    if (d != null) setState(() => _date = d);
  }

  Future<void> _post() async {
    final u = FirebaseAuth.instance.currentUser;
    if (u == null || _imgs.isEmpty) return;
    setState(() {
      _busy = true;
      _msg = '';
    });
    final db = FirebaseFirestore.instance;
    final myName = (await ProfileService.mine()).name;
    var queued = false;
    try {
      for (var i = 0; i < _imgs.length; i++) {
        if (mounted) setState(() => _msg = '${i + 1}/${_imgs.length} আপলোড হচ্ছে...');
        final p = await compute(_prepare, _imgs[i]);
        final ref = db.collection('class_notes').doc();
        final b = db.batch();
        b.set(ref, {
          'group': widget.group,
          'date': ymd(_date),
          'title': _title.text.trim(),
          'thumb': _uri(p['thumb']!),
          'createdAt': FieldValue.serverTimestamp(),
          'uid': u.uid,
          'by': myName,
          'likes': 0,
          'views': 0,
        });
        b.set(db.collection('class_note_images').doc(ref.id), {'data': _uri(p['full']!)});
        try {
          await b.commit().timeout(const Duration(seconds: 25));
        } on TimeoutException {
          queued = true; // saved on the phone, will upload when the connection is good
        }
      }
      Analytics.track('post_note', {'pictures': _imgs.length});
      if (mounted) Navigator.pop(context, queued ? 'queued' : 'ok');
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _msg = 'পোস্ট করা যায়নি। আবার চেষ্টা করুন।';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('ক্লাস নোট পোস্ট করুন',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
          const SizedBox(height: 4),
          Text('${kGroups[widget.group]} এর সবাই এই নোট দেখতে ও ডাউনলোড করতে পারবে। শুধু ক্লাসের নোট দিন।',
              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13)),
          const SizedBox(height: 14),
          TextField(
            controller: _title,
            decoration: const InputDecoration(
                labelText: 'বিষয় / শিরোনাম (যেমন: পদার্থ বিজ্ঞান - অধ্যায় ৩)',
                border: OutlineInputBorder()),
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: _busy ? null : _pickDate,
            icon: const Icon(Icons.event),
            label: Text('তারিখ: ${dmy(ymd(_date))}'),
          ),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _busy || _imgs.length >= _max ? null : _fromGallery,
                icon: const Icon(Icons.photo_library_outlined),
                label: const Text('গ্যালারি'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _busy || _imgs.length >= _max ? null : _fromCamera,
                icon: const Icon(Icons.photo_camera_outlined),
                label: const Text('ক্যামেরা'),
              ),
            ),
          ]),
          if (_imgs.isNotEmpty) ...[
            const SizedBox(height: 12),
            SizedBox(
              height: 84,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _imgs.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (_, i) => Stack(children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Image.memory(_imgs[i], width: 84, height: 84, fit: BoxFit.cover),
                  ),
                  Positioned(
                    right: 0,
                    top: 0,
                    child: GestureDetector(
                      onTap: _busy ? null : () => setState(() => _imgs.removeAt(i)),
                      child: const CircleAvatar(
                          radius: 11,
                          backgroundColor: Colors.black54,
                          child: Icon(Icons.close, size: 14, color: Colors.white)),
                    ),
                  ),
                ]),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('${_imgs.length}/$_max টি ছবি',
                  style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12)),
            ),
          ],
          if (_msg.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(_msg, style: TextStyle(color: _busy ? cs.primary : cs.error)),
            ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _busy || _imgs.isEmpty ? null : _post,
              icon: _busy
                  ? const SizedBox(
                      width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.cloud_upload_outlined),
              label: const Text('পোস্ট করুন'),
            ),
          ),
        ],
      ),
    );
  }
}

/// Full picture: pinch to zoom, save to gallery, report, and delete (own posts).
class NoteViewer extends StatefulWidget {
  final Map<String, dynamic> note;
  const NoteViewer({super.key, required this.note});
  @override
  State<NoteViewer> createState() => _NoteViewerState();
}

class _NoteViewerState extends State<NoteViewer> {
  late final String _id = '${widget.note['_id']}';
  late final Future<Uint8List?> _img = FirebaseFirestore.instance
      .collection('class_note_images')
      .doc(_id)
      .get()
      .then((s) => _decode(s.data()?['data']));
  Uint8List? _bytes;
  bool? _liked;
  static int _count(dynamic v) => v is num ? v.toInt() : 0;
  late int _likes = _count(widget.note['likes']);
  late int _views = _count(widget.note['views']);

  @override
  void initState() {
    super.initState();
    Analytics.track('view_note_picture');
    // Record this view to note_views collection (with passive location + thumb)
    recordNoteView(
      noteId: _id,
      noteTitle: '\${widget.note['title'] ?? ''}',
      noteType: 'image',
      noteThumb: '\${widget.note['thumb'] ?? ''}',
      noteGroup: '\${widget.note['group'] ?? ''}',
    );
    _loadMeta();
  }

  DocumentReference<Map<String, dynamic>> get _noteRef =>
      FirebaseFirestore.instance.collection('class_notes').doc(_id);

  /// Did I like this note? (1 read) and count my first view of it (2 writes, once per note).
  Future<void> _loadMeta() async {
    if (!Features.likes) return;
    final me = FirebaseAuth.instance.currentUser;
    if (me == null) return;
    try {
      final s = await _noteRef.collection('likes').doc(me.uid).get().timeout(const Duration(seconds: 8));
      if (mounted) setState(() => _liked = s.exists);
    } catch (_) {}
    _registerView(me);
  }

  Future<void> _registerView(User me) async {
    if ('${widget.note['uid'] ?? ''}' == me.uid) return;
    final p = await SharedPreferences.getInstance();
    final key = 'viewed_${me.uid}';
    final seen = p.getStringList(key) ?? <String>[];
    if (seen.contains(_id)) return;
    try {
      await FirebaseFirestore.instance.runTransaction((tx) async {
        final vref = _noteRef.collection('viewers').doc(me.uid);
        final v = await tx.get(vref);
        if (!v.exists) {
          tx.set(vref, {'time': FieldValue.serverTimestamp()});
          tx.update(_noteRef, {'views': FieldValue.increment(1)});
        }
      }).timeout(const Duration(seconds: 15));
      seen.add(_id);
      await p.setStringList(key, seen.length > 300 ? seen.sublist(seen.length - 300) : seen);
      if (mounted) setState(() => _views++);
    } catch (_) {}
  }

  Future<void> _toggleLike() async {
    final me = FirebaseAuth.instance.currentUser;
    if (me == null || _liked == null) return;
    final liking = !_liked!;
    final name = (await ProfileService.mine()).name;
    setState(() {
      _liked = liking;
      _likes += liking ? 1 : -1;
    });
    try {
      final likeRef = _noteRef.collection('likes').doc(me.uid);
      final b = FirebaseFirestore.instance.batch();
      if (liking) {
        b.set(likeRef, {'uid': me.uid, 'name': name, 'time': FieldValue.serverTimestamp()});
      } else {
        b.delete(likeRef);
      }
      b.update(_noteRef, {'likes': FieldValue.increment(liking ? 1 : -1)});
      await b.commit().timeout(const Duration(seconds: 15));
      Analytics.track(liking ? 'like_note' : 'unlike_note');
      final owner = '${widget.note['uid'] ?? ''}';
      if (owner.isNotEmpty && owner != me.uid) {
        final nid = 'like_${_id}_${me.uid}';
        if (liking) {
          notifyUser(
            toUid: owner,
            id: nid,
            type: 'like',
            text: '$name আপনার নোটে লাইক দিয়েছেন',
            extra: {'noteId': _id, 'noteTitle': '${widget.note['title'] ?? ''}'},
          );
        } else {
          FirebaseFirestore.instance
              .collection('users')
              .doc(owner)
              .collection('notifications')
              .doc(nid)
              .delete()
              .then((_) {}, onError: (_) {});
        }
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _liked = !liking;
          _likes += liking ? -1 : 1;
        });
        _say('লাইক দেওয়া যায়নি। ইন্টারনেট দেখুন।');
      }
    }
  }

  Future<void> _showLikers() async {
    if (_likes <= 0) return;
    try {
      final s = await _noteRef
          .collection('likes')
          .orderBy('time', descending: true)
          .limit(50)
          .get()
          .timeout(const Duration(seconds: 10));
      if (!mounted) return;
      showModalBottomSheet(
        context: context,
        showDragHandle: true,
        builder: (_) => SafeArea(
          child: ListView(shrinkWrap: true, children: [
            for (final d in s.docs)
              ListTile(leading: UserAvatar(uid: d.id, size: 36), title: Text('${d.data()['name'] ?? ''}')),
          ]),
        ),
      );
    } catch (_) {}
  }

  bool get _mine {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    return uid != null && '${widget.note['uid'] ?? ''}' == uid;
  }

  void _say(String t) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));
  }

  Future<void> _save() async {
    final b = _bytes;
    if (b == null) return;
    try {
      // putImageBytes asks for storage permission by itself when the phone needs it
      await Gal.putImageBytes(b, album: 'RGC Routine');
      Analytics.track('download_note');
      _say('গ্যালারিতে সেভ হয়েছে।');
    } catch (_) {
      _say('সেভ করা যায়নি। অনুমতি দিয়ে আবার চেষ্টা করুন।');
    }
  }

  Future<void> _report() async {
    final u = FirebaseAuth.instance.currentUser;
    if (u == null || !await _confirm(context, 'এই নোটটি রিপোর্ট করবেন?')) return;
    try {
      await FirebaseFirestore.instance
          .collection('note_reports')
          .doc('${_id}_${u.uid}')
          .set({'noteId': _id, 'userId': u.uid, 'time': FieldValue.serverTimestamp()}).timeout(
              const Duration(seconds: 10));
    } catch (_) {}
    Analytics.track('report_note');
    _say('রিপোর্ট করা হয়েছে। ধন্যবাদ।');
  }

  Future<void> _delete() async {
    if (!await _confirm(context, 'নোটটি মুছে ফেলবেন?')) return;
    final db = FirebaseFirestore.instance;
    final b = db.batch();
    b.delete(db.collection('class_notes').doc(_id));
    b.delete(db.collection('class_note_images').doc(_id));
    try {
      await b.commit().timeout(const Duration(seconds: 15));
    } catch (_) {}
    Analytics.track('delete_note');
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final title = '${widget.note['title'] ?? ''}'.trim();
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: Text(title.isEmpty ? 'ক্লাস নোট' : title),
        actions: [
          IconButton(
              tooltip: 'ডাউনলোড', icon: const Icon(Icons.download_rounded), onPressed: _save),
          if (_mine)
            IconButton(
                tooltip: 'মুছুন', icon: const Icon(Icons.delete_outline), onPressed: _delete)
          else
            IconButton(
                tooltip: 'রিপোর্ট', icon: const Icon(Icons.flag_outlined), onPressed: _report),
        ],
      ),
      body: FutureBuilder<Uint8List?>(
        future: _img,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          final b = snap.data;
          if (b == null) {
            return const Center(
                child: Text('ছবি লোড করা যায়নি। ইন্টারনেট চালু করে আবার চেষ্টা করুন।',
                    textAlign: TextAlign.center, style: TextStyle(color: Colors.white)));
          }
          _bytes = b;
          return Column(
            children: [
              Expanded(
                child: InteractiveViewer(
                    maxScale: 6, child: Center(child: Image.memory(b, fit: BoxFit.contain))),
              ),
              if (Features.likes)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(children: [
                    IconButton(
                      onPressed: _liked == null ? null : _toggleLike,
                      icon: Icon(_liked == true ? Icons.favorite : Icons.favorite_border,
                          color: _liked == true ? Colors.redAccent : Colors.white),
                    ),
                    GestureDetector(
                      onTap: _showLikers,
                      child: Text('$_likes টি লাইক', style: const TextStyle(color: Colors.white)),
                    ),
                    const Spacer(),
                    const Icon(Icons.visibility_outlined, color: Colors.white70, size: 18),
                    const SizedBox(width: 6),
                    Text('$_views', style: const TextStyle(color: Colors.white70)),
                  ]),
                ),
              Padding(
                padding: const EdgeInsets.all(10),
                child: Text('পোস্ট করেছেন: ${_by(widget.note)}',
                    style: const TextStyle(color: Colors.white70, fontSize: 12)),
              ),
            ],
          );
        },
      ),
    );
  }
}
