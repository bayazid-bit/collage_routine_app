import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'profiles.dart';

/// Chat wallpapers: two colours each (null = the plain theme colour).
const kWallpapers = <List<int>?>[
  null,
  [0xFFE7F5EC, 0xFFD2EAD9],
  [0xFFFFF4E0, 0xFFFFE5B4],
  [0xFFE6F0FF, 0xFFD0E2FF],
  [0xFFFCE8F3, 0xFFF8D2E6],
  [0xFFEDE7FF, 0xFFDAD0FF],
  [0xFF1E2B26, 0xFF121C18],
  [0xFF1C2433, 0xFF111724],
];

/// Local chat look: wallpaper and text size (saved on this phone only).
class ChatPrefs {
  static final ValueNotifier<int> wallpaper = ValueNotifier<int>(0);
  static final ValueNotifier<double> fontScale = ValueNotifier<double>(1.0);
  static bool _loaded = false;

  static Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    final p = await SharedPreferences.getInstance();
    wallpaper.value = p.getInt('chat_wall') ?? 0;
    fontScale.value = p.getDouble('chat_font') ?? 1.0;
  }

  static Future<void> setWallpaper(int i) async {
    wallpaper.value = i;
    (await SharedPreferences.getInstance()).setInt('chat_wall', i);
  }

  static Future<void> setFont(double v) async {
    fontScale.value = v;
    (await SharedPreferences.getInstance()).setDouble('chat_font', v);
  }
}

/// Privacy choices, saved in the public profile so other phones can respect them.
///   pvLastSeen / pvPhoto / pvGroups : all | class | none
///   pvRead / pvTyping               : true | false
/// Like WhatsApp: if you hide your last seen or read receipts you do not see other people's either.
class ChatPrivacy {
  static Map<String, dynamic> mine = {};
  static bool _loaded = false;

  static Future<Map<String, dynamic>> load({bool force = false}) async {
    final u = FirebaseAuth.instance.currentUser;
    if (u == null) return mine;
    if (_loaded && !force) return mine;
    try {
      final d = await FirebaseFirestore.instance.collection('profiles').doc(u.uid).get().timeout(const Duration(seconds: 8));
      final m = d.data() ?? {};
      mine = {
        'pvLastSeen': m['pvLastSeen'] ?? 'all',
        'pvPhoto': m['pvPhoto'] ?? 'all',
        'pvGroups': m['pvGroups'] ?? 'all',
        'pvRead': m['pvRead'] ?? true,
        'pvTyping': m['pvTyping'] ?? true,
      };
      _loaded = true;
    } catch (_) {}
    return mine;
  }

  static Future<void> save(Map<String, dynamic> data) async {
    final u = FirebaseAuth.instance.currentUser;
    if (u == null) return;
    mine = {...mine, ...data};
    await FirebaseFirestore.instance.collection('profiles').doc(u.uid).set(data, SetOptions(merge: true)).timeout(const Duration(seconds: 10));
  }

  static String get lastSeen => '${mine['pvLastSeen'] ?? 'all'}';
  static bool get readReceipts => mine['pvRead'] != false;
  static bool get typing => mine['pvTyping'] != false;

  /// May somebody with [theirGroup] see / do something I limited to [setting]?
  static bool allows(String? setting, String? theirGroup) {
    switch (setting ?? 'all') {
      case 'none':
        return false;
      case 'class':
        return theirGroup != null && theirGroup == ProfileService.myGroup;
      default:
        return true;
    }
  }
}

const _levels = {'all': 'সবাই', 'class': 'আমার ক্লাসের সবাই', 'none': 'কেউ না'};

class ChatSettingsPage extends StatefulWidget {
  const ChatSettingsPage({super.key});
  @override
  State<ChatSettingsPage> createState() => _ChatSettingsPageState();
}

class _ChatSettingsPageState extends State<ChatSettingsPage> {
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    ChatPrefs.load();
    ChatPrivacy.load(force: true).then((_) {
      if (mounted) setState(() => _ready = true);
    });
  }

  Future<void> _pick(String key, String title) async {
    final cur = '${ChatPrivacy.mine[key] ?? 'all'}';
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(title),
        children: [
          for (final e in _levels.entries)
            RadioListTile<String>(value: e.key, groupValue: cur, title: Text(e.value), onChanged: (x) => Navigator.pop(ctx, x)),
        ],
      ),
    );
    if (v == null) return;
    try {
      await ChatPrivacy.save({key: v});
      if (mounted) setState(() {});
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('সেভ করা যায়নি।')));
    }
  }

  Future<void> _toggle(String key, bool v) async {
    setState(() => ChatPrivacy.mine = {...ChatPrivacy.mine, key: v});
    try {
      await ChatPrivacy.save({key: v});
    } catch (_) {}
  }

  Widget _h(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 6),
        child: Text(t, style: TextStyle(fontWeight: FontWeight.bold, color: Theme.of(context).colorScheme.primary)),
      );

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    String lv(String k) => _levels['${ChatPrivacy.mine[k] ?? 'all'}'] ?? 'সবাই';
    return Scaffold(
      appBar: AppBar(title: const Text('চ্যাট সেটিংস')),
      body: !_ready
          ? const Center(child: CircularProgressIndicator())
          : ListView(children: [
              _h('প্রাইভেসি'),
              ListTile(leading: const Icon(Icons.access_time), title: const Text('শেষ দেখা ও অনলাইন'), subtitle: Text(lv('pvLastSeen')), onTap: () => _pick('pvLastSeen', 'কে আপনার শেষ দেখা দেখতে পারবে?')),
              ListTile(leading: const Icon(Icons.account_circle_outlined), title: const Text('প্রোফাইল ছবি'), subtitle: Text(lv('pvPhoto')), onTap: () => _pick('pvPhoto', 'কে আপনার প্রোফাইল ছবি দেখতে পারবে?')),
              ListTile(leading: const Icon(Icons.group_add_outlined), title: const Text('গ্রুপে যোগ করতে পারবে'), subtitle: Text(lv('pvGroups')), onTap: () => _pick('pvGroups', 'কে আপনাকে গ্রুপে যোগ করতে পারবে?')),
              SwitchListTile(
                secondary: const Icon(Icons.done_all),
                title: const Text('রিড রিসিপ্ট (নীল টিক)'),
                subtitle: const Text('বন্ধ করলে অন্যরা জানবে না আপনি পড়েছেন, আপনিও অন্যের টিক দেখবেন না'),
                value: ChatPrivacy.readReceipts,
                onChanged: (v) => _toggle('pvRead', v),
              ),
              SwitchListTile(
                secondary: const Icon(Icons.keyboard_outlined),
                title: const Text('টাইপিং ইন্ডিকেটর'),
                subtitle: const Text('"টাইপ করছে..." দেখানো'),
                value: ChatPrivacy.typing,
                onChanged: (v) => _toggle('pvTyping', v),
              ),
              ListTile(
                leading: const Icon(Icons.block),
                title: const Text('ব্লক করা ব্যক্তি'),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const BlockedPage())),
              ),
              _h('চ্যাট'),
              ValueListenableBuilder<int>(
                valueListenable: ChatPrefs.wallpaper,
                builder: (_, w, __) => Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('ওয়ালপেপার'),
                    const SizedBox(height: 8),
                    SizedBox(
                      height: 64,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: kWallpapers.length,
                        separatorBuilder: (_, __) => const SizedBox(width: 10),
                        itemBuilder: (_, i) {
                          final c = kWallpapers[i];
                          return GestureDetector(
                            onTap: () => ChatPrefs.setWallpaper(i),
                            child: Container(
                              width: 48,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(12),
                                color: c == null ? cs.surfaceContainerHigh : null,
                                gradient: c == null ? null : LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(c[0]), Color(c[1])]),
                                border: Border.all(color: w == i ? cs.primary : cs.outlineVariant, width: w == i ? 3 : 1),
                              ),
                              child: c == null ? const Icon(Icons.format_color_reset, size: 18) : null,
                            ),
                          );
                        },
                      ),
                    ),
                  ]),
                ),
              ),
              ValueListenableBuilder<double>(
                valueListenable: ChatPrefs.fontScale,
                builder: (_, f, __) => ListTile(
                  leading: const Icon(Icons.format_size),
                  title: const Text('লেখার আকার'),
                  subtitle: SegmentedButton<double>(
                    segments: const [
                      ButtonSegment(value: 0.9, label: Text('ছোট')),
                      ButtonSegment(value: 1.0, label: Text('মাঝারি')),
                      ButtonSegment(value: 1.2, label: Text('বড়')),
                    ],
                    selected: {f},
                    onSelectionChanged: (s) => ChatPrefs.setFont(s.first),
                  ),
                ),
              ),
              _h('নোটিফিকেশন'),
              ListTile(
                leading: const Icon(Icons.notifications_active_outlined),
                title: const Text('ফোনের নোটিফিকেশন সেটিংস'),
                subtitle: const Text('শব্দ, ভাইব্রেশন ও চালু/বন্ধ ফোনের সেটিংস থেকে ঠিক করুন'),
                onTap: () => Geolocator.openAppSettings(),
              ),
              const SizedBox(height: 30),
            ]),
    );
  }
}

/// People you blocked. Unblock them here.
class BlockedPage extends StatefulWidget {
  const BlockedPage({super.key});
  @override
  State<BlockedPage> createState() => _BlockedPageState();
}

class _BlockedPageState extends State<BlockedPage> {
  List<String> _ids = [];
  bool _loading = true;
  String get _me => FirebaseAuth.instance.currentUser?.uid ?? '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final d = await FirebaseFirestore.instance.collection('users').doc(_me).get().timeout(const Duration(seconds: 8));
      _ids = ((d.data()?['blocked'] as List?) ?? const []).map((e) => '$e').toList();
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _unblock(String uid) async {
    final ids = [_me, uid]..sort();
    final db = FirebaseFirestore.instance;
    try {
      await db.collection('users').doc(_me).set({'blocked': FieldValue.arrayRemove([uid])}, SetOptions(merge: true));
      await db.collection('chats').doc('dm_${ids[0]}_${ids[1]}').update({'blockedBy': FieldValue.arrayRemove([_me])}).catchError((_) {});
      if (mounted) setState(() => _ids.remove(uid));
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('আনব্লক করা যায়নি।')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('ব্লক করা ব্যক্তি')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _ids.isEmpty
              ? const Center(child: Text('কাউকে ব্লক করা নেই'))
              : ListView(children: [
                  for (final id in _ids)
                    ListTile(
                      leading: UserAvatar(uid: id, size: 40),
                      title: FutureBuilder<Profile>(future: ProfileService.get(id), builder: (_, s) => Text(s.data?.name ?? '...')),
                      trailing: TextButton(onPressed: () => _unblock(id), child: const Text('আনব্লক')),
                    ),
                ]),
    );
  }
}
