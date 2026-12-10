import 'package:fluent_ui/fluent_ui.dart';

class AppColors {
  const AppColors({
    required this.brightness,
    required this.windowBackground,
    required this.navigationBackground,
    required this.cardSurface,
    required this.cardBorder,
    required this.subtleDivider,
    required this.textPrimary,
    required this.textSecondary,
    required this.accentBlue,
    required this.accentBluePressed,
    required this.successGreen,
    required this.warningAmber,
    required this.dangerRed,
    required this.progressTrack,
    required this.baseBadgeBg,
    required this.baseBadgeFg,
    required this.updateBadgeBg,
    required this.updateBadgeFg,
    required this.dlcBadgeBg,
    required this.dlcBadgeFg,
    required this.unknownBadgeBg,
    required this.unknownBadgeFg,
    required this.selectedRowTint,
  });

  final Brightness brightness;
  final Color windowBackground;
  final Color navigationBackground;
  final Color cardSurface;
  final Color cardBorder;
  final Color subtleDivider;
  final Color textPrimary;
  final Color textSecondary;
  final Color accentBlue;
  final Color accentBluePressed;
  final Color successGreen;
  final Color warningAmber;
  final Color dangerRed;
  final Color progressTrack;
  final Color baseBadgeBg;
  final Color baseBadgeFg;
  final Color updateBadgeBg;
  final Color updateBadgeFg;
  final Color dlcBadgeBg;
  final Color dlcBadgeFg;
  final Color unknownBadgeBg;
  final Color unknownBadgeFg;
  final Color selectedRowTint;

  static const light = AppColors(
    brightness: Brightness.light,
    windowBackground: Color(0xFFF3F6FC),
    navigationBackground: Color(0xFFEDF2FA),
    cardSurface: Color(0xFFFFFFFF),
    cardBorder: Color(0xFFE3E8F2),
    subtleDivider: Color(0xFFEAEEF6),
    textPrimary: Color(0xFF1A202C),
    textSecondary: Color(0xFF5F6B7A),
    accentBlue: Color(0xFF1668DC),
    accentBluePressed: Color(0xFF1254B5),
    successGreen: Color(0xFF168A45),
    warningAmber: Color(0xFFB45309),
    dangerRed: Color(0xFFC42B1C),
    progressTrack: Color(0xFFE2E8F0),
    baseBadgeBg: Color(0xFFEBF3FF),
    baseBadgeFg: Color(0xFF1D5BD6),
    updateBadgeBg: Color(0xFFF3E8FF),
    updateBadgeFg: Color(0xFF6D28D9),
    dlcBadgeBg: Color(0xFFFFF1E6),
    dlcBadgeFg: Color(0xFFC2410C),
    unknownBadgeBg: Color(0xFFF1F5F9),
    unknownBadgeFg: Color(0xFF475569),
    selectedRowTint: Color(0xFFF8FAFF),
  );

  static const dark = AppColors(
    brightness: Brightness.dark,
    windowBackground: Color(0xFF181D26),
    navigationBackground: Color(0xFF1E2430),
    cardSurface: Color(0xFF232A37),
    cardBorder: Color(0xFF333D4F),
    subtleDivider: Color(0xFF2E3747),
    textPrimary: Color(0xFFF1F5F9),
    textSecondary: Color(0xFF9AA5B5),
    accentBlue: Color(0xFF4DA3FF),
    accentBluePressed: Color(0xFF318CEB),
    successGreen: Color(0xFF4CC37A),
    warningAmber: Color(0xFFF59E0B),
    dangerRed: Color(0xFFF87171),
    progressTrack: Color(0xFF343E50),
    baseBadgeBg: Color(0xFF1E3252),
    baseBadgeFg: Color(0xFF8AB9FF),
    updateBadgeBg: Color(0xFF32234E),
    updateBadgeFg: Color(0xFFC4A7FF),
    dlcBadgeBg: Color(0xFF442818),
    dlcBadgeFg: Color(0xFFFDBA74),
    unknownBadgeBg: Color(0xFF2B3444),
    unknownBadgeFg: Color(0xFFCBD5E1),
    selectedRowTint: Color(0xFF273041),
  );

  static AppColors of(BuildContext context) {
    final brightness = FluentTheme.of(context).brightness;
    return brightness == Brightness.dark ? dark : light;
  }
}

FluentThemeData buildAppTheme(Brightness brightness) {
  final isDark = brightness == Brightness.dark;
  final palette = isDark ? AppColors.dark : AppColors.light;

  return FluentThemeData(
    brightness: brightness,
    fontFamily: 'Microsoft YaHei UI',
    accentColor: AccentColor.swatch({
      'darkest': const Color(0xFF0A3A82),
      'darker': const Color(0xFF0E4FA8),
      'dark': const Color(0xFF125EC4),
      'normal': palette.accentBlue,
      'light': const Color(0xFF4791EC),
      'lighter': const Color(0xFF7BB3F5),
      'lightest': const Color(0xFFB3D5FA),
    }),
    scaffoldBackgroundColor: palette.windowBackground,
    cardColor: palette.cardSurface,
    navigationPaneTheme: NavigationPaneThemeData(
      backgroundColor: palette.navigationBackground,
      highlightColor: palette.accentBlue,
    ),
    visualDensity: VisualDensity.standard,
  );
}
