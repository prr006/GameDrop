import 'package:material_ui/material_ui.dart';

/// GameDrop dark gaming theme.
///
/// Dark charcoal surfaces, a single restrained green accent and
/// amber/red reserved for expiry signalling. Material 3.
class AppTheme {
  AppTheme._();

  // Palette.
  static const Color background = Color(0xFF0E1014);
  static const Color surface = Color(0xFF161A21);
  static const Color card = Color(0xFF1B2029);
  static const Color cardHover = Color(0xFF212836);
  static const Color outline = Color(0xFF2A3140);
  static const Color textPrimary = Color(0xFFE6EDF3);
  static const Color textSecondary = Color(0xFF9AA7B4);
  static const Color accent = Color(0xFF7EE787);
  static const Color accentDim = Color(0xFF2C4433);
  static const Color warning = Color(0xFFFFB454);
  static const Color danger = Color(0xFFFF6B6B);
  static const Color info = Color(0xFF5AC8FA);

  static ThemeData dark() {
    final scheme = ColorScheme.fromSeed(
      seedColor: accent,
      brightness: Brightness.dark,
      surface: surface,
    ).copyWith(
      primary: accent,
      onPrimary: const Color(0xFF0E1014),
      secondary: info,
      surface: surface,
      onSurface: textPrimary,
      error: danger,
      onError: const Color(0xFF0E1014),
      outline: outline,
    );

    final base = ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: background,
    );

    return base.copyWith(
      appBarTheme: const AppBarTheme(
        backgroundColor: background,
        foregroundColor: textPrimary,
        elevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          color: textPrimary,
          fontSize: 20,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.2,
        ),
      ),
      cardTheme: CardThemeData(
        color: card,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: outline),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: card,
        selectedColor: accentDim,
        labelStyle: const TextStyle(color: textSecondary, fontSize: 13),
        side: const BorderSide(color: outline),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
        ),
        showCheckmark: false,
      ),
      dividerTheme: const DividerThemeData(color: outline, thickness: 1),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: surface,
        indicatorColor: accentDim,
        height: 68,
        iconTheme: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return const IconThemeData(color: accent);
          }
          return const IconThemeData(color: textSecondary);
        }),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return const TextStyle(
                color: accent, fontSize: 12, fontWeight: FontWeight.w600);
          }
          return const TextStyle(color: textSecondary, fontSize: 12);
        }),
      ),
      snackBarTheme: const SnackBarThemeData(
        backgroundColor: cardHover,
        contentTextStyle: TextStyle(color: textPrimary),
        behavior: SnackBarBehavior.floating,
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(color: accent),
      textTheme: base.textTheme.apply(
        bodyColor: textPrimary,
        displayColor: textPrimary,
      ),
    );
  }

  /// Shared decoration for text inputs (kept out of ThemeData to avoid
  /// theme-class renames across Flutter versions).
  static InputDecoration inputDecoration({
    required String hint,
    Widget? prefixIcon,
  }) {
    return InputDecoration(
      filled: true,
      fillColor: card,
      hintText: hint,
      hintStyle: const TextStyle(color: textSecondary),
      prefixIcon: prefixIcon,
      prefixIconColor: textSecondary,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: outline),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: outline),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: accent, width: 1.4),
      ),
    );
  }
}
