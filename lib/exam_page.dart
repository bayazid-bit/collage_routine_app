import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'constants.dart';
import 'analytics.dart';

/// Exam entries for this class group (plus entries for "all classes"),
/// from today onward, sorted by date and time. Past exams disappear by themselves.
Stream<List<Map<String, dynamic>>> examStream(String group) {
  final today = ymd(DateTime.now());
  return FirebaseFirestore.instance
      .collection('exams')
      .where('date', isGreaterThanOrEqualTo: today)
      .snapshots()
      .map((s) {
    final list = s.docs
        .map((d) => d.data())
        .where((e) => e['group'] == 'all' || e['group'] == group)
        .toList();
    list.sort((a, b) {
      final c = '${a['date']}'.compareTo('${b['date']}');
      return c != 0 ? c : classMin(a['start']).compareTo(classMin(b['start']));
    });
    return list;
  });
}

String _when(String date) {
  try {
    final d = DateTime.parse(date).difference(DateTime.parse(ymd(DateTime.now()))).inDays;
    if (d <= 0) return 'আজ';
    if (d == 1) return 'আগামীকাল';
    return '$d দিন পরে';
  } catch (_) {
    return '';
  }
}

String _time(Map<String, dynamic> e) {
  final end = '${e['end'] ?? ''}'.trim();
  return end.isEmpty ? fmt12(e['start']) : '${fmt12(e['start'])}-${fmt12(end)}';
}

/// Shown on the home screen only while an exam is coming or happening.
class ExamBanner extends StatelessWidget {
  final String group;
  const ExamBanner({super.key, required this.group});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Map<String, dynamic>>>(
      stream: examStream(group),
      builder: (context, snap) {
        final list = snap.data ?? const <Map<String, dynamic>>[];
        if (list.isEmpty) return const SizedBox.shrink();
        final cs = Theme.of(context).colorScheme;
        final today = ymd(DateTime.now());
        final happening = list.any((e) => e['date'] == today);
        final next = happening ? list.firstWhere((e) => e['date'] == today) : list.first;
        return GestureDetector(
          onTap: () {
            Analytics.track('tap_exam_banner');
            Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => ExamsPage(group: group)));
          },
          child: Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: cs.primaryContainer,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: cs.primary.withValues(alpha: .5)),
            ),
            child: Row(
              children: [
                CircleAvatar(
                  backgroundColor: cs.primary,
                  foregroundColor: cs.onPrimary,
                  child: const Icon(Icons.edit_note_rounded),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(happening ? 'আজ পরীক্ষা আছে' : 'আসছে পরীক্ষা',
                          style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                              color: cs.onPrimaryContainer)),
                      const SizedBox(height: 2),
                      Text(
                          '${next['subject']} • ${_when('${next['date']}')} • ${dayBn('${next['date']}')} ${_time(next)}',
                          style: TextStyle(color: cs.onPrimaryContainer)),
                      Text('${next['title']} • মোট ${list.length}টি বিষয় বাকি',
                          style: TextStyle(
                              fontSize: 12,
                              color: cs.onPrimaryContainer.withValues(alpha: .8))),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right, color: cs.onPrimaryContainer),
              ],
            ),
          ),
        );
      },
    );
  }
}

class ExamsPage extends StatelessWidget {
  final String group;
  const ExamsPage({super.key, required this.group});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final today = ymd(DateTime.now());
    return Scaffold(
      appBar: AppBar(title: const Text('পরীক্ষার রুটিন')),
      body: StreamBuilder<List<Map<String, dynamic>>>(
        stream: examStream(group),
        builder: (context, snap) {
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          final list = snap.data!;
          if (list.isEmpty) {
            return Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.event_available_rounded, size: 56, color: cs.outline),
                const SizedBox(height: 10),
                Text('কোনো পরীক্ষার রুটিন নেই',
                    style: TextStyle(color: cs.outline, fontSize: 16)),
              ]),
            );
          }
          final groups = <String, List<Map<String, dynamic>>>{};
          for (final e in list) {
            groups.putIfAbsent('${e['title']}', () => []).add(e);
          }
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              for (final g in groups.entries)
                Container(
                  margin: const EdgeInsets.only(bottom: 16),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: cs.outlineVariant.withValues(alpha: .5)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(g.key,
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 10),
                      for (final e in g.value) _row(context, e, today),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _row(BuildContext context, Map<String, dynamic> e, String today) {
    final cs = Theme.of(context).colorScheme;
    final date = '${e['date']}';
    final isToday = date == today;
    final day = DateTime.tryParse(date)?.day.toString() ?? '';
    final mon = date.length >= 7 ? '${date.substring(5, 7)}/${date.substring(2, 4)}' : '';
    final room = '${e['room'] ?? ''}'.trim();
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: isToday ? cs.primaryContainer : cs.surfaceContainerHigh.withValues(alpha: .5),
        borderRadius: BorderRadius.circular(14),
        border: isToday ? Border.all(color: cs.primary) : null,
      ),
      child: Row(
        children: [
          Container(
            width: 56,
            padding: const EdgeInsets.symmetric(vertical: 6),
            decoration: BoxDecoration(color: cs.primary, borderRadius: BorderRadius.circular(12)),
            child: Column(children: [
              Text(day,
                  style: TextStyle(
                      color: cs.onPrimary, fontSize: 22, fontWeight: FontWeight.w800)),
              Text(mon, style: TextStyle(color: cs.onPrimary.withValues(alpha: .85), fontSize: 11)),
            ]),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${e['subject']}',
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text('${dayBn(date)} • ${_time(e)}${room.isEmpty ? '' : ' • কক্ষ $room'}',
                    style: TextStyle(color: cs.onSurfaceVariant)),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
            decoration: BoxDecoration(
                color: isToday ? cs.primary : Colors.transparent,
                borderRadius: BorderRadius.circular(20)),
            child: Text(_when(date),
                style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: isToday ? cs.onPrimary : cs.onSurfaceVariant)),
          ),
        ],
      ),
    );
  }
}
