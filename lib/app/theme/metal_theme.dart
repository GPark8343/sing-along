import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// A light, cherry-blossom-pastel look (inspired by StelLive's Hanayo Hiyori's white/sakura
/// design) shared by the home screen and the full-screen lyrics pages. Deliberately not used by
/// the small overlay widget, which stays as it already is.
class MetalTheme {
  MetalTheme._();

  static const Color base = Color(0xFFFFF8FA); // near-white pink page background
  static const Color surfaceDark = Color(
    0xFFFDEAF0,
  ); // card gradient, pink end
  static const Color surfaceLight = Color(0xFFFFFFFF); // card gradient, white end
  static const Color edgeHighlight = Color(
    0xFFF3C6D4,
  ); // thin soft-pink card/button border
  static const Color steel = Color(
    0xFFE8829E,
  ); // primary accent — icons, active states
  static const Color steelBright = Color(
    0xFFC94D77,
  ); // brighter/deeper accent — highlights, focus
  static const Color textPrimary = Color(0xFF4A3540);
  static const Color textSecondary = Color(0xFF8C6B78);
  static const Color textMuted = Color(0xFFB79AA6);

  // Flags a song this device (or another, via the shared cache) already confirmed has no
  // lyrics page, so it reads as "known dead end" rather than looking identical to a song that
  // just hasn't been checked yet — a cool slate-blue, deliberately off the page's all-pink
  // palette (the earlier dusty-rose version blended into the pink card/background and was easy
  // to miss) so this tile's tint actually stands out instead of reading as more theme color.
  static const Color noLyricsAccent = Color(0xFF6E7A99);
  static const Color noLyricsBackground = Color(0x1E6E7A99);

  // Flags a song with open user reports (see NoLyricsTile's reportCount) — a warm amber/orange
  // tone, deliberately distinct from noLyricsAccent's rose so the two states read apart at a
  // glance: this one means "someone flagged a problem", not "confirmed no page exists".
  static const Color reportedAccent = Color(0xFFE2984F);
  static const Color reportedBackground = Color(0x1EE2984F);

  // Named separately (not just inlined in backgroundGradient below) so main.dart's
  // systemNavigationBarColor can match this exact bottom stop — using MetalTheme.base there
  // instead left a visible seam, since base (FFF8FA) is a touch lighter than where the
  // gradient itself actually ends (FDE6ED).
  static const Color backgroundGradientBottom = Color(0xFFFDE6ED);

  static const LinearGradient backgroundGradient = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0xFFFFF3F6), backgroundGradientBottom],
  );

  static const LinearGradient cardGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [surfaceLight, surfaceDark],
  );

  static const LinearGradient cardGradientDisabled = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFFF3ECEE), Color(0xFFE8DFE2)],
  );

  // A separate, saturated gradient (not cardGradient's near-white card look) for [MetalButton]'s
  // enabled state — a primary action needs to pop against the light page background the same
  // way the old dark theme's lighter card popped against its near-black background.
  static const LinearGradient buttonGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFFF6A8C0), Color(0xFFE06A91)],
  );

  // Every plain single-line AppBar title in the app (저장된 곡/내가 신고한 목록/설정/FAQ, ...) uses
  // this — before it existed each screen set its own ad hoc style (some sized by screen width,
  // some just left at the theme's own AppBar default), so they didn't actually read as the same
  // weight/size next to each other. The lyrics screen's own title is a separate, taller
  // multi-line style (a song title + artist can run long) and isn't meant to match this one.
  static TextStyle appBarTitleStyle(BuildContext context) {
    final screenWidth = MediaQuery.of(context).size.width;
    // Gowun Dodum — a soft, rounded Hangul sans, swapped in for the system default's harder
    // edges to match the rest of this screen's pastel, soft-cornered look.
    return GoogleFonts.gowunDodum(
      textStyle: TextStyle(
        color: Colors.black,
        fontSize: screenWidth * 0.05,
        fontWeight: FontWeight.w700,
      ),
    );
  }

  static ThemeData themeData() {
    final base = ThemeData(brightness: Brightness.light, useMaterial3: true);
    return base.copyWith(
      scaffoldBackgroundColor: MetalTheme.base,
      colorScheme: base.colorScheme.copyWith(
        primary: steel,
        secondary: steelBright,
        surface: surfaceLight,
        onPrimary: Colors.white,
        onSurface: textPrimary,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: Colors.white,
        foregroundColor: textPrimary,
        elevation: 0,
      ),
      textTheme: base.textTheme.apply(
        bodyColor: textPrimary,
        displayColor: textPrimary,
      ),
      iconTheme: const IconThemeData(color: steel),
      dividerColor: const Color(0xFFF3D8E1),
    );
  }
}

/// A brushed-metal panel — gradient fill, a thin highlight edge, and a soft drop shadow — the
/// shared building block for every card-shaped section on the home screen and full-screen
/// lyrics pages, replacing the flat default Material [Card].
class MetalCard extends StatelessWidget {
  const MetalCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.margin,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry? margin;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: margin,
      decoration: BoxDecoration(
        gradient: MetalTheme.cardGradient,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: MetalTheme.edgeHighlight, width: 0.6),
        boxShadow: const [
          BoxShadow(
            color: Color(0x33E06A91),
            blurRadius: 16,
            offset: Offset(0, 6),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}

/// Wraps a song tile to flag it as a confirmed "no lyrics page" ([flagged]) or as having open
/// user reports ([reportCount] > 0) — a colored left accent stripe plus a faint tint over the
/// tile's own background, so either state reads at a glance without needing to open the song to
/// find out. [reportCount] takes priority when both would apply (a confirmed-miss song that's
/// also been reported — the report is the more actionable signal) and shows as a small count
/// badge. A plain pass-through of [child] when neither applies, so callers can use this
/// unconditionally.
class NoLyricsTile extends StatelessWidget {
  const NoLyricsTile({
    super.key,
    required this.flagged,
    this.reportCount = 0,
    required this.child,
  });

  final bool flagged;
  final int reportCount;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (reportCount > 0) {
      return Container(
        decoration: const BoxDecoration(
          color: MetalTheme.reportedBackground,
          border: Border(
            left: BorderSide(color: MetalTheme.reportedAccent, width: 3),
          ),
        ),
        child: child,
      );
    }
    if (!flagged) return child;
    return Container(
      decoration: const BoxDecoration(
        color: MetalTheme.noLyricsBackground,
        border: Border(
          left: BorderSide(color: MetalTheme.noLyricsAccent, width: 3),
        ),
      ),
      child: child,
    );
  }
}

/// A small pill showing how many open reports a song has — meant for a tile's trailing area,
/// right next to [NoLyricsTile]'s amber tint, so the count is visible without needing a tap.
class ReportCountBadge extends StatelessWidget {
  const ReportCountBadge({super.key, required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: MetalTheme.reportedAccent.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.flag, size: 12, color: MetalTheme.reportedAccent),
          const SizedBox(width: 3),
          Text(
            '$count',
            style: const TextStyle(
              color: MetalTheme.reportedAccent,
              fontSize: 11,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

/// A brushed-metal button matching [MetalCard]'s edge/border look but filled with
/// [MetalTheme.buttonGradient] instead of the card's near-white gradient — used for the overlay
/// show/hide toggle in place of the default flat [ElevatedButton].
class MetalButton extends StatelessWidget {
  const MetalButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;

  // Same 360dp-reference ratio pattern used across the app's other screens (icons, wordmark,
  // section headers) — scales this button's icon/label with the actual screen instead of
  // staying a fixed dp/pt size on every device.
  static const double _iconRatio = 0.05; // 18/360
  static const double _labelRatio = 0.0444; // 16/360

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final screenWidth = MediaQuery.of(context).size.width;
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onPressed,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 14),
          decoration: BoxDecoration(
            gradient: enabled
                ? MetalTheme.buttonGradient
                : MetalTheme.cardGradientDisabled,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: MetalTheme.edgeHighlight, width: 0.6),
            boxShadow: enabled
                ? const [
                    BoxShadow(
                      color: Color(0x59E06A91),
                      blurRadius: 16,
                      offset: Offset(0, 6),
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[
                Icon(
                  icon,
                  size: screenWidth * _iconRatio,
                  color: enabled ? Colors.white : MetalTheme.textMuted,
                ),
                const SizedBox(width: 8),
              ],
              Text(
                label,
                style: TextStyle(
                  color: enabled ? Colors.white : MetalTheme.textMuted,
                  fontSize: screenWidth * _labelRatio,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.3,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
