import 'package:material_ui/material_ui.dart';

/// 와이어프레임 v2 의 색. 글자색은 흰 바탕과 [mist] 위에서 모두 4.5:1 을 넘는다.
abstract final class Tone {
  static const accent = Color(0xFFC2410C);
  static const accentSoft = Color(0xFFFFF7ED);
  static const accentLine = Color(0xFFFDBA74);
  static const accentInk = Color(0xFF9A3412);
  static const ink = Color(0xFF1C1917);
  static const body = Color(0xFF44403C);
  static const muted = Color(0xFF57534E);
  static const line = Color(0xFFE7E5E0);
  static const edge = Color(0xFFD6D3CE);
  static const mist = Color(0xFFF6F5F2);
  static const ok = Color(0xFF15803D);
  static const okSoft = Color(0xFFECFDF3);
  static const star = Color(0xFFF59E0B);
}

ThemeData buildTheme() {
  final scheme = ColorScheme.fromSeed(seedColor: Tone.accent).copyWith(
    primary: Tone.accent,
    onPrimary: Colors.white,
    surface: Colors.white,
    onSurface: Tone.ink,
    onSurfaceVariant: Tone.muted,
    outline: Tone.edge,
    outlineVariant: Tone.line,
  );
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(14));
  const label = TextStyle(fontSize: 16, fontWeight: FontWeight.w700);
  OutlineInputBorder field(Color c, [double w = 1]) => OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: c, width: w),
      );
  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: Colors.white,
    splashFactory: InkSparkle.splashFactory,
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(minimumSize: const Size(64, 52), shape: shape, textStyle: label),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(64, 52),
        shape: shape,
        foregroundColor: Tone.ink,
        side: const BorderSide(color: Tone.edge),
        textStyle: label.copyWith(fontSize: 15),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(minimumSize: const Size(48, 48), foregroundColor: Tone.muted),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Tone.mist,
      hintStyle: const TextStyle(color: Tone.muted, fontSize: 15),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      enabledBorder: field(Tone.edge),
      focusedBorder: field(Tone.accent, 2),
      errorBorder: field(scheme.error),
      focusedErrorBorder: field(scheme.error, 2),
      errorMaxLines: 3,
    ),
    chipTheme: ChipThemeData(
      showCheckmark: false,
      backgroundColor: Colors.white,
      selectedColor: Tone.ink,
      side: const BorderSide(color: Tone.edge),
      shape: const StadiumBorder(),
      // 칩은 상태별 글자 모양이 아니라 상태별 글자색만 읽는다.
      labelStyle: TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w600,
        color: WidgetStateColor.resolveWith(
            (s) => s.contains(WidgetState.selected) ? Colors.white : Tone.ink),
      ),
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating, backgroundColor: Tone.ink),
  );
}

abstract final class Type {
  static const title = TextStyle(fontSize: 24, height: 1.3, fontWeight: FontWeight.w700, color: Tone.ink);
  static const heading = TextStyle(fontSize: 18, height: 1.35, fontWeight: FontWeight.w700, color: Tone.ink);
  static const name = TextStyle(fontSize: 16, height: 1.35, fontWeight: FontWeight.w700, color: Tone.ink);
  static const text = TextStyle(fontSize: 15, height: 1.5, color: Tone.body);
  static const small = TextStyle(fontSize: 13, height: 1.45, color: Tone.muted);
}
