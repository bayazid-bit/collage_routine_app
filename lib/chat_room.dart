import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:file_picker/file_picker.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:record/record.dart';
import 'package:video_compress/video_compress.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'analytics.dart';
import 'chat.dart';
import 'notifications.dart';
import 'file_host.dart';
import 'profiles.dart';
import 'story_kit.dart';

String _dataUri(Uint8List b, String mime) => 'data:$mime;base64,${base64Encode(b)}';

Uint8List? _bytes(dynamic v) {
  try {
    final s = '$v';
    final i = s.indexOf(',');
    return base64Decode(i >= 0 ? s.substring(i + 1) : s);
  } catch (_) {
    return null;
  }
}

/// Drag a message to the right to reply, like WhatsApp.
class _SwipeReply extends StatefulWidget {
  final Widget child;
  final VoidCallback onReply;
  const _SwipeReply({required this.child, required this.onReply});
  @override
  State<_SwipeReply> createState() => _SwipeReplyState();
}

class _SwipeReplyState extends State<_SwipeReply> {
  double _dx = 0;
  bool _fired = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragUpdate: (d) {
        setState(() => _dx = (_dx + d.delta.dx).clamp(0.0, 64.0).toDouble());
        if (_dx > 48 && !_fired) {
          _fired = true;
          HapticFeedback.selectionClick();
        }
      },
      onHorizontalDragEnd: (_) {
        if (_fired) widget.onReply();
        setState(() {
          _dx = 0;
          _fired = false;
        });
      },
      onHorizontalDragCancel: () => setState(() {
        _dx = 0;
        _fired = false;
      }),
      child: Stack(alignment: Alignment.centerLeft, children: [
        Opacity(opacity: (_dx / 48).clamp(0.0, 1.0).toDouble(), child: Padding(padding: const EdgeInsets.only(left: 6), child: Icon(Icons.reply, color: Theme.of(context).colorScheme.primary))),
        Transform.translate(offset: Offset(_dx, 0), child: widget.child),
      ]),
    );
  }
}

class ChatPage extends StatefulWidget {
  final String chatId;
  const ChatPage({super.key, required this.chatId});
  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> with WidgetsBindingObserver {
  Map<String, dynamic>? _chat;
  final Map<String, Profile> _members = {};
  final _ctl = TextEditingController();
  final _scroll = ScrollController();
  final Map<String, String> _picked = {};
  List<Profile> _suggest = [];
  StreamSubscription? _chatSub, _msgSub;
  List<QueryDocumentSnapshot<Map<String, dynamic>>> _docs = [];
  int _limit = 40;
  int _lastSend = 0;
  Map<String, dynamic>? _replyTo;
  String? _replyId;
  bool _showDown = false, _hasText = false, _uploading = false;
  double? _uploadProgress;
  int _progAt = 0;
  Set<String> _hidden = {};
  int _clearedAt = 0;
  int _lastReadWrite = 0;
  int _typingSentAt = 0;
  Timer? _typingTimer, _beatTimer, _pollTimer;
  int? _peerLastSeen;
  String? _peerPv, _peerGroup;
  // voice recording
  AudioRecorder? _rec;
  bool _recording = false;
  int _recSec = 0;
  Timer? _recTimer;
  String? _recPath;
  double _slide = 0;

  String get _me => ChatService.me ?? '';
  DocumentReference<Map<String, dynamic>> get _ref => ChatService.chats.doc(widget.chatId);
  bool get _isGroup => _chat?['type'] == 'group';
  List<String> get _memberIds => ((_chat?['members'] as List?) ?? const []).map((e) => '$e').toList();
  List<String> get _admins => ((_chat?['admins'] as List?) ?? const []).map((e) => '$e').toList();
  List<String> get _blockedBy => ((_chat?['blockedBy'] as List?) ?? const []).map((e) => '$e').toList();
  String get _peerId => _memberIds.firstWhere((e) => e != _me, orElse: () => '');
  bool get _isAdmin => _chat?['createdBy'] == _me || _admins.contains(_me);
  bool get _blocked => !_isGroup && _blockedBy.isNotEmpty;
  bool get _canSend => _chat != null && !_blocked && !(_isGroup && _chat?['onlyAdminsSend'] == true && !_isAdmin);

  String get _title {
    final c = _chat;
    if (c == null) return 'চ্যাট';
    if (_isGroup) return '${c['name'] ?? 'গ্রুপ'}';
    return _members[_peerId]?.name ?? '${(c['names'] as Map?)?[_peerId] ?? 'চ্যাট'}';
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ChatPrefs.load();
    ChatPrivacy.load();
    ChatPrefs.wallpaper.addListener(_prefChanged);
    ChatPrefs.fontScale.addListener(_prefChanged);
    _loadLocal();
    _listenChat();
    _listenMsgs();
    _scroll.addListener(() {
      final far = _scroll.hasClients && _scroll.offset > 420;
      if (far != _showDown) setState(() => _showDown = far);
    });
    _beat();
    _beatTimer = Timer.periodic(const Duration(seconds: 60), (_) => _beat());
    _pollTimer = Timer.periodic(const Duration(seconds: 30), (_) => _pollPeer());
  }

  void _progress(double p) {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _progAt < 200 && p < 1) return;
    _progAt = now;
    if (mounted) setState(() => _uploadProgress = p.clamp(0.0, 1.0).toDouble());
  }

  void _prefChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.paused) _clearTyping();
    if (s == AppLifecycleState.resumed) _maybeMarkRead();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    ChatPrefs.wallpaper.removeListener(_prefChanged);
    ChatPrefs.fontScale.removeListener(_prefChanged);
    _clearTyping();
    _chatSub?.cancel();
    _msgSub?.cancel();
    _typingTimer?.cancel();
    _beatTimer?.cancel();
    _pollTimer?.cancel();
    _recTimer?.cancel();
    _rec?.dispose();
    _ctl.dispose();
    _scroll.dispose();
    VoicePlayer.stop();
    ChatService.markRead(widget.chatId);
    super.dispose();
  }

  Future<void> _loadLocal() async {
    final p = await SharedPreferences.getInstance();
    _hidden = (p.getStringList('hidden_${widget.chatId}') ?? []).toSet();
    _clearedAt = p.getInt('clear_${widget.chatId}') ?? 0;
    if (mounted) setState(() {});
  }

  void _beat() {
    if (ChatPrivacy.lastSeen == 'none' || _me.isEmpty) return;
    FirebaseFirestore.instance.collection('profiles').doc(_me).set({'lastSeen': FieldValue.serverTimestamp()}, SetOptions(merge: true)).then((_) {}, onError: (_) {});
  }

  Future<void> _pollPeer() async {
    if (_isGroup || _peerId.isEmpty) return;
    try {
      final d = await FirebaseFirestore.instance.collection('profiles').doc(_peerId).get().timeout(const Duration(seconds: 8));
      final m = d.data() ?? {};
      final ls = m['lastSeen'];
      if (mounted) {
        setState(() {
          _peerLastSeen = ls is Timestamp ? ls.millisecondsSinceEpoch : null;
          _peerPv = m['pvLastSeen'] as String?;
          _peerGroup = m['group'] as String?;
        });
      }
    } catch (_) {}
  }

  void _listenChat() {
    _chatSub = _ref.snapshots().listen((s) {
      final d = s.data();
      if (d == null || !mounted) return;
      final first = _chat == null;
      setState(() => _chat = d);
      for (final uid in ((d['members'] as List?) ?? const []).map((e) => '$e')) {
        if (_members.containsKey(uid)) continue;
        ProfileService.get(uid).then((p) {
          if (mounted) setState(() => _members[uid] = p);
        });
      }
      if (first) _pollPeer();
      _maybeMarkRead();
    }, onError: (_) {});
  }

  void _listenMsgs() {
    _msgSub?.cancel();
    _msgSub = _ref.collection('messages').orderBy('time', descending: true).limit(_limit).snapshots().listen((s) {
      if (mounted) setState(() => _docs = s.docs);
      _maybeMarkRead();
    }, onError: (_) {});
  }

  void _maybeMarkRead() {
    ChatService.markRead(widget.chatId);
    if (!ChatPrivacy.readReceipts || _docs.isEmpty) return;
    final newest = _docs.first.data();
    if ('${newest['from']}' == _me) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastReadWrite < 4000) return;
    _lastReadWrite = now;
    _ref.update({'reads.$_me': FieldValue.serverTimestamp()}).then((_) {}, onError: (_) {});
  }

  // ───────────────────────────────────────────── typing & mentions

  void _onChanged(String v) {
    final has = v.trim().isNotEmpty;
    if (has != _hasText) setState(() => _hasText = has);
    _mentionSuggest(v);
    if (ChatPrivacy.typing && has && _canSend) {
      final now = DateTime.now().millisecondsSinceEpoch;
      if (now - _typingSentAt > 3000) {
        _typingSentAt = now;
        _ref.update({'typing.$_me': now}).then((_) {}, onError: (_) {});
      }
      _typingTimer?.cancel();
      _typingTimer = Timer(const Duration(seconds: 4), _clearTyping);
    }
  }

  void _clearTyping() {
    if (_typingSentAt != 0) {
      _typingSentAt = 0;
      _ref.update({'typing.$_me': 0}).then((_) {}, onError: (_) {});
    }
  }

  void _mentionSuggest(String _) {
    final sel = _ctl.selection;
    final text = _ctl.text;
    final cursor = sel.isValid ? sel.baseOffset.clamp(0, text.length).toInt() : text.length;
    final m = RegExp(r'@([^\s@]*)$').firstMatch(text.substring(0, cursor));
    if (m == null || !_isGroup) {
      if (_suggest.isNotEmpty) setState(() => _suggest = []);
      return;
    }
    final q = m.group(1)!.toLowerCase();
    setState(() => _suggest = _members.values.where((p) => p.uid != _me && p.name.toLowerCase().contains(q)).take(5).toList());
  }

  void _pickMention(Profile p) {
    final text = _ctl.text;
    final sel = _ctl.selection;
    final cursor = sel.isValid ? sel.baseOffset.clamp(0, text.length).toInt() : text.length;
    final m = RegExp(r'@([^\s@]*)$').firstMatch(text.substring(0, cursor));
    if (m == null) return;
    final rep = '@${p.name} ';
    _picked[p.name] = p.uid;
    _ctl.value = TextEditingValue(text: text.substring(0, m.start) + rep + text.substring(cursor), selection: TextSelection.collapsed(offset: m.start + rep.length));
    setState(() => _suggest = []);
  }

  List<InlineSpan> _spans(String text, TextStyle base, Color mentionColor) {
    final names = <String>{..._members.values.map((p) => p.name)}.where((n) => n.isNotEmpty).toList()..sort((a, b) => b.length.compareTo(a.length));
    if (names.isEmpty) return [TextSpan(text: text, style: base)];
    final re = RegExp('@(${names.map(RegExp.escape).join('|')})');
    final out = <InlineSpan>[];
    var i = 0;
    for (final m in re.allMatches(text)) {
      if (m.start > i) out.add(TextSpan(text: text.substring(i, m.start), style: base));
      out.add(TextSpan(text: m.group(0), style: base.copyWith(color: mentionColor, fontWeight: FontWeight.w800)));
      i = m.end;
    }
    if (i < text.length) out.add(TextSpan(text: text.substring(i), style: base));
    return out;
  }

  // ───────────────────────────────────────────── sending

  Future<bool> _sendRaw({
    required String type,
    String text = '',
    String preview = '',
    Map<String, dynamic> extra = const {},
    List<String> mentions = const [],
    Uint8List? file,
    File? bigFile,
    Uint8List? fallback,
    String fileName = 'file',
    String mime = 'application/octet-stream',
  }) async {
    final myName = (await ProfileService.mine()).name;
    final db = FirebaseFirestore.instance;
    final msg = _ref.collection('messages').doc();
    String? url;
    Uint8List? inline; // used only if the file host cannot be reached
    if (bigFile != null || file != null) {
      if (mounted) setState(() => _uploadProgress = 0.01);
      url = bigFile != null
          ? await FileHost.uploadFile(bigFile, name: fileName, onProgress: _progress)
          : await FileHost.uploadBytes(file!, fileName, onProgress: _progress);
      if (mounted) setState(() => _uploadProgress = null);
      if (url == null) {
        inline = fallback ?? file;
        if (inline == null || inline.length > kFirestoreFallbackBytes) {
          if (mounted) chatSay(context, 'ফাইল আপলোড হয়নি। ইন্টারনেট দেখে আবার চেষ্টা করুন।');
          return false;
        }
      }
    }
    final rText = '${_replyTo?['text'] ?? ''}';
    final rType = '${_replyTo?['type'] ?? 'text'}';
    final rShort = rText.isNotEmpty ? (rText.length > 90 ? rText.substring(0, 90) : rText) : (rType == 'image' ? '📷 ছবি' : rType == 'video' ? '🎬 ভিডিও' : rType == 'voice' ? '🎤 ভয়েস মেসেজ' : rType == 'file' ? '📎 ফাইল' : '');
    final b = db.batch();
    b.set(msg, {
      'from': _me,
      'fromName': myName,
      'type': type,
      'text': text,
      'time': FieldValue.serverTimestamp(),
      if (mentions.isNotEmpty) 'mentions': mentions,
      if (_replyId != null) ...{'replyId': _replyId, 'replyFrom': '${_replyTo?['fromName'] ?? ''}', 'replyText': rShort},
      ...extra,
      if (url != null) 'url': url,
      'reactions': {},
    });
    if (inline != null) {
      b.set(_ref.collection('files').doc(msg.id), {'data': _dataUri(inline, mime), 'uid': _me});
    }
    final last = preview.isNotEmpty ? preview : (text.length > 80 ? text.substring(0, 80) : text);
    b.update(_ref, {'lastMessage': last, 'lastSender': _me, 'lastTime': FieldValue.serverTimestamp(), 'typing.$_me': 0});
    var ok = true;
    if (inline != null) {
      try {
        await b.commit().timeout(const Duration(seconds: 40));
      } on TimeoutException {
        // saved on the phone; it uploads when the connection is good
      } catch (_) {
        ok = false;
      }
    } else {
      b.commit().then((_) {}, onError: (_) {});
    }
    if (!ok) return false;
    setState(() {
      _replyTo = null;
      _replyId = null;
    });
    _typingSentAt = 0;
    Analytics.track('send_message', {'type': _isGroup ? 'group' : 'dm', 'kind': type});
    final body = preview.isNotEmpty ? preview : (text.length > 80 ? '${text.substring(0, 80)}…' : text);
    queuePush(
      toUids: _memberIds.where((u) => u != _me && !mentions.contains(u)).toList(),
      title: _isGroup ? _title : myName,
      body: _isGroup ? '$myName: $body' : body,
      type: 'message',
      extra: {'chatId': widget.chatId},
    );
    for (final uid in mentions) {
      notifyUser(
        toUid: uid,
        id: 'mention_${widget.chatId}_${msg.id}',
        type: 'mention',
        text: '$myName ${_isGroup ? '"$_title" গ্রুপে' : 'চ্যাটে'} আপনাকে মেনশন করেছেন: $body',
        extra: {'chatId': widget.chatId},
      );
    }
    return true;
  }

  Future<void> _sendText() async {
    final text = _ctl.text.trim();
    final now = DateTime.now().millisecondsSinceEpoch;
    if (text.isEmpty || now - _lastSend < 500 || !_canSend) return;
    if (text.length > kMaxMessageLength) {
      chatSay(context, 'মেসেজ সর্বোচ্চ $kMaxMessageLength অক্ষর।');
      return;
    }
    _lastSend = now;
    final mentions = _picked.entries.where((e) => text.contains('@${e.key}')).map((e) => e.value).toSet().where((u) => u != _me).toList();
    _ctl.clear();
    _picked.clear();
    setState(() {
      _hasText = false;
      _suggest = [];
    });
    _clearTyping();
    await _sendRaw(type: 'text', text: text, mentions: mentions);
    _toBottom();
  }

  void _toBottom() {
    if (_scroll.hasClients) _scroll.animateTo(0, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
  }

  Future<void> _sendImages(List<Uint8List> list) async {
    if (!_canSend) return;
    setState(() => _uploading = true);
    var failed = 0;
    for (final raw in list.take(5)) {
      try {
        final p = await compute(prepChatImageHD, raw);
        final caption = _ctl.text.trim();
        if (caption.isNotEmpty) {
          _ctl.clear();
          setState(() => _hasText = false);
        }
        final w = p['w']![0] + p['w']![1] * 256, h = p['h']![0] + p['h']![1] * 256;
        final ok = await _sendRaw(
          type: 'image',
          text: caption,
          preview: caption.isNotEmpty ? '📷 $caption' : '📷 ছবি',
          extra: {'thumb': _dataUri(p['thumb']!, 'image/jpeg'), 'w': w, 'h': h},
          file: p['hd'],
          fallback: p['small'],
          fileName: 'photo.jpg',
          mime: 'image/jpeg',
        );
        if (!ok) failed++;
      } catch (_) {
        failed++;
      }
    }
    if (mounted) setState(() => _uploading = false);
    if (failed > 0 && mounted) chatSay(context, '$failedটি ছবি পাঠানো যায়নি।');
    _toBottom();
  }

  Future<void> _pickGallery() async {
    try {
      final r = await ImagePicker().pickMultiImage(maxWidth: 2000, imageQuality: 90, limit: 5);
      if (r.isEmpty) return;
      _sendImages([for (final f in r) await f.readAsBytes()]);
    } catch (_) {
      if (mounted) chatSay(context, 'ছবি নেওয়া যায়নি।');
    }
  }

  Future<void> _pickCamera() async {
    try {
      final f = await ImagePicker().pickImage(source: ImageSource.camera, maxWidth: 2000, imageQuality: 90);
      if (f == null) return;
      _sendImages([await f.readAsBytes()]);
    } catch (_) {
      if (mounted) chatSay(context, 'ক্যামেরা খোলা যায়নি।');
    }
  }

  Future<void> _pickDocument() async {
    try {
      final dynamic r = await FilePicker.pickFiles(type: FileType.any);
      final List list = r == null ? [] : (r as List);
      if (list.isEmpty) return;
      final PlatformFile f = list.first as PlatformFile;
      if (f.size > kMaxHostedBytes) {
        if (mounted) chatSay(context, 'ফাইল ${fileSizeText(kMaxHostedBytes)} এর বেশি বড়।');
        return;
      }
      setState(() => _uploading = true);
      final String? path = f.path;
      if (path != null) {
        await _sendRaw(type: 'file', preview: '📎 ${f.name}', extra: {'fileName': f.name, 'size': f.size}, bigFile: File(path), fileName: f.name);
      } else {
        final Uint8List bytes = await f.readAsBytes();
        await _sendRaw(type: 'file', preview: '📎 ${f.name}', extra: {'fileName': f.name, 'size': bytes.length}, file: bytes, fileName: f.name);
      }
      if (mounted) setState(() => _uploading = false);
      _toBottom();
    } catch (_) {
      if (mounted) {
        setState(() => _uploading = false);
        chatSay(context, 'ফাইল পাঠানো যায়নি।');
      }
    }
  }

  Future<void> _pickVideo(ImageSource src) async {
    if (!_canSend) return;
    try {
      final x = await ImagePicker().pickVideo(source: src, maxDuration: const Duration(minutes: 10));
      if (x == null) return;
      var f = File(x.path);
      setState(() => _uploading = true);
      if (await f.length() > 60 * 1024 * 1024) {
        if (mounted) chatSay(context, 'ভিডিও ছোট করা হচ্ছে, একটু অপেক্ষা করুন...');
        final info = await VideoCompress.compressVideo(f.path, quality: VideoQuality.MediumQuality, includeAudio: true, deleteOrigin: false);
        final c = info?.file;
        if (c == null) throw Exception('compress');
        f = c;
      }
      final size = await f.length();
      if (size > kMaxHostedBytes) {
        if (mounted) {
          setState(() => _uploading = false);
          chatSay(context, 'ভিডিও অনেক বড় (সর্বোচ্চ ${fileSizeText(kMaxHostedBytes)})।');
        }
        return;
      }
      var thumb = '';
      try {
        final Uint8List? tb = await VideoCompress.getByteThumbnail(x.path, quality: 50);
        if (tb != null && tb.isNotEmpty) {
          final t = await compute(prepStoryThumb, tb);
          if (t.isNotEmpty) thumb = _dataUri(t, 'image/jpeg');
        }
      } catch (_) {}
      await _sendRaw(type: 'video', preview: '🎬 ভিডিও', extra: {'thumb': thumb, 'size': size}, bigFile: f, fileName: 'video.mp4');
      if (mounted) setState(() => _uploading = false);
      _toBottom();
    } catch (_) {
      if (mounted) {
        setState(() => _uploading = false);
        chatSay(context, 'ভিডিও পাঠানো যায়নি।');
      }
    }
  }

  void _attachMenu() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        Widget item(IconData i, Color c, String t, VoidCallback f) => InkWell(
              onTap: () {
                Navigator.pop(ctx);
                f();
              },
              borderRadius: BorderRadius.circular(16),
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  CircleAvatar(radius: 28, backgroundColor: c, child: Icon(i, color: Colors.white, size: 28)),
                  const SizedBox(height: 6),
                  Text(t, style: const TextStyle(fontSize: 12)),
                ]),
              ),
            );
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Wrap(alignment: WrapAlignment.spaceEvenly, spacing: 8, runSpacing: 6, children: [
                item(Icons.photo_library_rounded, const Color(0xFF7C4DFF), 'গ্যালারি', _pickGallery),
                item(Icons.photo_camera_rounded, const Color(0xFFE91E63), 'ক্যামেরা', _pickCamera),
                item(Icons.videocam_rounded, const Color(0xFFFF9800), 'ভিডিও', () => _pickVideo(ImageSource.gallery)),
                item(Icons.video_camera_back_rounded, const Color(0xFFF44336), 'ভিডিও তুলুন', () => _pickVideo(ImageSource.camera)),
                item(Icons.insert_drive_file_rounded, const Color(0xFF2196F3), 'ফাইল', _pickDocument),
              ]),
              const SizedBox(height: 6),
              Text('ফাইল ও ভিডিও সর্বোচ্চ ${fileSizeText(kMaxHostedBytes)}। লিংক পেলে যে কেউ ফাইল খুলতে পারে।', style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.outline)),
            ]),
          ),
        );
      },
    );
  }

  // ───────────────────────────────────────────── voice notes

  Future<void> _startRec() async {
    if (_recording || !_canSend) return;
    try {
      _rec ??= AudioRecorder();
      if (!await _rec!.hasPermission()) {
        if (mounted) chatSay(context, 'ভয়েস পাঠাতে মাইক্রোফোনের অনুমতি দিন।');
        return;
      }
      final path = '${Directory.systemTemp.path}/rec_${DateTime.now().millisecondsSinceEpoch}.m4a';
      await _rec!.start(const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 32000, sampleRate: 16000, numChannels: 1), path: path);
      _recPath = path;
      HapticFeedback.mediumImpact();
      setState(() {
        _recording = true;
        _recSec = 0;
        _slide = 0;
      });
      _recTimer = Timer.periodic(const Duration(seconds: 1), (t) {
        if (!mounted) return;
        setState(() => _recSec++);
        if (_recSec >= kMaxVoiceSeconds) _endRec(send: true);
      });
    } catch (_) {
      if (mounted) chatSay(context, 'রেকর্ড শুরু করা যায়নি।');
    }
  }

  Future<void> _endRec({required bool send}) async {
    if (!_recording) return;
    _recTimer?.cancel();
    final sec = _recSec;
    if (mounted) setState(() => _recording = false);
    String? path;
    try {
      path = await _rec?.stop();
    } catch (_) {}
    path ??= _recPath;
    if (path == null) return;
    final f = File(path);
    try {
      if (!send || sec < 1) return;
      final b = await f.readAsBytes();
      if (b.length > kMaxFileBytes) {
        if (mounted) chatSay(context, 'ভয়েসটি অনেক বড়। ছোট করে পাঠান।');
        return;
      }
      setState(() => _uploading = true);
      await _sendRaw(type: 'voice', preview: '🎤 ভয়েস মেসেজ', extra: {'dur': sec}, file: b, fileName: 'voice.m4a', mime: 'audio/mp4');
      if (mounted) setState(() => _uploading = false);
      _toBottom();
    } catch (_) {
      if (mounted) setState(() => _uploading = false);
    } finally {
      f.delete().then((_) {}, onError: (_) {});
    }
  }

  // ───────────────────────────────────────────── message actions

  Map<String, int> _reactionCounts(Map<String, dynamic> m) {
    final out = <String, int>{};
    final r = m['reactions'];
    if (r is Map) {
      for (final v in r.values) {
        out['$v'] = (out['$v'] ?? 0) + 1;
      }
    }
    return out;
  }

  Future<void> _react(QueryDocumentSnapshot<Map<String, dynamic>> d, String emoji) async {
    final r = d.data()['reactions'];
    final mineNow = r is Map ? r[_me] : null;
    final remove = mineNow == emoji;
    d.reference.update({'reactions.$_me': remove ? FieldValue.delete() : emoji}).then((_) {}, onError: (_) {});
    final author = '${d.data()['from'] ?? ''}';
    if (!remove && author.isNotEmpty && author != _me) {
      final myName = (await ProfileService.mine()).name;
      notifyUser(toUid: author, id: 'react_${widget.chatId}_${d.id}_$_me', type: 'reaction', text: '$myName আপনার মেসেজে $emoji রিঅ্যাক্ট করেছেন', extra: {'chatId': widget.chatId});
    }
  }

  Future<void> _editMessage(QueryDocumentSnapshot<Map<String, dynamic>> d) async {
    final c = TextEditingController(text: '${d.data()['text'] ?? ''}');
    final t = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('মেসেজ এডিট'),
        content: TextField(controller: c, autofocus: true, maxLines: 5, minLines: 1, maxLength: kMaxMessageLength, decoration: const InputDecoration(border: OutlineInputBorder())),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('বাতিল')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('সেভ')),
        ],
      ),
    );
    if (t == null || t.isEmpty || t == '${d.data()['text']}') return;
    d.reference.update({'text': t, 'edited': true}).then((_) {}, onError: (_) {
      if (mounted) chatSay(context, 'এডিট করা যায়নি।');
    });
  }

  Future<void> _deleteForMe(String id) async {
    _hidden.add(id);
    final p = await SharedPreferences.getInstance();
    await p.setStringList('hidden_${widget.chatId}', _hidden.toList());
    if (mounted) setState(() {});
  }

  void _deleteForAll(QueryDocumentSnapshot<Map<String, dynamic>> d) {
    final hosted = '${d.data()['url'] ?? ''}';
    if (hosted.isNotEmpty) FileHost.delete(hosted); // only works if a Catbox userhash is set
    d.reference.update({'deleted': true, 'text': '', 'thumb': FieldValue.delete()}).then((_) {}, onError: (_) {});
    _ref.collection('files').doc(d.id).delete().then((_) {}, onError: (_) {});
  }

  Future<void> _messageMenu(QueryDocumentSnapshot<Map<String, dynamic>> d) async {
    final m = d.data();
    final mine = m['from'] == _me;
    final type = '${m['type'] ?? 'text'}';
    final gone = m['deleted'] == true;
    final act = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (!gone)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                for (final e in kReactions)
                  GestureDetector(
                    onTap: () => Navigator.pop(ctx, 'r:$e'),
                    child: Padding(padding: const EdgeInsets.all(6), child: Text(e, style: const TextStyle(fontSize: 28))),
                  ),
              ]),
            ),
          if (!gone) const Divider(height: 1),
          if (!gone && _canSend) ListTile(leading: const Icon(Icons.reply), title: const Text('রিপ্লাই'), onTap: () => Navigator.pop(ctx, 'reply')),
          if (!gone && type == 'text') ListTile(leading: const Icon(Icons.copy), title: const Text('কপি'), onTap: () => Navigator.pop(ctx, 'copy')),
          if (mine && !gone && type == 'text') ListTile(leading: const Icon(Icons.edit_outlined), title: const Text('এডিট'), onTap: () => Navigator.pop(ctx, 'edit')),
          ListTile(leading: const Icon(Icons.delete_outline), title: const Text('আমার জন্য মুছুন'), onTap: () => Navigator.pop(ctx, 'me')),
          if (mine && !gone) ListTile(leading: const Icon(Icons.delete_forever_outlined), title: const Text('সবার জন্য মুছুন'), onTap: () => Navigator.pop(ctx, 'all')),
        ]),
      ),
    );
    if (act == null) return;
    if (act.startsWith('r:')) {
      _react(d, act.substring(2));
    } else if (act == 'reply') {
      setState(() {
        _replyTo = m;
        _replyId = d.id;
      });
    } else if (act == 'copy') {
      await Clipboard.setData(ClipboardData(text: '${m['text'] ?? ''}'));
      if (mounted) chatSay(context, 'কপি হয়েছে');
    } else if (act == 'edit') {
      _editMessage(d);
    } else if (act == 'me') {
      _deleteForMe(d.id);
    } else if (act == 'all') {
      _deleteForAll(d);
    }
  }

  Future<void> _block(bool on) async {
    final peer = _peerId;
    if (peer.isEmpty) return;
    if (on) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('$_title কে ব্লক করবেন?'),
          content: const Text('ব্লক করলে কেউ কাউকে মেসেজ পাঠাতে পারবে না। পরে চ্যাট সেটিংস থেকে আনব্লক করতে পারবেন।'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('না')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('ব্লক করুন')),
          ],
        ),
      );
      if (ok != true) return;
    }
    try {
      await FirebaseFirestore.instance.collection('users').doc(_me).set({'blocked': on ? FieldValue.arrayUnion([peer]) : FieldValue.arrayRemove([peer])}, SetOptions(merge: true));
      await _ref.update({'blockedBy': on ? FieldValue.arrayUnion([_me]) : FieldValue.arrayRemove([_me])});
    } catch (_) {
      if (mounted) chatSay(context, 'করা যায়নি। ইন্টারনেট দেখুন।');
    }
  }

  Future<void> _clearChat() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('চ্যাট মুছবেন?'),
        content: const Text('শুধু আপনার ফোন থেকে পুরনো মেসেজ লুকানো হবে। অন্যজন সব দেখতে পাবে।'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('না')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('মুছুন')),
        ],
      ),
    );
    if (ok != true) return;
    _clearedAt = DateTime.now().millisecondsSinceEpoch;
    final p = await SharedPreferences.getInstance();
    await p.setInt('clear_${widget.chatId}', _clearedAt);
    if (mounted) setState(() {});
  }

  // ───────────────────────────────────────────── drawing

  String _statusLine() {
    final c = _chat;
    if (c == null) return '';
    final now = DateTime.now().millisecondsSinceEpoch;
    final typing = c['typing'];
    final who = <String>[];
    if (typing is Map) {
      typing.forEach((k, v) {
        if ('$k' != _me && v is num && now - v.toInt() < 6000) who.add(_members['$k']?.name ?? '');
      });
    }
    if (who.isNotEmpty) return _isGroup ? '${who.where((e) => e.isNotEmpty).join(', ')} টাইপ করছে...' : 'টাইপ করছে...';
    if (_isGroup) return '${_memberIds.length} জন সদস্য';
    if (_blocked || ChatPrivacy.lastSeen == 'none' || !ChatPrivacy.allows(_peerPv, _peerGroup)) return '';
    final ls = _peerLastSeen;
    if (ls == null) return '';
    if (now - ls < 100000) return 'অনলাইন';
    final d = DateTime.fromMillisecondsSinceEpoch(ls);
    final today = DateTime(DateTime.now().year, DateTime.now().month, DateTime.now().day);
    final day = DateTime(d.year, d.month, d.day);
    final hm = '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    final diff = today.difference(day).inDays;
    if (diff == 0) return 'শেষ দেখা আজ $hm';
    if (diff == 1) return 'শেষ দেখা গতকাল $hm';
    return 'শেষ দেখা ${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}';
  }

  int _dayKey(dynamic t) {
    final d = t is Timestamp ? t.toDate() : DateTime.now();
    return d.year * 10000 + d.month * 100 + d.day;
  }

  String _dayLabel(dynamic t) {
    final d = t is Timestamp ? t.toDate() : DateTime.now();
    final n = DateTime.now();
    final diff = DateTime(n.year, n.month, n.day).difference(DateTime(d.year, d.month, d.day)).inDays;
    if (diff == 0) return 'আজ';
    if (diff == 1) return 'গতকাল';
    return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
  }

  Widget _tick(Map<String, dynamic> m, ColorScheme cs) {
    final t = m['time'];
    if (t is! Timestamp) return Icon(Icons.access_time, size: 13, color: cs.outline);
    if (_isGroup) return Icon(Icons.done, size: 15, color: cs.outline);
    final reads = _chat?['reads'];
    final peerRead = reads is Map && reads[_peerId] is Timestamp ? (reads[_peerId] as Timestamp).millisecondsSinceEpoch : 0;
    final seen = ChatPrivacy.readReceipts && peerRead >= t.millisecondsSinceEpoch;
    return Icon(seen ? Icons.done_all : Icons.done, size: 16, color: seen ? const Color(0xFF34B7F1) : cs.outline);
  }

  Widget _content(QueryDocumentSnapshot<Map<String, dynamic>> d, Map<String, dynamic> m, bool mine, ColorScheme cs, Color textColor, double font) {
    final type = '${m['type'] ?? 'text'}';
    if (m['deleted'] == true) {
      return Text('🚫 এই মেসেজটি মুছে ফেলা হয়েছে', style: TextStyle(fontStyle: FontStyle.italic, color: textColor.withValues(alpha: .6), fontSize: 14 * font));
    }
    final text = '${m['text'] ?? ''}';
    Widget textW() => RichText(text: TextSpan(children: _spans(text, TextStyle(color: textColor, fontSize: 15.5 * font, height: 1.3), cs.primary)));
    if (type == 'image') {
      final thumb = '${m['thumb'] ?? ''}';
      final tb = _bytes(thumb);
      final w = ((m['w'] as num?) ?? 4).toDouble(), h = ((m['h'] as num?) ?? 3).toDouble();
      final ratio = (w / (h == 0 ? 1 : h)).clamp(0.6, 1.8).toDouble();
      final tag = 'img_${d.id}';
      return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        GestureDetector(
          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChatImageViewer(chatId: widget.chatId, fileId: d.id, thumb: thumb, tag: tag, caption: text, url: '${m['url'] ?? ''}'))),
          child: Hero(
            tag: tag,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(13),
              child: SizedBox(width: 230, child: AspectRatio(aspectRatio: ratio, child: tb == null ? Container(color: cs.surfaceContainerHighest, child: const Icon(Icons.image)) : Image.memory(tb, fit: BoxFit.cover, gaplessPlayback: true))),
            ),
          ),
        ),
        if (text.isNotEmpty) Padding(padding: const EdgeInsets.fromLTRB(6, 6, 6, 0), child: textW()),
      ]);
    }
    if (type == 'file') {
      final name = '${m['fileName'] ?? 'ফাইল'}';
      return InkWell(
        onTap: () => openChatFile(context, widget.chatId, d.id, name, url: '${m['url'] ?? ''}'),
        borderRadius: BorderRadius.circular(10),
        child: SizedBox(
          width: 230,
          child: Row(children: [
            Container(padding: const EdgeInsets.all(10), decoration: BoxDecoration(color: fileColor(name).withValues(alpha: .15), borderRadius: BorderRadius.circular(10)), child: Icon(fileIcon(name), color: fileColor(name), size: 28)),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: textColor, fontWeight: FontWeight.w600, fontSize: 14 * font)),
                Text('${fileSizeText(((m['size'] as num?) ?? 0).toInt())} · খুলতে ট্যাপ করুন', style: TextStyle(color: textColor.withValues(alpha: .65), fontSize: 11)),
              ]),
            ),
          ]),
        ),
      );
    }
    if (type == 'video') {
      final tb = _bytes(m['thumb']);
      return GestureDetector(
        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChatVideoPage(url: '${m['url'] ?? ''}'))),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(13),
          child: SizedBox(
            width: 230,
            height: 150,
            child: Stack(fit: StackFit.expand, children: [
              tb == null ? Container(color: Colors.black87) : Image.memory(tb, fit: BoxFit.cover, gaplessPlayback: true),
              Center(child: Container(padding: const EdgeInsets.all(10), decoration: const BoxDecoration(color: Colors.black54, shape: BoxShape.circle), child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 36))),
              Positioned(
                left: 8,
                bottom: 6,
                child: Row(children: [
                  const Icon(Icons.videocam, color: Colors.white70, size: 14),
                  const SizedBox(width: 4),
                  Text(fileSizeText(((m['size'] as num?) ?? 0).toInt()), style: const TextStyle(color: Colors.white70, fontSize: 11)),
                ]),
              ),
            ]),
          ),
        ),
      );
    }
    if (type == 'voice') {
      return VoiceBubble(id: d.id, chatId: widget.chatId, seconds: ((m['dur'] as num?) ?? 1).toInt(), color: mine ? cs.primary : cs.secondary, url: '${m['url'] ?? ''}');
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      if (m['storyThumb'] != null) ...[
        Container(
          padding: const EdgeInsets.all(6),
          margin: const EdgeInsets.only(bottom: 6),
          decoration: BoxDecoration(color: textColor.withValues(alpha: .08), borderRadius: BorderRadius.circular(10)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (_bytes(m['storyThumb']) != null) ClipRRect(borderRadius: BorderRadius.circular(6), child: Image.memory(_bytes(m['storyThumb'])!, width: 34, height: 48, fit: BoxFit.cover)),
            const SizedBox(width: 8),
            Text('স্টোরির রিপ্লাই', style: TextStyle(fontSize: 12, color: textColor.withValues(alpha: .7))),
          ]),
        ),
      ],
      textW(),
    ]);
  }

  Widget _row(List<QueryDocumentSnapshot<Map<String, dynamic>>> docs, int i, ColorScheme cs) {
    final d = docs[i];
    final m = d.data();
    final mine = m['from'] == _me;
    final t = m['time'];
    final older = i + 1 < docs.length ? docs[i + 1].data() : null;
    final newer = i > 0 ? docs[i - 1].data() : null;
    final showDate = older == null || _dayKey(older['time']) != _dayKey(t);
    final lastOfRun = newer == null || newer['from'] != m['from'];
    final tm = t is Timestamp ? t.toDate() : DateTime.now();
    final hm = '${tm.hour.toString().padLeft(2, '0')}:${tm.minute.toString().padLeft(2, '0')}';
    final mentioned = (m['mentions'] as List?)?.contains(_me) ?? false;
    final bg = mine ? cs.primaryContainer : cs.surfaceContainerHigh;
    final fg = mine ? cs.onPrimaryContainer : cs.onSurface;
    final font = ChatPrefs.fontScale.value;
    final isMedia = ('${m['type']}' == 'image' || '${m['type']}' == 'video') && m['deleted'] != true;
    final counts = _reactionCounts(m);
    final width = MediaQuery.of(context).size.width;

    Widget bubble = Container(
      margin: const EdgeInsets.symmetric(vertical: 1.5),
      padding: isMedia ? const EdgeInsets.all(3) : const EdgeInsets.fromLTRB(11, 7, 11, 5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.only(
          topLeft: const Radius.circular(17),
          topRight: const Radius.circular(17),
          bottomLeft: Radius.circular(mine || !lastOfRun ? 17 : 4),
          bottomRight: Radius.circular(!mine || !lastOfRun ? 17 : 4),
        ),
        border: mentioned ? Border.all(color: cs.primary, width: 1.5) : null,
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .06), blurRadius: 2, offset: const Offset(0, 1))],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        if (!mine && _isGroup)
          Padding(padding: EdgeInsets.fromLTRB(isMedia ? 6 : 0, isMedia ? 3 : 0, 0, 2), child: Text('${m['fromName'] ?? ''}', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold, color: cs.primary))),
        if ('${m['replyId'] ?? ''}'.isNotEmpty)
          Container(
            margin: const EdgeInsets.only(bottom: 5),
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
            decoration: BoxDecoration(color: fg.withValues(alpha: .08), borderRadius: BorderRadius.circular(8), border: Border(left: BorderSide(color: cs.primary, width: 3))),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text('${m['replyFrom'] ?? ''}', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: cs.primary)),
              Text('${m['replyText'] ?? ''}', maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: fg.withValues(alpha: .75))),
            ]),
          ),
        _content(d, m, mine, cs, fg, font),
        if (counts.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Wrap(spacing: 4, runSpacing: 2, children: [
              for (final e in counts.entries)
                GestureDetector(
                  onTap: () => _react(d, e.key),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                    decoration: BoxDecoration(color: cs.surface, borderRadius: BorderRadius.circular(10), border: Border.all(color: ((m['reactions'] as Map?)?[_me] == e.key) ? cs.primary : cs.outlineVariant)),
                    child: Text(e.value > 1 ? '${e.key} ${e.value}' : e.key, style: const TextStyle(fontSize: 12)),
                  ),
                ),
            ]),
          ),
        Padding(
          padding: EdgeInsets.only(top: 2, right: isMedia ? 6 : 0, bottom: isMedia ? 2 : 0),
          child: Row(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.end, children: [
            if (m['edited'] == true) Text('সম্পাদিত  ', style: TextStyle(fontSize: 10, color: fg.withValues(alpha: .55))),
            Text(hm, style: TextStyle(fontSize: 10, color: fg.withValues(alpha: .6))),
            if (mine) ...[const SizedBox(width: 3), _tick(m, cs)],
          ]),
        ),
      ]),
    );

    Widget line = Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
      if (!mine && _isGroup) Padding(padding: const EdgeInsets.only(right: 6, bottom: 2), child: lastOfRun ? UserAvatar(uid: '${m['from']}', size: 28) : const SizedBox(width: 28)),
      Flexible(child: ConstrainedBox(constraints: BoxConstraints(maxWidth: width * 0.78), child: bubble)),
    ]);

    line = GestureDetector(
      onLongPress: () => _messageMenu(d),
      onDoubleTap: () => _react(d, '❤️'),
      child: _canSend
          ? _SwipeReply(
              onReply: () => setState(() {
                _replyTo = m;
                _replyId = d.id;
              }),
              child: line,
            )
          : line,
    );

    final fresh = t is! Timestamp || DateTime.now().difference(t.toDate()).inSeconds < 8;
    if (fresh) {
      line = TweenAnimationBuilder<double>(
        key: ValueKey('anim_${d.id}'),
        tween: Tween(begin: 0.0, end: 1.0),
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
        builder: (_, v, child) => Opacity(opacity: v, child: Transform.translate(offset: Offset(0, (1 - v) * 16), child: child)),
        child: line,
      );
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (showDate)
        Center(
          child: Container(
            margin: const EdgeInsets.symmetric(vertical: 10),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            decoration: BoxDecoration(color: cs.surface.withValues(alpha: .85), borderRadius: BorderRadius.circular(12)),
            child: Text(_dayLabel(t), style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant, fontWeight: FontWeight.w600)),
          ),
        ),
      Align(alignment: mine ? Alignment.centerRight : Alignment.centerLeft, child: line),
    ]);
  }

  Widget _composer(ColorScheme cs) {
    if (!_canSend) {
      final byMe = _blockedBy.contains(_me);
      final text = _blocked ? (byMe ? 'আপনি এই ব্যক্তিকে ব্লক করেছেন' : 'এখন মেসেজ পাঠানো যাবে না') : 'শুধু অ্যাডমিনরা এই গ্রুপে মেসেজ পাঠাতে পারে';
      return SafeArea(
        top: false,
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          color: cs.surfaceContainerHigh,
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Flexible(child: Text(text, style: TextStyle(color: cs.onSurfaceVariant))),
            if (_blocked && byMe) TextButton(onPressed: () => _block(false), child: const Text('আনব্লক')),
          ]),
        ),
      );
    }
    final mic = GestureDetector(
      key: const ValueKey('mic'),
      onLongPressStart: (_) => _startRec(),
      onLongPressMoveUpdate: (d) => setState(() => _slide = d.offsetFromOrigin.dx.clamp(-220.0, 0.0).toDouble()),
      onLongPressEnd: (_) {
        final cancel = _slide < -100;
        _endRec(send: !cancel);
      },
      onTap: () => chatSay(context, 'ভয়েস পাঠাতে মাইক ধরে রাখুন'),
      child: AnimatedScale(
        scale: _recording ? 1.5 : 1.0,
        duration: const Duration(milliseconds: 150),
        child: CircleAvatar(radius: 24, backgroundColor: _recording ? Colors.red : cs.primary, child: const Icon(Icons.mic, color: Colors.white)),
      ),
    );
    final send = GestureDetector(
      key: const ValueKey('send'),
      onTap: _sendText,
      child: CircleAvatar(radius: 24, backgroundColor: cs.primary, child: const Icon(Icons.send_rounded, color: Colors.white, size: 22)),
    );
    return Column(mainAxisSize: MainAxisSize.min, children: [
      if (_uploading || _uploadProgress != null) LinearProgressIndicator(minHeight: 3, value: _uploadProgress),
      if (_replyId != null)
        Container(
          color: cs.surfaceContainerHigh,
          padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
          child: Row(children: [
            Container(width: 3, height: 34, color: cs.primary),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${_replyTo?['fromName'] ?? ''} কে রিপ্লাই', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: cs.primary)),
                Text(('${_replyTo?['text'] ?? ''}').isEmpty ? '📎 মিডিয়া' : '${_replyTo?['text']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
              ]),
            ),
            IconButton(icon: const Icon(Icons.close, size: 18), onPressed: () => setState(() {
                  _replyTo = null;
                  _replyId = null;
                })),
          ]),
        ),
      if (_suggest.isNotEmpty)
        Container(
          color: cs.surfaceContainerHigh,
          child: Column(children: [for (final p in _suggest) ListTile(dense: true, leading: AvatarView(p, size: 30), title: Text(p.name), onTap: () => _pickMention(p))]),
        ),
      SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Expanded(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 180),
                child: _recording
                    ? Container(
                        key: const ValueKey('rec'),
                        height: 48,
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        decoration: BoxDecoration(color: cs.surfaceContainerHigh, borderRadius: BorderRadius.circular(26)),
                        child: Row(children: [
                          const _BlinkDot(),
                          const SizedBox(width: 10),
                          Text('${(_recSec ~/ 60).toString().padLeft(2, '0')}:${(_recSec % 60).toString().padLeft(2, '0')}', style: const TextStyle(fontWeight: FontWeight.w600)),
                          const Spacer(),
                          Opacity(opacity: (1 + _slide / 120).clamp(0.2, 1.0).toDouble(), child: Text(_slide < -100 ? 'ছেড়ে দিলে বাতিল' : '← স্লাইড করে বাতিল', style: TextStyle(color: _slide < -100 ? Colors.red : cs.onSurfaceVariant, fontSize: 13))),
                        ]),
                      )
                    : Container(
                        key: const ValueKey('field'),
                        decoration: BoxDecoration(color: cs.surfaceContainerHigh, borderRadius: BorderRadius.circular(26)),
                        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                          Expanded(
                            child: TextField(
                              controller: _ctl,
                              onChanged: _onChanged,
                              minLines: 1,
                              maxLines: 5,
                              maxLength: kMaxMessageLength,
                              textCapitalization: TextCapitalization.sentences,
                              decoration: InputDecoration(
                                counterText: '',
                                hintText: _isGroup ? 'মেসেজ লিখুন (@ দিয়ে মেনশন)' : 'মেসেজ লিখুন',
                                border: InputBorder.none,
                                contentPadding: const EdgeInsets.fromLTRB(18, 13, 4, 13),
                              ),
                            ),
                          ),
                          IconButton(onPressed: _attachMenu, icon: Icon(Icons.attach_file_rounded, color: cs.onSurfaceVariant)),
                          if (!_hasText) IconButton(onPressed: _pickCamera, icon: Icon(Icons.photo_camera_outlined, color: cs.onSurfaceVariant)),
                        ]),
                      ),
              ),
            ),
            const SizedBox(width: 6),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 180),
              transitionBuilder: (c, a) => ScaleTransition(scale: a, child: c),
              child: _hasText ? send : mic,
            ),
          ]),
        ),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final wallIdx = ChatPrefs.wallpaper.value;
    final wall = wallIdx >= 0 && wallIdx < kWallpapers.length ? kWallpapers[wallIdx] : null;
    final visible = _docs.where((d) {
      if (_hidden.contains(d.id)) return false;
      final t = d.data()['time'];
      return t is! Timestamp || t.millisecondsSinceEpoch > _clearedAt;
    }).toList();
    final status = _statusLine();
    final others = _memberIds.where((e) => e != _me).toList();
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: InkWell(
          onTap: _chat == null ? null : () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChatInfoPage(chatId: widget.chatId, chat: _chat!))),
          child: Row(children: [
            if (_isGroup) GroupAvatar(photo: _chat?['photo'] as String?, size: 38) else if (others.isNotEmpty) UserAvatar(uid: others.first, size: 38),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17)),
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 200),
                  child: status.isEmpty
                      ? const SizedBox(key: ValueKey('none'), height: 0)
                      : Row(key: ValueKey(status), children: [
                          if (status.contains('টাইপ')) ...[const TypingDots(color: Color(0xFF22C55E)), const SizedBox(width: 6)],
                          Flexible(child: Text(status, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, fontWeight: FontWeight.normal, color: status == 'অনলাইন' || status.contains('টাইপ') ? const Color(0xFF16A34A) : cs.onSurfaceVariant))),
                        ]),
                ),
              ]),
            ),
          ]),
        ),
        actions: [
          PopupMenuButton<String>(
            onSelected: (v) {
              if (v == 'info' && _chat != null) Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChatInfoPage(chatId: widget.chatId, chat: _chat!)));
              if (v == 'clear') _clearChat();
              if (v == 'block') _block(true);
              if (v == 'unblock') _block(false);
              if (v == 'settings') Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ChatSettingsPage()));
            },
            itemBuilder: (_) => [
              PopupMenuItem(value: 'info', child: Text(_isGroup ? 'গ্রুপের তথ্য' : 'প্রোফাইল')),
              const PopupMenuItem(value: 'clear', child: Text('চ্যাট মুছুন (আমার ফোনে)')),
              if (!_isGroup) PopupMenuItem(value: _blockedBy.contains(_me) ? 'unblock' : 'block', child: Text(_blockedBy.contains(_me) ? 'আনব্লক' : 'ব্লক')),
              const PopupMenuItem(value: 'settings', child: Text('চ্যাট সেটিংস')),
            ],
          ),
        ],
      ),
      body: Container(
        decoration: BoxDecoration(
          color: wall == null ? cs.surface : null,
          gradient: wall == null ? null : LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(wall[0]), Color(wall[1])]),
        ),
        child: Column(children: [
          Expanded(
            child: Stack(children: [
              visible.isEmpty
                  ? Center(child: Container(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10), decoration: BoxDecoration(color: cs.surface.withValues(alpha: .85), borderRadius: BorderRadius.circular(14)), child: Text(_canSend ? '👋 প্রথম মেসেজটি পাঠিয়ে শুরু করুন' : 'কোনো মেসেজ নেই', style: TextStyle(color: cs.onSurfaceVariant))))
                  : ListView.builder(
                      controller: _scroll,
                      reverse: true,
                      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                      itemCount: visible.length + (_docs.length >= _limit ? 1 : 0),
                      itemBuilder: (_, i) {
                        if (i == visible.length) {
                          return TextButton(
                            onPressed: () {
                              setState(() => _limit += 40);
                              _listenMsgs();
                            },
                            child: const Text('পুরনো মেসেজ দেখুন'),
                          );
                        }
                        return _row(visible, i, cs);
                      },
                    ),
              Positioned(
                right: 12,
                bottom: 12,
                child: AnimatedScale(
                  scale: _showDown ? 1 : 0,
                  duration: const Duration(milliseconds: 160),
                  child: FloatingActionButton.small(heroTag: 'chat_down_${widget.chatId}', onPressed: _toBottom, child: const Icon(Icons.keyboard_arrow_down_rounded)),
                ),
              ),
            ]),
          ),
          _composer(cs),
        ]),
      ),
    );
  }
}

class _BlinkDot extends StatefulWidget {
  const _BlinkDot();
  @override
  State<_BlinkDot> createState() => _BlinkDotState();
}

class _BlinkDotState extends State<_BlinkDot> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 700))..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(opacity: _c, child: const Icon(Icons.circle, color: Colors.red, size: 12));
}
