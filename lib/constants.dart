import 'package:flutter/material.dart';

const kCollege = 'রামগঞ্জ সরকারি কলেজ (RGC)';

// Your public website (Firebase Hosting). Used in the share message.
const kSiteUrl = 'https://rgc-routine.web.app';

const kGroups = <String, String>{
  '11-science': 'একাদশ বিজ্ঞান',
  '11-humanities': 'একাদশ মানবিক',
  '11-business': 'একাদশ ব্যবসায় শিক্ষা',
  '12-science': 'দ্বাদশ বিজ্ঞান',
  '12-humanities': 'দ্বাদশ মানবিক',
  '12-business': 'দ্বাদশ ব্যবসায় শিক্ষা',
};

const kDays = ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday'];

const kDayBn = {
  'Sunday': 'রবিবার',
  'Monday': 'সোমবার',
  'Tuesday': 'মঙ্গলবার',
  'Wednesday': 'বুধবার',
  'Thursday': 'বৃহস্পতিবার',
};

const kDayShortBn = {
  'Sunday': 'রবি',
  'Monday': 'সোম',
  'Tuesday': 'মঙ্গল',
  'Wednesday': 'বুধ',
  'Thursday': 'বৃহঃ',
};

const kWeekdays = ['', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

/// Same subject name always gets the same color (from the current theme's palette).
Color colorFor(String s, List<Color> palette) {
  var h = 0;
  for (final c in s.codeUnits) {
    h = (h * 31 + c) & 0x7fffffff;
  }
  return palette[h % palette.length];
}

/// "13:30" (or "13.30") -> minutes since midnight
int toMin(String t) {
  final p = t.replaceAll('.', ':').split(':');
  return int.parse(p[0]) * 60 + int.parse(p[1]);
}

/// Minutes since midnight, used for sorting and the "running now" check.
/// Accepts "9:30", "09.30", "13:30". College hours: 1-6 count as PM, so "01.30" = 13:30.
int classMin(dynamic t) {
  try {
    final p = '$t'.trim().replaceAll('.', ':').split(':');
    var h = int.parse(p[0]);
    final m = int.parse(p[1]);
    if (h >= 1 && h <= 6) h += 12;
    return h * 60 + m;
  } catch (_) {
    return 24 * 60 + 59; // unreadable time goes last
  }
}

/// "13:30" -> "01:30" (12-hour, no AM/PM, like a school timetable)
String fmt12(dynamic t) {
  try {
    final p = '$t'.replaceAll('.', ':').split(':');
    var h = int.parse(p[0]);
    h = h % 12 == 0 ? 12 : h % 12;
    return '${h.toString().padLeft(2, '0')}:${p[1].padLeft(2, '0')}';
  } catch (_) {
    return '$t';
  }
}

const kWeekdayBn = ['', 'সোমবার', 'মঙ্গলবার', 'বুধবার', 'বৃহস্পতিবার', 'শুক্রবার', 'শনিবার', 'রবিবার'];

/// DateTime -> "2026-11-15"
String ymd(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// "2026-11-15" -> "15/11/2026"
String dmy(String s) {
  final p = s.split('-');
  return p.length == 3 ? '${p[2]}/${p[1]}/${p[0]}' : s;
}

/// "2026-11-15" -> weekday name in Bangla
String dayBn(String s) {
  try {
    return kWeekdayBn[DateTime.parse(s).weekday];
  } catch (_) {
    return '';
  }
}
