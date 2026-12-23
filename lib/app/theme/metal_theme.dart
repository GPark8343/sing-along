import 'package:flutter/material.dart';

/// A dark, brushed-steel look shared by the home screen and the full-screen lyrics pages.
/// Deliberately not used by the small overlay widget, which stays as it already is.
class MetalTheme {
  MetalTheme._();

  static const Color base = Color(0xFF16171B); // near-black page background
  static const Color surfaceDark = Color(0xFF232529); // card gradient, dark end
  static const Color surfaceLight = Color(
    0xFF3C3F45,
  ); // card gradient, light end
  static const Color edgeHighlight = Color(
    0xFF5A5E66,
  ); // thin brushed-edge border
  static const Color steel = Color(
    0xFF9AA4B2,
  ); // primary accent — icons, active states
  static const Color steelBright = Color(
    0xFFC7D0DC,
  ); // brighter accent — highlights
  static const Color textPrimary = Color(0xFFF2F3F5);
  static const Color textSecondary = Color(0xFFAEB3BC);
  static const Color textMuted = Color(0xFF74787F);

  // Flags a song this device (or another, via the shared cache) already confirmed has no
  // lyrics page, so it reads as "known dead end" rather than looking identical to a song that
  // just hasn't been checked yet — a warm rust rather than a true red/error color, since this
  // is informational, not a failure state.
  static const Color noLyricsAccent = Color(0xFFC97A5B);
  static const Color noLyricsBackground = Color(0x1EC97A5B);

  // Flags a song with open user reports (see NoLyricsTile's reportCount) — an amber/warning
  // tone, deliberately distinct from noLyricsAccent's rust so the two states read apart at a
  // glance: this one means "someone flagged a problem", not "confirmed no page exists".
  static const Color reportedAccent = Color(0xFFD9A441);
  static const Color reportedBackground = Color(0x1ED9A441);

  static const LinearGradient backgroundGradient = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0xFF1C1D21), Color(0xFF101114)],
  );

  static const LinearGradient cardGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [surfaceLight, surfaceDark],
  );

  static const LinearGradient cardGradientDisabled = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF2A2C30), Color(0xFF1C1D20)],
  );

  static ThemeData themeData() {
    final base = ThemeData(brightness: Brightness.dark, useMaterial3: true);
    return base.copyWith(
      scaffoldBackgroundColor: MetalTheme.base,
      colorScheme: base.colorScheme.copyWith(
        primary: steel,
        secondary: steelBright,
        surface: surfaceDark,
        onPrimary: const Color(0xFF101114),
        onSurface: textPrimary,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: MetalTheme.base,
        foregroundColor: textPrimary,
        elevation: 0,
      ),
      textTheme: base.textTheme.apply(
        bodyColor: textPrimary,
        displayColor: textPrimary,
      ),
      iconTheme: const IconThemeData(color: steel),
      dividerColor: const Color(0xFF2E3036),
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
            color: Colors.black45,
            blurRadius: 12,
            offset: Offset(0, 4),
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

/// A brushed-metal button matching [MetalCard]'s look — used for the overlay show/hide toggle
/// in place of the default flat [ElevatedButton].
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
                ? MetalTheme.cardGradient
                : MetalTheme.cardGradientDisabled,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: MetalTheme.edgeHighlight, width: 0.6),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[
                Icon(
                  icon,
                  size: screenWidth * _iconRatio,
                  color: enabled
                      ? MetalTheme.steelBright
                      : MetalTheme.textMuted,
                ),
                const SizedBox(width: 8),
              ],
              Text(
                label,
                style: TextStyle(
                  color: enabled
                      ? MetalTheme.textPrimary
                      : MetalTheme.textMuted,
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
