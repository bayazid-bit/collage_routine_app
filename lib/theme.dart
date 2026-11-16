import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'analytics.dart';

enum AppThemeMode { day, dark, pink }

/// Extra colors that every theme provides (header gradient, notices, subject colors...).
class AppColors extends ThemeExtension<AppColors> {
  final List<Color> header;
  final Color chipText;
  final List<Color> notice;
  final List<Color> subjects;
  final String deco; // small decoration emoji (pink theme)

  const AppColors({
    required this.header,
    required this.chipText,
    required this.notice,
    required this.subjects,
    this.deco = '',
  });

  static AppColors of(BuildContext c) => Theme.of(c).extension<AppColors>()!;

  @override
  AppColors copyWith({
    List<Color>? header,
    Color? chipText,
    List<Color>? notice,
    List<Color>? subjects,
    String? deco,
  }) =>
      AppColors(
        header: header ?? this.header,
        chipText: chipText ?? this.chipText,
        notice: notice ?? this.notice,
        subjects: subjects ?? this.subjects,
        deco: deco ?? this.deco,
      );

  @override
  AppColors lerp(ThemeExtension<AppColors>? other, double t) =>
      other is AppColors && t >= .5 ? other : this;
}

const _dayColors = AppColors(
  header: [Color(0xFF1E3A8A), Color(0xFF4F46E5)],
  chipText: Color(0xFF3730A3),
  notice: [Color(0xFFF97316), Color(0xFFEF4444)],
  subjects: [
    Color(0xFF6366F1), Color(0xFFF97316), Color(0xFF10B981), Color(0xFF8B5CF6),
    Color(0xFF06B6D4), Color(0xFFEF4444), Color(0xFFEC4899), Color(0xFF64748B),
  ],
);

const _darkColors = AppColors(
  header: [Color(0xFF1E1B4B), Color(0xFF312E81)],
  chipText: Color(0xFF312E81),
  notice: [Color(0xFFEA580C), Color(0xFFDC2626)],
  subjects: [
    Color(0xFF818CF8), Color(0xFFFB923C), Color(0xFF34D399), Color(0xFFA78BFA),
    Color(0xFF22D3EE), Color(0xFFF87171), Color(0xFFF472B6), Color(0xFF94A3B8),
  ],
);

const _pinkColors = AppColors(
  header: [Color(0xFFEC4899), Color(0xFFC026D3)],
  chipText: Color(0xFFBE185D),
  notice: [Color(0xFFFB923C), Color(0xFFF43F5E)],
  subjects: [
    Color(0xFFDB2777), Color(0xFF9333EA), Color(0xFFE11D48), Color(0xFFF97316),
    Color(0xFF7C3AED), Color(0xFFC026D3), Color(0xFFEC4899), Color(0xFFBE185D),
  ],
  deco: '🌸',
);

ThemeData buildTheme(AppThemeMode m) {
  switch (m) {
    case AppThemeMode.day:
      return ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF4F46E5)),
        extensions: const [_dayColors],
      );
    case AppThemeMode.dark:
      return ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xFF4F46E5), brightness: Brightness.dark),
        extensions: const [_darkColors],
      );
    case AppThemeMode.pink:
      final scheme = ColorScheme.fromSeed(seedColor: const Color(0xFFEC4899)).copyWith(
        primary: const Color(0xFFDB2777),
        onPrimary: Colors.white,
        primaryContainer: const Color(0xFFFFD9E8),
        onPrimaryContainer: const Color(0xFF5C0A33),
        secondary: const Color(0xFFA855F7),
        secondaryContainer: const Color(0xFFFFD9E8),
        onSecondaryContainer: const Color(0xFF5C0A33),
        surface: const Color(0xFFFFF5F9),
        surfaceContainerLow: Colors.white,
        surfaceContainerHigh: const Color(0xFFFFEAF2),
        outline: const Color(0xFFD48AAE),
        outlineVariant: const Color(0xFFF8C8DC),
        onSurface: const Color(0xFF3B0A24),
        onSurfaceVariant: const Color(0xFF8A4B66),
      );
      return ThemeData(
        useMaterial3: true,
        colorScheme: scheme,
        scaffoldBackgroundColor: const Color(0xFFFFF1F7),
        appBarTheme: const AppBarTheme(
            backgroundColor: Color(0xFFDB2777), foregroundColor: Colors.white),
        extensions: const [_pinkColors],
      );
  }
}

/// Day / Dark / Pink, remembered between launches.
class ThemeController {
  static final mode = ValueNotifier<AppThemeMode>(AppThemeMode.day);

  static Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    final s = p.getString('theme');
    if (s != null) {
      mode.value = AppThemeMode.values
          .firstWhere((e) => e.name == s, orElse: () => AppThemeMode.day);
    } else if (p.getBool('dark') == true) {
      mode.value = AppThemeMode.dark; // from the old light/dark switch
    }
  }

  static Future<void> set(AppThemeMode m) async {
    mode.value = m;
    Analytics.track('change_theme', {'theme': m.name});
    (await SharedPreferences.getInstance()).setString('theme', m.name);
  }
}
