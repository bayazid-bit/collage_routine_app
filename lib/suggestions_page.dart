import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:io' show Directory, File;
import 'dart:typed_data';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:file_picker/file_picker.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:gal/gal.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'constants.dart';
import 'analytics.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'features.dart';
import 'notifications.dart';
import 'profiles.dart';
import 'file_host.dart';
import 'chat_media.dart' show fileSizeText;
import 'services.dart';
import 'stories.dart';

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

Future<Set<String>> _likedLocal() async {
  final u = FirebaseAuth.instance.currentUser;
  final p = await SharedPreferences.getInstance();
  return (p.getStringList('liked_sug_${u?.uid ?? ''}') ?? []).toSet();
}

Future<void> _setLikedLocal(String id, bool on) async {
  final u = FirebaseAuth.instance.currentUser;
  final p = await SharedPreferences.getInstance();
  final key = 'liked_sug_${u?.uid ?? ''}';
  final s = (p.getStringList(key) ?? []).toSet();
  if (on) {
    s.add(id);
  } else {
    s.remove(id);
  }
  final l = s.toList();
  await p.setStringList(key, l.length > 400 ? l.sublist(l.length - 400) : l);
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
/// Small thumbnails are in exam_suggestions; the full picture is loaded only when opened.
class SuggestionsPage extends StatefulWidget {
  final String group;
  const SuggestionsPage({super.key, required this.group});
  @override
  State<SuggestionsPage> createState() => _SuggestionsPageState();
}

class _SuggestionsPageState extends State<SuggestionsPage> {
  late String _group = widget.group;

  @override
  void initState() {
    super.initState();
    Analytics.track('sug_list');
    _loadLiked();
  }

  Future<void> _post([String? presetKind]) async {
    final kind = presetKind ?? await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('ছবি সাজেশন'),
              subtitle: const Text('ক্যামেরা বা গ্যালারি থেকে'),
              onTap: () => Navigator.pop(ctx, 'image')),
          ListTile(
              leading: const Icon(Icons.picture_as_pdf_outlined),
              title: const Text('PDF সাজেশন'),
              subtitle: const Text('সর্বোচ্চ ১০০ MB'),
              onTap: () => Navigator.pop(ctx, 'pdf')),
        ]),
      ),
    );
    if (kind == null || !mounted) return;
    final r = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
        child: kind == 'pdf' ? _PdfPostSheet(group: _group) : _PostSheet(group: _group),
      ),
    );
    if (r != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(r == 'ok'
              ? 'সাজেশন পোস্ট হয়েছে।'
              : 'ইন্টারনেট ধীর। সাজেশন পরে নিজে থেকেই আপলোড হয়ে যাবে।')));
    }
  }

  final Set<String> _liked = {}; // notes liked on this phone (no extra reads)
  int _shown = 15;

  Future<void> _loadLiked() async {
    final s = await _likedLocal();
    if (mounted) setState(() => _liked.addAll(s));
  }

  Future<void> _toggleLike(Map<String, dynamic> n) async {
    final me = FirebaseAuth.instance.currentUser;
    if (me == null) return;
    final id = '${n['_id']}';
    final liking = !_liked.contains(id);
    final before = ((n['likes'] as num?) ?? 0).toInt();
    setState(() {
      if (liking) {
        _liked.add(id);
      } else {
        _liked.remove(id);
      }
      n['likes'] = before + (liking ? 1 : -1);
    });
    _setLikedLocal(id, liking);
    try {
      final db = FirebaseFirestore.instance;
      final noteRef = db.collection('exam_suggestions').doc(id);
      final likeRef = noteRef.collection('likes').doc(me.uid);
      final exists = (await likeRef.get().timeout(const Duration(seconds: 10))).exists;
      if (exists == liking) return; // already in that state on the server (liked on another phone)
      final name = (await ProfileService.mine()).name;
      final b = db.batch();
      if (liking) {
        b.set(likeRef, {'uid': me.uid, 'name': name, 'time': FieldValue.serverTimestamp()});
      } else {
        b.delete(likeRef);
      }
      b.update(noteRef, {'likes': FieldValue.increment(liking ? 1 : -1)});
      await b.commit().timeout(const Duration(seconds: 15));
      Analytics.track(liking ? 'sug_like' : 'sug_unlike');
      final owner = '${n['uid'] ?? ''}';
      if (owner.isNotEmpty && owner != me.uid) {
        final nid = 'like_${id}_${me.uid}';
        if (liking) {
          notifyUser(
            toUid: owner,
            id: nid,
            type: 'like',
            text: '$name আপনার সাজেশনে লাইক দিয়েছেন',
            extra: {'sugId': id, 'sugTitle': '${n['title'] ?? ''}'},
          );
        } else {
          db.collection('users').doc(owner).collection('notifications').doc(nid).delete().then((_) {}, onError: (_) {});
        }
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          if (liking) {
            _liked.remove(id);
          } else {
            _liked.add(id);
          }
          n['likes'] = before;
        });
        _setLikedLocal(id, !liking);
      }
    }
  }

  void _open(Map<String, dynamic> n) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => SuggestionViewer(note: n)));

  void _comments(Map<String, dynamic> n) => Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => SuggestionCommentsPage(noteId: '${n['_id']}', note: n)));

  Widget _composer(ColorScheme cs) {
    final me = FirebaseAuth.instance.currentUser?.uid ?? '';
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
        child: Column(children: [
          Row(children: [
            UserAvatar(uid: me, size: 40),
            const SizedBox(width: 10),
            Expanded(
              child: GestureDetector(
                onTap: () => _post(),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                  decoration: BoxDecoration(
                    border: Border.all(color: cs.outlineVariant),
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: Text('পরীক্ষার সাজেশন শেয়ার করুন...', style: TextStyle(color: cs.onSurfaceVariant)),
                ),
              ),
            ),
          ]),
          const Divider(height: 14),
          Row(children: [
            Expanded(
              child: TextButton.icon(
                onPressed: () => _post('image'),
                icon: const Icon(Icons.photo_library_rounded, color: Color(0xFF22C55E)),
                label: const Text('ছবি'),
              ),
            ),
            Expanded(
              child: TextButton.icon(
                onPressed: () => _post('pdf'),
                icon: const Icon(Icons.picture_as_pdf_rounded, color: Color(0xFFEF4444)),
                label: const Text('PDF'),
              ),
            ),
          ]),
        ]),
      ),
    );
  }

  Widget _card(ColorScheme cs, Map<String, dynamic> n) {
    final id = '${n['_id']}';
    final isPdf = n['type'] == 'pdf';
    final title = '${n['title'] ?? ''}'.trim();
    final owner = '${n['uid'] ?? ''}';
    final bytes = isPdf ? null : _decode(n['thumb']);
    final likes = ((n['likes'] as num?) ?? 0).toInt();
    final views = ((n['views'] as num?) ?? 0).toInt();
    final cmts = ((n['commentCount'] as num?) ?? 0).toInt();
    final liked = _liked.contains(id);
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
          child: Row(children: [
            owner.isEmpty
                ? CircleAvatar(
                    radius: 20, backgroundColor: cs.primaryContainer, child: Icon(Icons.school_rounded, color: cs.primary))
                : UserAvatar(uid: owner, size: 40),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_by(n), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                Text(
                  [
                    timeAgoBn(n['createdAt']),
                    dmy('${n['date']}'),
                    if (kGroups['${n['group']}'] != null) kGroups['${n['group']}']!,
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                ),
              ]),
            ),
          ]),
        ),
        if (title.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
            child: Text(title, style: const TextStyle(fontSize: 16, height: 1.3)),
          ),
        if (isPdf)
          InkWell(
            onTap: () => _open(n),
            child: Container(
              margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: const Color(0xFFFEE2E2), borderRadius: BorderRadius.circular(14)),
              child: Row(children: [
                const Icon(Icons.picture_as_pdf_rounded, color: Color(0xFFDC2626), size: 40),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${n['fileName'] ?? 'PDF'}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Color(0xFF7F1D1D), fontWeight: FontWeight.w700)),
                    Text('${(((n['fileSize'] as num?) ?? 0) / 1024).round()} KB · খুলতে ট্যাপ করুন',
                        style: const TextStyle(color: Color(0xFF991B1B), fontSize: 12)),
                  ]),
                ),
              ]),
            ),
          )
        else if (bytes != null)
          GestureDetector(
            onTap: () => _open(n),
            child: AspectRatio(
              aspectRatio: 4 / 3,
              child: Image.memory(bytes, width: double.infinity, fit: BoxFit.cover, gaplessPlayback: true),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 4),
          child: Row(children: [
            if (Features.likes) ...[
              Icon(Icons.favorite, size: 16, color: Colors.redAccent.shade200),
              const SizedBox(width: 4),
              Text('$likes', style: TextStyle(color: cs.onSurfaceVariant)),
              const SizedBox(width: 14),
            ],
            Icon(Icons.mode_comment_outlined, size: 16, color: cs.onSurfaceVariant),
            const SizedBox(width: 4),
            Text('$cmts', style: TextStyle(color: cs.onSurfaceVariant)),
            const Spacer(),
            Icon(Icons.visibility_outlined, size: 16, color: cs.onSurfaceVariant),
            const SizedBox(width: 4),
            Text('$views', style: TextStyle(color: cs.onSurfaceVariant)),
          ]),
        ),
        const Divider(height: 8),
        Row(children: [
          if (Features.likes)
            Expanded(
              child: TextButton.icon(
                onPressed: () => _toggleLike(n),
                icon: Icon(liked ? Icons.favorite : Icons.favorite_border, color: liked ? Colors.redAccent : null),
                label: Text('লাইক', style: TextStyle(color: liked ? Colors.redAccent : null)),
              ),
            ),
          Expanded(
            child: TextButton.icon(
              onPressed: () => _comments(n),
              icon: const Icon(Icons.mode_comment_outlined),
              label: const Text('কমেন্ট'),
            ),
          ),
          Expanded(
            child: TextButton.icon(
              onPressed: () => _open(n),
              icon: Icon(isPdf ? Icons.open_in_new : Icons.fullscreen),
              label: Text(isPdf ? 'খুলুন' : 'বড় করুন'),
            ),
          ),
        ]),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('পরীক্ষার সাজেশন')),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: FirebaseFirestore.instance
            .collection('exam_suggestions')
            .where('group', whereIn: [_group, 'all']).snapshots(),
        builder: (context, snap) {
          final notes = (snap.data?.docs ?? [])
              .map((d) => <String, dynamic>{...d.data(), '_id': d.id})
              .toList()
            ..sort((a, b) {
              final ta = a['createdAt'] is Timestamp ? (a['createdAt'] as Timestamp).millisecondsSinceEpoch : 1 << 50;
              final tb = b['createdAt'] is Timestamp ? (b['createdAt'] as Timestamp).millisecondsSinceEpoch : 1 << 50;
              return tb.compareTo(ta);
            });
          final shown = notes.take(_shown).toList();
          return ListView(
            padding: const EdgeInsets.only(bottom: 40),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 0),
                child: DropdownButtonFormField<String>(
                  initialValue: _group,
                  decoration: const InputDecoration(
                      isDense: true, border: OutlineInputBorder(), prefixIcon: Icon(Icons.school_outlined)),
                  items: [
                    for (final e in kGroups.entries) DropdownMenuItem(value: e.key, child: Text(e.value)),
                  ],
                  onChanged: (v) => setState(() {
                    _group = v ?? _group;
                    _shown = 15;
                  }),
                ),
              ),
              _composer(cs),
              if (snap.hasError)
                const Padding(padding: EdgeInsets.all(32), child: Center(child: Text('সাজেশন লোড করা যায়নি।')))
              else if (!snap.hasData)
                const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
              else if (notes.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(40),
                  child: Column(children: [
                    Icon(Icons.dynamic_feed_rounded, size: 56, color: cs.outline),
                    const SizedBox(height: 10),
                    Text('এখনো কোনো সাজেশন নেই। প্রথম সাজেশনটি আপনি পোস্ট করুন!',
                        textAlign: TextAlign.center, style: TextStyle(color: cs.outline, fontSize: 16)),
                  ]),
                )
              else ...[
                for (final n in shown) _card(cs, n),
                if (notes.length > shown.length)
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: OutlinedButton(
                      onPressed: () => setState(() => _shown += 15),
                      child: Text('আরও দেখুন (${notes.length - shown.length}টি বাকি)'),
                    ),
                  ),
              ],
            ],
          );
        },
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
        final ref = db.collection('exam_suggestions').doc();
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
        b.set(db.collection('exam_suggestion_images').doc(ref.id), {'data': _uri(p['full']!)});
        try {
          await b.commit().timeout(const Duration(seconds: 25));
        } on TimeoutException {
          queued = true; // saved on the phone, will upload when the connection is good
        }
      }
      Analytics.track('sug_post', {'pictures': _imgs.length});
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
          const Text('পরীক্ষার সাজেশন পোস্ট করুন',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
          const SizedBox(height: 4),
          Text('${kGroups[widget.group]} এর সবাই এই সাজেশন দেখতে ও ডাউনলোড করতে পারবে। শুধু ক্লাসের সাজেশন দিন।',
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

/// Bottom sheet to post a PDF. Big PDFs (up to 100 MB) go to the file host; only a link is saved in Firestore.
class _PdfPostSheet extends StatefulWidget {
  final String group;
  const _PdfPostSheet({required this.group});
  @override
  State<_PdfPostSheet> createState() => _PdfPostSheetState();
}

class _PdfPostSheetState extends State<_PdfPostSheet> {
  final _title = TextEditingController();
  DateTime _date = DateTime.now();
  File? _file;
  Uint8List? _bytes;
  int _size = 0;
  String _name = '';
  bool _busy = false;
  String _msg = '';
  double? _prog;

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    try {
      final dynamic r = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['pdf']);
      final List list = r == null ? [] : (r as List);
      if (list.isEmpty) return;
      final PlatformFile f = list.first as PlatformFile;
      if (!mounted) return;
      if (f.size > kMaxHostedBytes) {
        setState(() => _msg = 'PDF ফাইল ১০০ MB এর বেশি বড়।');
        return;
      }
      final String? path = f.path;
      Uint8List? bytes;
      if (path == null) bytes = await f.readAsBytes();
      if (!mounted) return;
      setState(() {
        _file = path == null ? null : File(path);
        _bytes = bytes;
        _size = f.size;
        _name = f.name;
        _msg = '';
      });
    } catch (_) {
      if (mounted) setState(() => _msg = 'PDF নেওয়া যায়নি।');
    }
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final d = await showDatePicker(context: context, initialDate: _date, firstDate: now.subtract(const Duration(days: 60)), lastDate: now.add(const Duration(days: 1)));
    if (d != null) setState(() => _date = d);
  }

  void _onProg(double p) {
    if (mounted) setState(() => _prog = p.clamp(0.0, 1.0).toDouble());
  }

  Future<void> _post() async {
    final u = FirebaseAuth.instance.currentUser;
    if (u == null || (_file == null && _bytes == null)) return;
    setState(() {
      _busy = true;
      _msg = 'আপলোড হচ্ছে...';
      _prog = null;
    });
    final db = FirebaseFirestore.instance;
    final myName = (await ProfileService.mine()).name;
    try {
      final String? url = _file != null ? await FileHost.uploadFile(_file!, name: _name, onProgress: _onProg) : await FileHost.uploadBytes(_bytes!, _name, onProgress: _onProg);
      Uint8List? inline;
      if (url == null) {
        // the host could not be reached: a small PDF can still be saved in Firestore
        if (_bytes != null && _bytes!.length <= 600 * 1024) {
          inline = _bytes;
        } else if (_file != null && _size <= 600 * 1024) {
          inline = await _file!.readAsBytes();
        }
        if (inline == null) {
          if (mounted) {
            setState(() {
              _busy = false;
              _msg = 'আপলোড হয়নি। ইন্টারনেট দেখে আবার চেষ্টা করুন।';
            });
          }
          return;
        }
      }
      final ref = db.collection('exam_suggestions').doc();
      final title = _title.text.trim();
      final b = db.batch();
      b.set(ref, {
        'group': widget.group,
        'date': ymd(_date),
        'title': title.isEmpty ? _name : title,
        'type': 'pdf',
        'fileName': _name,
        'fileSize': _size,
        'thumb': '', // the security rules require this field on every note
        if (url != null) 'url': url,
        'createdAt': FieldValue.serverTimestamp(),
        'uid': u.uid,
        'by': myName,
        'likes': 0,
        'views': 0,
      });
      if (inline != null) {
        b.set(db.collection('exam_suggestion_images').doc(ref.id), {'data': 'data:application/pdf;base64,${base64Encode(inline)}'});
      }
      await b.commit().timeout(const Duration(seconds: 30));
      Analytics.track('sug_post', {'pictures': 0, 'pdf': 1});
      if (mounted) Navigator.pop(context, 'ok');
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
    final has = _file != null || _bytes != null;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('PDF সাজেশন পোস্ট করুন', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
          const SizedBox(height: 4),
          Text('${kGroups[widget.group]} এর সবাই এই PDF দেখতে ও সেভ করতে পারবে। সর্বোচ্চ ১০০ MB।', style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13)),
          const SizedBox(height: 14),
          TextField(controller: _title, decoration: const InputDecoration(labelText: 'বিষয় / শিরোনাম', border: OutlineInputBorder())),
          const SizedBox(height: 10),
          OutlinedButton.icon(onPressed: _busy ? null : _pickDate, icon: const Icon(Icons.event), label: Text('তারিখ: ${dmy(ymd(_date))}')),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: _busy ? null : _pick,
            icon: const Icon(Icons.picture_as_pdf_outlined),
            label: Text(!has ? 'PDF ফাইল বাছাই করুন' : '$_name (${fileSizeText(_size)})'),
          ),
          if (_busy) Padding(padding: const EdgeInsets.only(top: 12), child: LinearProgressIndicator(value: _prog)),
          if (_msg.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_msg, style: TextStyle(color: _busy ? cs.primary : cs.error))),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _busy || !has ? null : _post,
              icon: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.cloud_upload_outlined),
              label: const Text('পোস্ট করুন'),
            ),
          ),
        ],
      ),
    );
  }
}

/// Full picture: pinch to zoom, save to gallery, report, and delete (own posts).
class SuggestionViewer extends StatefulWidget {
  final Map<String, dynamic> note;
  const SuggestionViewer({super.key, required this.note});
  @override
  State<SuggestionViewer> createState() => _SuggestionViewerState();
}

class _SuggestionViewerState extends State<SuggestionViewer> {
  late final String _id = '${widget.note['_id']}';
  late final Future<Uint8List?> _img = isHostedUrl('${widget.note['url'] ?? ''}')
      ? Future<Uint8List?>.value(Uint8List(0))
      : FirebaseFirestore.instance.collection('exam_suggestion_images').doc(_id).get().then((s) => _decode(s.data()?['data']));
  Uint8List? _bytes;
  bool? _liked;
  static int _count(dynamic v) => v is num ? v.toInt() : 0;
  late int _likes = _count(widget.note['likes']);
  late int _views = _count(widget.note['views']);

  @override
  void initState() {
    super.initState();
    Analytics.track('sug_view');
    recordNoteView(
      noteId: _id,
      title: '${widget.note['title'] ?? ''}',
      type: 'suggestion',
      group: '${widget.note['group'] ?? ''}',
    );
    _loadMeta();
  }

  DocumentReference<Map<String, dynamic>> get _noteRef =>
      FirebaseFirestore.instance.collection('exam_suggestions').doc(_id);

  /// Did I like this note? (1 read) and count my first view of it (2 writes, once per note).
  Future<void> _loadMeta() async {
    if (!Features.likes) return;
    final me = FirebaseAuth.instance.currentUser;
    if (me == null) return;
    try {
      final s = await _noteRef.collection('likes').doc(me.uid).get().timeout(const Duration(seconds: 8));
      _setLikedLocal(_id, s.exists);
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
      _setLikedLocal(_id, liking);
      Analytics.track(liking ? 'sug_like' : 'sug_unlike');
      final owner = '${widget.note['uid'] ?? ''}';
      if (owner.isNotEmpty && owner != me.uid) {
        final nid = 'like_${_id}_${me.uid}';
        if (liking) {
          notifyUser(
            toUid: owner,
            id: nid,
            type: 'like',
            text: '$name আপনার সাজেশনে লাইক দিয়েছেন',
            extra: {'sugId': _id, 'sugTitle': '${widget.note['title'] ?? ''}'},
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
    if (_isPdf) {
      await _openPdf(b);
      return;
    }
    try {
      // putImageBytes asks for storage permission by itself when the phone needs it
      await Gal.putImageBytes(b, album: 'RGC Routine');
      Analytics.track('sug_download');
      _say('গ্যালারিতে সেভ হয়েছে।');
    } catch (_) {
      _say('সেভ করা যায়নি। অনুমতি দিয়ে আবার চেষ্টা করুন।');
    }
  }

  bool get _isPdf => '${widget.note['type'] ?? ''}' == 'pdf';

  /// PDFs are opened through the phone's share sheet: pick "PDF viewer", "Drive" or "Files" to read or save it.
  Future<void> _openPdf(Uint8List b) async {
    try {
      final hosted = '${widget.note['url'] ?? ''}';
      if (isHostedUrl(hosted)) {
        _say('PDF নামানো হচ্ছে...');
        final f = await FileHost.download(hosted);
        if (f == null) {
          _say('PDF লোড করা যায়নি।');
          return;
        }
        Analytics.track('sug_download');
        await SharePlus.instance.share(ShareParams(files: [XFile(f.path, mimeType: 'application/pdf', name: '${widget.note['fileName'] ?? 'note.pdf'}')], subject: '${widget.note['title'] ?? 'PDF'}'));
        return;
      }
      final raw = '${widget.note['fileName'] ?? widget.note['title'] ?? 'note'}';
      final safe = raw.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
      final name = safe.toLowerCase().endsWith('.pdf') ? safe : '$safe.pdf';
      final f = File('${Directory.systemTemp.path}/$name');
      await f.writeAsBytes(b, flush: true);
      Analytics.track('sug_download');
      await SharePlus.instance.share(ShareParams(
        files: [XFile(f.path, mimeType: 'application/pdf')],
        subject: '${widget.note['title'] ?? 'PDF'}',
      ));
    } catch (_) {
      _say('PDF খোলা যায়নি।');
    }
  }

  Widget _pdfCard(Uint8List b) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.picture_as_pdf_rounded, color: Color(0xFFEF4444), size: 84),
            const SizedBox(height: 14),
            Text('${widget.note['fileName'] ?? widget.note['title'] ?? 'PDF'}',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Text(fileSizeText(((widget.note['fileSize'] as num?) ?? b.length).toInt()), style: const TextStyle(color: Colors.white70)),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: () => _openPdf(b),
              icon: const Icon(Icons.open_in_new),
              label: const Text('PDF খুলুন / সেভ করুন'),
            ),
          ]),
        ),
      );

  Future<void> _report() async {
    final u = FirebaseAuth.instance.currentUser;
    if (u == null || !await _confirm(context, 'এই সাজেশনটি রিপোর্ট করবেন?')) return;
    try {
      await FirebaseFirestore.instance
          .collection('note_reports')
          .doc('${_id}_${u.uid}')
          .set({'sugId': _id, 'userId': u.uid, 'time': FieldValue.serverTimestamp()}).timeout(
              const Duration(seconds: 10));
    } catch (_) {}
    Analytics.track('sug_report');
    _say('রিপোর্ট করা হয়েছে। ধন্যবাদ।');
  }

  Future<void> _delete() async {
    if (!await _confirm(context, 'সাজেশনটি মুছে ফেলবেন?')) return;
    final db = FirebaseFirestore.instance;
    final b = db.batch();
    b.delete(db.collection('exam_suggestions').doc(_id));
    b.delete(db.collection('exam_suggestion_images').doc(_id));
    try {
      await b.commit().timeout(const Duration(seconds: 15));
    } catch (_) {}
    Analytics.track('sug_delete');
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final title = '${widget.note['title'] ?? ''}'.trim();
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: Text(title.isEmpty ? 'পরীক্ষার সাজেশন' : title),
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
                child: _isPdf
                    ? _pdfCard(b)
                    : InteractiveViewer(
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
              TextButton.icon(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => SuggestionCommentsPage(noteId: _id, note: widget.note))),
                icon: const Icon(Icons.mode_comment_outlined, color: Colors.white70),
                label: const Text('কমেন্ট দেখুন ও লিখুন', style: TextStyle(color: Colors.white70)),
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

/// Comments on a note (picture or PDF). Loaded once (max 100) to save reads; the list refreshes after you post.
class SuggestionCommentsPage extends StatefulWidget {
  final String noteId;
  final Map<String, dynamic> note;
  const SuggestionCommentsPage({super.key, required this.noteId, required this.note});
  @override
  State<SuggestionCommentsPage> createState() => _SuggestionCommentsPageState();
}

class _SuggestionCommentsPageState extends State<SuggestionCommentsPage> {
  final _ctl = TextEditingController();
  List<QueryDocumentSnapshot<Map<String, dynamic>>> _docs = [];
  bool _loading = true, _failed = false, _sending = false;

  CollectionReference<Map<String, dynamic>> get _col =>
      FirebaseFirestore.instance.collection('exam_suggestions').doc(widget.noteId).collection('comments');
  String get _me => FirebaseAuth.instance.currentUser?.uid ?? '';

  @override
  void initState() {
    super.initState();
    Analytics.track('sug_open_comments');
    _load();
  }

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  void _say(String t) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));
  }

  Future<void> _load() async {
    try {
      final s = await _col.orderBy('time').limit(100).get().timeout(const Duration(seconds: 12));
      if (mounted) {
        setState(() {
          _docs = s.docs;
          _failed = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _send() async {
    final text = _ctl.text.trim();
    final u = FirebaseAuth.instance.currentUser;
    if (text.isEmpty || u == null || _sending) return;
    if (text.length > 300) {
      _say('কমেন্ট সর্বোচ্চ ৩০০ অক্ষর।');
      return;
    }
    setState(() => _sending = true);
    try {
      final name = (await ProfileService.mine()).name;
      final ref = _col.doc();
      final b = FirebaseFirestore.instance.batch();
      b.set(ref, {
        'uid': u.uid,
        'name': name,
        'text': text,
        'time': FieldValue.serverTimestamp(),
      });
      b.update(FirebaseFirestore.instance.collection('exam_suggestions').doc(widget.noteId),
          {'commentCount': FieldValue.increment(1)});
      await b.commit().timeout(const Duration(seconds: 12));
      _ctl.clear();
      Analytics.track('sug_comment');
      notifyUser(
        toUid: '${widget.note['uid'] ?? ''}',
        id: 'comment_${widget.noteId}_${ref.id}',
        type: 'comment',
        text: '$name আপনার সাজেশনে কমেন্ট করেছেন: ${text.length > 60 ? text.substring(0, 60) : text}',
        extra: {'sugId': widget.noteId, 'sugTitle': '${widget.note['title'] ?? ''}'},
      );
      await _load();
    } catch (_) {
      _say('কমেন্ট পাঠানো যায়নি। ইন্টারনেট দেখুন।');
    }
    if (mounted) setState(() => _sending = false);
  }

  Future<void> _delete(QueryDocumentSnapshot<Map<String, dynamic>> d) async {
    if (!await _confirm(context, 'কমেন্টটি মুছবেন?')) return;
    try {
      final b = FirebaseFirestore.instance.batch();
      b.delete(d.reference);
      b.update(FirebaseFirestore.instance.collection('exam_suggestions').doc(widget.noteId),
          {'commentCount': FieldValue.increment(-1)});
      await b.commit().timeout(const Duration(seconds: 10));
      await _load();
    } catch (_) {
      _say('মোছা যায়নি।');
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('কমেন্ট')),
      body: Column(children: [
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: _load,
                  child: _docs.isEmpty
                      ? ListView(children: [
                          const SizedBox(height: 120),
                          Icon(Icons.mode_comment_outlined, size: 56, color: cs.outline),
                          const SizedBox(height: 10),
                          Center(
                              child: Text(_failed ? 'লোড করা যায়নি। নিচে টেনে আবার চেষ্টা করুন।' : 'এখনো কোনো কমেন্ট নেই',
                                  style: TextStyle(color: cs.outline))),
                        ])
                      : ListView.builder(
                          padding: const EdgeInsets.all(10),
                          itemCount: _docs.length,
                          itemBuilder: (_, i) {
                            final d = _docs[i];
                            final m = d.data();
                            final mine = '${m['uid']}' == _me;
                            return Padding(
                              padding: const EdgeInsets.symmetric(vertical: 5),
                              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                UserAvatar(uid: '${m['uid'] ?? ''}', size: 34),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Container(
                                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                                    decoration: BoxDecoration(
                                      color: mine ? cs.primaryContainer : cs.surfaceContainerHigh,
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                      Row(children: [
                                        Expanded(
                                          child: Text('${m['name'] ?? ''}',
                                              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: cs.primary)),
                                        ),
                                        Text(timeAgoBn(m['time']), style: TextStyle(fontSize: 10, color: cs.outline)),
                                      ]),
                                      const SizedBox(height: 2),
                                      Text('${m['text'] ?? ''}', style: const TextStyle(fontSize: 14)),
                                    ]),
                                  ),
                                ),
                                if (mine)
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    icon: Icon(Icons.delete_outline, size: 18, color: cs.error),
                                    onPressed: () => _delete(d),
                                  ),
                              ]),
                            );
                          },
                        ),
                ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 6, 8),
            child: Row(children: [
              Expanded(
                child: TextField(
                  controller: _ctl,
                  minLines: 1,
                  maxLines: 3,
                  maxLength: 300,
                  decoration: InputDecoration(
                    counterText: '',
                    hintText: 'কমেন্ট লিখুন...',
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(24)),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              IconButton.filled(
                onPressed: _sending ? null : _send,
                icon: _sending
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.send_rounded),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}
