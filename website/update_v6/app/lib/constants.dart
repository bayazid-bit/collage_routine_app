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
