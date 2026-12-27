import 'package:material_ui/material_ui.dart';

/// Palm green and date amber on paper.
class RasikhColors extends ThemeExtension<RasikhColors> {
  const RasikhColors({required this.accent, required this.highlight, required this.onHighlight, required this.card, required this.confidence});
  final Color accent;
  final Color highlight;
  final Color onHighlight;
  final Color card;

  /// Answer colours from 1 to 5.
  final List<Color> confidence;

  static RasikhColors of(BuildContext c) => Theme.of(c).extension<RasikhColors>()!;

  @override
  RasikhColors copyWith() => this;
  @override
  RasikhColors lerp(RasikhColors? other, double t) => t < 0.5 || other == null ? this : other;
}

const subjectPalette = [
  Color(0xFF1B6B52), Color(0xFFB8641B), Color(0xFF7A3E65), Color(0xFF2F5D8A),
  Color(0xFF8A3B32), Color(0xFF5B6B1E), Color(0xFF4B4A8C), Color(0xFF6B5344),
];

Color subjectColor(int i) => subjectPalette[i % subjectPalette.length];

ThemeData rasikhTheme(Brightness b) {
  final dark = b == Brightness.dark;
  final scheme = ColorScheme.fromSeed(
    seedColor: const Color(0xFF1B6B52),
    brightness: b,
    primary: dark ? const Color(0xFF7FD1B0) : const Color(0xFF1B6B52),
    onPrimary: dark ? const Color(0xFF06291D) : Colors.white,
    surface: dark ? const Color(0xFF121815) : const Color(0xFFF7F4EC),
    onSurface: dark ? const Color(0xFFE9ECE6) : const Color(0xFF1D2A24),
  );
  final card = dark ? const Color(0xFF1D2521) : Colors.white;
  return ThemeData(
    colorScheme: scheme,
    fontFamily: 'Plex',
    scaffoldBackgroundColor: scheme.surface,
    appBarTheme: AppBarTheme(backgroundColor: scheme.surface, scrolledUnderElevation: 0, centerTitle: false),
    cardTheme: CardThemeData(
      color: card,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18), side: BorderSide(color: scheme.outlineVariant.withValues(alpha: .5))),
    ),
    filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(minimumSize: const Size(64, 50))),
    outlinedButtonTheme: OutlinedButtonThemeData(style: OutlinedButton.styleFrom(minimumSize: const Size(64, 50))),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: card,
      border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: scheme.outlineVariant)),
      enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: scheme.outlineVariant)),
    ),
    extensions: [
      RasikhColors(
        accent: dark ? const Color(0xFFF0B45B) : const Color(0xFFB8641B),
        highlight: dark ? const Color(0xFF5A4413) : const Color(0xFFFFE7B0),
        onHighlight: dark ? const Color(0xFFFFE9BF) : const Color(0xFF3D2A00),
        card: card,
        confidence: const [
          Color(0xFFB3382C), Color(0xFFB85A14), Color(0xFF8A6D00), Color(0xFF2F7A3B), Color(0xFF1A6A86),
        ],
      )
    ],
  );
}
