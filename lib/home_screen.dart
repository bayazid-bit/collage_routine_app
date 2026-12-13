import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'constants.dart';
import 'exam_page.dart';
import 'links.dart';
import 'info_pages.dart';
import 'notes_page.dart';
import 'suggestions_page.dart';
import 'services.dart';
import 'share_gate.dart';
import 'theme.dart';
import 'analytics.dart';
import 'chat.dart';
import 'features.dart';
import 'notifications.dart';
import 'profiles.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _key = GlobalKey<ScaffoldState>();
  String _group = '12-science';
  late String _day;
  Set<String> _dismissed = {};
  Timer? _timer;
  int _chatUnread = 0;

  /// Number of chats with new messages (reads one document per chat, once).
  Future<void> _loadChatBadge() async {
    if (!Features.chat) return;
    final n = await ChatService.unreadCount();
    if (mounted) setState(() => _chatUnread = n);
  }

  @override
  void initState() {
    super.initState();
    Analytics.track('view_home');
    PendingOpen.homeReady = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => PendingOpen.run());
    Features.load().then((_) {
      if (mounted) setState(() {});
    });
    ProfileService.ensureMine().then((_) {
      if (mounted) setState(() {});
    });
    _loadChatBadge();
    final t = kWeekdays[DateTime.now().weekday];
    _day = kDays.contains(t) ? t : kDays.first;
    Dismissed.load().then((s) {
      if (mounted) setState(() => _dismissed = s);
    });
    SharedPreferences.getInstance().then((p) {
      final g = p.getString('group');
      if (g != null && kGroups.containsKey(g) && mounted) setState(() => _group = g);
    });
    // The class saved in the user's account wins (restores it after re-login / new phone).
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid != null) {
      FirebaseFirestore.instance.collection('users').doc(uid).get().then((s) {
        final g = s.data()?['group'];
        if (g is String && kGroups.containsKey(g) && mounted && g != _group) {
          setState(() => _group = g);
          SharedPreferences.getInstance().then((p) => p.setString('group', g));
        }
      }).catchError((_) {});
    }
    _timer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    PendingOpen.homeReady = false;
    _timer?.cancel();
    super.dispose();
  }

  void _openForm({Map<String, dynamic>? existing}) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
        child: _ClassForm(initialDay: _day, existing: existing),
      ),
    );
  }

  Future<void> _pickGroup() async {
    final g = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (_) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final e in kGroups.entries)
              ListTile(
                title: Text(e.value),
                trailing: e.key == _group ? const Icon(Icons.check_circle) : null,
                onTap: () => Navigator.pop(context, e.key),
              ),
          ],
        ),
      ),
    );
    if (g != null) {
      setState(() => _group = g);
      Analytics.track('change_group', {'group': g});
      ProfileService.setGroup(g);
      (await SharedPreferences.getInstance()).setString('group', g);
      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (uid != null) {
        // Not awaited: works offline too.
        FirebaseFirestore.instance
            .collection('users')
            .doc(uid)
            .set({'group': g}, SetOptions(merge: true));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: _key,
      endDrawer: _AppDrawer(),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _openForm(),
        icon: const Icon(Icons.add),
        label: const Text('ক্লাস যোগ করুন'),
      ),
      body: Column(
        children: [
          _header(context),
          Expanded(child: _body()),
        ],
      ),
    );
  }

  Widget _header(BuildContext context) {
    final ac = AppColors.of(context);
    final today = kWeekdays[DateTime.now().weekday];
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: ac.header,
        ),
        borderRadius: const BorderRadius.vertical(bottom: Radius.circular(32)),
        boxShadow: [
          if (ac.glow != Colors.transparent)
            BoxShadow(color: ac.glow.withValues(alpha: .3), blurRadius: 26, spreadRadius: -8),
        ],
      ),
      padding: EdgeInsets.fromLTRB(20, MediaQuery.of(context).padding.top + 8, 12, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(ac.deco.isEmpty ? kCollege : '${ac.deco} $kCollege',
                    style: const TextStyle(
                        color: Colors.white70, fontSize: 14, fontWeight: FontWeight.w600)),
              ),
              const NotificationBell(),
              PopupMenuButton<AppThemeMode>(
                tooltip: 'Theme',
                icon: const Icon(Icons.palette_outlined, color: Colors.white),
                onSelected: ThemeController.set,
                itemBuilder: (_) => [
                  for (final e in const {
                    AppThemeMode.day: '☀️  Day',
                    AppThemeMode.dark: '🌙  Dark',
                    AppThemeMode.pink: '🌸  Pink',
                    AppThemeMode.hacker: '💻  Hacker',
                  }.entries)
                    CheckedPopupMenuItem(
                      value: e.key,
                      checked: ThemeController.mode.value == e.key,
                      child: Text(e.value),
                    ),
                ],
              ),
              IconButton(
                icon: const Icon(Icons.more_vert, color: Colors.white),
                onPressed: () {
                  Analytics.track('open_menu');
                  _key.currentState?.openEndDrawer();
                },
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text('${kGroups[_group]} — ${kDayBn[_day]}',
              style: const TextStyle(
                  color: Colors.white, fontSize: 24, fontWeight: FontWeight.w800)),
          const SizedBox(height: 2),
          Text(_day == today ? 'আজকের ক্লাস রুটিন' : 'ক্লাস রুটিন',
              style: const TextStyle(color: Colors.white70)),
          const SizedBox(height: 14),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: GestureDetector(
              onTap: _pickGroup,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: .16),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: Colors.white24),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.school_outlined, color: Colors.white),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(kGroups[_group]!,
                          style: const TextStyle(color: Colors.white, fontSize: 16)),
                    ),
                    const Icon(Icons.expand_more, color: Colors.white),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(children: [for (final d in kDays) _dayChip(d, today)]),
        ],
      ),
    );
  }

  Widget _dayChip(String d, String today) {
    final sel = d == _day;
    final indigo = AppColors.of(context).chipText;
    return Expanded(
      child: GestureDetector(
        onTap: () {
          setState(() => _day = d);
          Analytics.track('change_day', {'day': d});
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          margin: const EdgeInsets.only(right: 8),
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: sel ? AppColors.of(context).chipBg : Colors.white.withValues(alpha: .14),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            children: [
              Text(kDayShortBn[d]!,
                  style: TextStyle(
                      color: sel ? indigo : Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 13)),
              const SizedBox(height: 4),
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: d == today ? (sel ? indigo : Colors.white) : Colors.transparent,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _body() {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance
          .collection('routine')
          .where('group', isEqualTo: _group)
          .where('day', isEqualTo: _day)
          .snapshots(),
      builder: (context, snap) {
        return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          // The user's own private classes (never touched by admin updates)
          stream: uid == null
              ? null
              : FirebaseFirestore.instance
                  .collection('users')
                  .doc(uid)
                  .collection('my_classes')
                  .where('day', isEqualTo: _day)
                  .snapshots(),
          builder: (context, mine) {
            final items = <Map<String, dynamic>>[
              ...?snap.data?.docs.map((d) => d.data()),
              ...?mine.data?.docs.map(
                  (d) => <String, dynamic>{...d.data(), '_mine': true, '_id': d.id}),
            ]..sort((a, b) => classMin(a['start']).compareTo(classMin(b['start'])));

            final now = DateTime.now();
            final nowMin = now.hour * 60 + now.minute;
            final isToday = _day == kWeekdays[now.weekday];
            int nowIdx = -1, nextIdx = -1;
            if (isToday) {
              for (var i = 0; i < items.length; i++) {
                try {
                  final s = classMin(items[i]['start']), e = classMin(items[i]['end']);
                  if (nowIdx < 0 && nowMin >= s && nowMin < e) nowIdx = i;
                  if (nextIdx < 0 && s > nowMin) nextIdx = i;
                } catch (_) {}
              }
            }

            final cs = Theme.of(context).colorScheme;
            Widget state;
            if (snap.hasError && items.isEmpty) {
              state = const Padding(
                  padding: EdgeInsets.all(40),
                  child: Center(child: Text('রুটিন লোড করা যায়নি।')));
            } else if (!snap.hasData && items.isEmpty) {
              state = const Padding(
                  padding: EdgeInsets.all(40),
                  child: Center(child: CircularProgressIndicator()));
            } else if (items.isEmpty) {
              state = Padding(
                padding: const EdgeInsets.all(40),
                child: Column(children: [
                  Icon(Icons.event_available_rounded, size: 56, color: cs.outline),
                  const SizedBox(height: 10),
                  Text('এই দিনে কোনো ক্লাস নেই',
                      style: TextStyle(color: cs.outline, fontSize: 16)),
                ]),
              );
            } else {
              state = Column(children: [
                for (var i = 0; i < items.length; i++)
                  _ClassCard(
                    d: items[i],
                    isNow: i == nowIdx,
                    isNext: nowIdx < 0 && i == nextIdx,
                    onTap: items[i]['_mine'] == true
                        ? () => _openForm(existing: items[i])
                        : null,
                  ),
              ]);
            }

            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
              children: [ExamBanner(group: _group), _quickActions(), _notices(), state],
            );
          },
        );
      },
    );
  }

  Widget _quickActions() {
    Widget tile(IconData icon, String label, String sub, List<Color> colors, VoidCallback onTap, {int badge = 0}) => InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(18),
          child: Ink(
            decoration: BoxDecoration(
              gradient: LinearGradient(colors: colors, begin: Alignment.topLeft, end: Alignment.bottomRight),
              borderRadius: BorderRadius.circular(18),
              boxShadow: [BoxShadow(color: colors.last.withValues(alpha: .28), blurRadius: 10, offset: const Offset(0, 4))],
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(children: [
                Badge(isLabelVisible: badge > 0, label: Text('$badge'), child: Icon(icon, color: Colors.white, size: 30)),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15)),
                    Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 11)),
                  ]),
                ),
              ]),
            ),
          ),
        );
    final tiles = <Widget>[
      tile(Icons.photo_library_rounded, 'ক্লাস নোট', 'ফিড, লাইক, কমেন্ট', const [Color(0xFF6366F1), Color(0xFF8B5CF6)], () {
        Analytics.track('tap_class_notes');
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => NotesPage(group: _group)));
      }),
      tile(Icons.lightbulb_rounded, 'পরীক্ষার সাজেশন', 'সাজেশন দিন ও নিন', const [Color(0xFFF59E0B), Color(0xFFEF4444)], () {
        Analytics.track('tap_suggestions');
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => SuggestionsPage(group: _group)));
      }),
      tile(Icons.event_note_rounded, 'পরীক্ষার রুটিন', 'তারিখ ও সময়', const [Color(0xFF0EA5E9), Color(0xFF2563EB)], () {
        Analytics.track('view_exams');
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => ExamsPage(group: _group)));
      }),
      if (Features.chat)
        tile(Icons.forum_rounded, 'চ্যাট ও স্টোরি', 'মেসেজ, গ্রুপ, স্টোরি', const [Color(0xFF10B981), Color(0xFF059669)], () async {
          await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ChatsPage()));
          _loadChatBadge();
        }, badge: _chatUnread),
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: GridView.count(
        crossAxisCount: 2,
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
        childAspectRatio: 2.15,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        children: tiles,
      ),
    );
  }

  Widget _notices() {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance
          .collection('notices')
          .orderBy('createdAt', descending: true)
          .limit(5)
          .snapshots(),
      builder: (context, snap) {
        if (!snap.hasData) return const SizedBox.shrink();
        final docs = snap.data!.docs.where((d) => !_dismissed.contains(d.id));
        return Column(
          children: [
            for (final d in docs)
              GestureDetector(
                onTap: () {
                  Analytics.track('tap_notice', {'id': d.id});
                  recordNoticeRead(d.id);
                  openLink(d.data()['link']); // opens the notice's link, if it has one
                },
                child: Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.fromLTRB(16, 14, 6, 14),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(colors: AppColors.of(context).notice),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Padding(
                        padding: EdgeInsets.only(top: 2),
                        child: Icon(Icons.campaign_rounded, color: Colors.white),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('${d['title']}',
                                style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 16)),
                            const SizedBox(height: 4),
                            Text('${d['body']}',
                                style: const TextStyle(color: Colors.white)),
                            if (safeLink(d.data()['link']) != null) ...[
                              const SizedBox(height: 8),
                              const Row(mainAxisSize: MainAxisSize.min, children: [
                                Icon(Icons.open_in_new, size: 16, color: Colors.white),
                                SizedBox(width: 6),
                                Text('লিংক খুলুন',
                                    style: TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.w600,
                                        decoration: TextDecoration.underline,
                                        decorationColor: Colors.white)),
                              ]),
                            ],
                          ],
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close, color: Colors.white),
                        onPressed: () async {
                          recordNoticeRead(d.id);
                          Analytics.track('dismiss_notice', {'id': d.id});
                          await Dismissed.add(d.id);
                          setState(() => _dismissed = {..._dismissed, d.id});
                        },
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _ClassCard extends StatelessWidget {
  final Map<String, dynamic> d;
  final bool isNow, isNext;
  final VoidCallback? onTap;
  const _ClassCard(
      {required this.d, required this.isNow, required this.isNext, this.onTap});

  Widget _pill(String text, Color c) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
        decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(20)),
        child: Text(text,
            style: const TextStyle(
                color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
      );

  Widget _meta(IconData i, String t, Color c) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(i, size: 18, color: c),
          const SizedBox(width: 5),
          Text(t, style: TextStyle(color: c, fontSize: 14)),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final mine = d['_mine'] == true;
    final subject = '${d['subject'] ?? ''}';
    final color = colorFor(subject, AppColors.of(context).subjects);
    final room = '${d['room'] ?? ''}'.trim();
    final teacher = '${d['teacher'] ?? ''}'.trim();
    final muted = cs.onSurfaceVariant;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: cs.surfaceContainerLow,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
              color: isNow ? color : cs.outlineVariant.withValues(alpha: .5),
              width: isNow ? 1.8 : 1),
          boxShadow: [
            BoxShadow(
                color: AppColors.of(context).glow == Colors.transparent
                    ? Colors.black.withValues(alpha: .06)
                    : AppColors.of(context).glow.withValues(alpha: .16),
                blurRadius: 14,
                offset: const Offset(0, 5)),
          ],
        ),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(width: 6, color: color),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Icon(Icons.schedule_rounded, size: 16, color: muted),
                        const SizedBox(width: 6),
                        Text('${fmt12(d['start'])}-${fmt12(d['end'])}',
                            style: TextStyle(
                                color: muted, fontWeight: FontWeight.bold, fontSize: 14)),
                        if (mine)
                          Container(
                            margin: const EdgeInsets.only(left: 8),
                            padding:
                                const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              border: Border.all(color: cs.primary),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text('আমার',
                                style: TextStyle(color: cs.primary, fontSize: 11)),
                          ),
                        const Spacer(),
                        if (isNow)
                          _pill('চলছে', color)
                        else if (isNext)
                          _pill('পরবর্তী', cs.primary),
                      ]),
                      const SizedBox(height: 8),
                      Text(subject,
                          style: TextStyle(
                              fontSize: 20, fontWeight: FontWeight.w800, color: color)),
                      if (room.isNotEmpty || teacher.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        Wrap(spacing: 16, runSpacing: 6, children: [
                          if (room.isNotEmpty)
                            _meta(Icons.meeting_room_outlined, 'কক্ষ $room', muted),
                          if (teacher.isNotEmpty)
                            _meta(Icons.person_outline, teacher, muted),
                        ]),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Add / edit / delete a private class. Saved under users/{uid}/my_classes,
/// so admin updates to the main routine never touch it.
class _ClassForm extends StatefulWidget {
  final String initialDay;
  final Map<String, dynamic>? existing;
  const _ClassForm({required this.initialDay, this.existing});
  @override
  State<_ClassForm> createState() => _ClassFormState();
}

class _ClassFormState extends State<_ClassForm> {
  late String _day = widget.existing?['day'] ?? widget.initialDay;
  TimeOfDay? _start, _end;
  final _subject = TextEditingController();
  final _room = TextEditingController();
  final _teacher = TextEditingController();
  String? _err;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    if (e != null) {
      _subject.text = '${e['subject'] ?? ''}';
      _room.text = '${e['room'] ?? ''}';
      _teacher.text = '${e['teacher'] ?? ''}';
      try {
        final s = toMin('${e['start']}'), n = toMin('${e['end']}');
        _start = TimeOfDay(hour: s ~/ 60, minute: s % 60);
        _end = TimeOfDay(hour: n ~/ 60, minute: n % 60);
      } catch (_) {}
    }
  }

  @override
  void dispose() {
    _subject.dispose();
    _room.dispose();
    _teacher.dispose();
    super.dispose();
  }

  String _hhmm(TimeOfDay t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  Future<void> _pick(bool start) async {
    final t = await showTimePicker(
      context: context,
      initialTime: (start ? _start : _end) ?? const TimeOfDay(hour: 9, minute: 0),
    );
    if (t != null) setState(() => start ? _start = t : _end = t);
  }

  CollectionReference<Map<String, dynamic>>? get _col {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return null;
    return FirebaseFirestore.instance.collection('users').doc(uid).collection('my_classes');
  }

  void _save() {
    final col = _col;
    if (col == null) return;
    if (_subject.text.trim().isEmpty || _start == null || _end == null) {
      setState(() => _err = 'বিষয় এবং শুরু-শেষ সময় দিন।');
      return;
    }
    if (_end!.hour * 60 + _end!.minute <= _start!.hour * 60 + _start!.minute) {
      setState(() => _err = 'শেষ সময় শুরুর সময়ের পরে হতে হবে।');
      return;
    }
    final data = {
      'day': _day,
      'start': _hhmm(_start!),
      'end': _hhmm(_end!),
      'subject': _subject.text.trim(),
      'room': _room.text.trim(),
      'teacher': _teacher.text.trim(),
    };
    final id = widget.existing?['_id'];
    // Not awaited on purpose: works offline and syncs when online.
    if (id != null) {
      col.doc('$id').set(data);
    } else {
      col.add(data);
    }
    Analytics.track(id != null ? 'edit_class' : 'add_class');
    Navigator.pop(context);
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('ক্লাসটি মুছে ফেলবেন?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('না')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('হ্যাঁ')),
        ],
      ),
    );
    if (ok != true) return;
    _col?.doc('${widget.existing?['_id']}').delete();
    Analytics.track('delete_class');
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.existing != null;
    String show(TimeOfDay? t) => t == null ? '--:--' : fmt12(_hhmm(t));
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(editing ? 'ক্লাস এডিট করুন' : 'নতুন ক্লাস যোগ করুন',
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
          const SizedBox(height: 4),
          Text('এই ক্লাস শুধু আপনি দেখতে পাবেন। মূল রুটিন আপডেট হলেও এটি মুছবে না।',
              style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 13)),
          const SizedBox(height: 14),
          Wrap(spacing: 8, children: [
            for (final d in kDays)
              ChoiceChip(
                label: Text(kDayBn[d]!),
                selected: _day == d,
                onSelected: (_) => setState(() => _day = d),
              ),
          ]),
          const SizedBox(height: 14),
          Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _pick(true),
                icon: const Icon(Icons.schedule),
                label: Text('শুরু ${show(_start)}'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _pick(false),
                icon: const Icon(Icons.schedule),
                label: Text('শেষ ${show(_end)}'),
              ),
            ),
          ]),
          const SizedBox(height: 12),
          TextField(
              controller: _subject,
              decoration: const InputDecoration(
                  labelText: 'বিষয়', border: OutlineInputBorder())),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: TextField(
                  controller: _room,
                  decoration: const InputDecoration(
                      labelText: 'কক্ষ (ঐচ্ছিক)', border: OutlineInputBorder())),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                  controller: _teacher,
                  decoration: const InputDecoration(
                      labelText: 'শিক্ষক (ঐচ্ছিক)', border: OutlineInputBorder())),
            ),
          ]),
          if (_err != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(_err!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ),
          const SizedBox(height: 16),
          Row(children: [
            if (editing)
              TextButton.icon(
                onPressed: _delete,
                icon: const Icon(Icons.delete_outline),
                label: const Text('মুছে ফেলুন'),
                style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
              ),
            const Spacer(),
            FilledButton(onPressed: _save, child: const Text('সংরক্ষণ')),
          ]),
        ],
      ),
    );
  }
}

class _AppDrawer extends StatelessWidget {
  void _go(BuildContext c, Widget page) {
    Navigator.of(c).pop();
    Navigator.of(c).push(MaterialPageRoute(builder: (_) => page));
  }

  @override
  Widget build(BuildContext context) {
    final u = FirebaseAuth.instance.currentUser;
    return Drawer(
      child: ListView(
        children: [
          FutureBuilder<Profile>(
            future: ProfileService.mine(),
            builder: (context, snap) {
              final p = snap.data;
              return UserAccountsDrawerHeader(
                decoration:
                    BoxDecoration(gradient: LinearGradient(colors: AppColors.of(context).header)),
                accountName: Text(p?.name ?? u?.displayName ?? 'Student'),
                accountEmail: Text(u?.email ?? ''),
                currentAccountPicture: GestureDetector(
                  onTap: () => _go(context, const ProfilePage()),
                  child: p == null ? const CircleAvatar(child: Icon(Icons.person)) : AvatarView(p, size: 72),
                ),
              );
            },
          ),
          ListTile(
              leading: const Icon(Icons.manage_accounts_outlined),
              title: const Text('আমার প্রোফাইল'),
              onTap: () => _go(context, const ProfilePage())),
          ListTile(
            leading: const Icon(Icons.share_outlined),
            title: const Text('বন্ধুদের শেয়ার করো'),
            onTap: () async {
              Analytics.track('tap_invite_friends');
              await shareWithFriend(context);
              if (context.mounted) Navigator.of(context).pop();
            },
          ),
          ListTile(
              leading: const Icon(Icons.info_outline),
              title: const Text('About the App'),
              onTap: () => _go(context, const AboutAppPage())),
          ListTile(
              leading: const Icon(Icons.person_outline),
              title: const Text('About the Author'),
              onTap: () => _go(context, const AboutAuthorPage())),
          ListTile(
              leading: const Icon(Icons.privacy_tip_outlined),
              title: const Text('Privacy Policy'),
              onTap: () => _go(context, const PrivacyPage())),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.logout),
            title: const Text('Sign out'),
            onTap: () async {
              Navigator.of(context).pop();
              Analytics.track('logout');
              await Analytics.flush();
              await GoogleSignIn().signOut();
              await FirebaseAuth.instance.signOut();
            },
          ),
        ],
      ),
    );
  }
}
