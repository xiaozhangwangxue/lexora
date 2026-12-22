import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// Shared visual tokens for Lexora's editorial deep-blue + Apple Liquid Glass
/// design system.
abstract final class LexoraPalette {
  static const Color brandBlue = Color(0xFF2444C8);
  static const Color brandNavy = Color(0xFF172C82);
  static const Color brandBlueDark = Color(0xFF7B9AFF);
  static const Color accentMint = Color(0xFF16B89A);
  static const Color accentMintLight = Color(0xFF68E6C0);

  static const Color lightCanvas = Color(0xFFF5F7FC);
  static const Color lightSurface = Color(0xFFFFFFFF);
  static const Color lightInk = Color(0xFF0F172A);
  static const Color lightMuted = Color(0xFF5B657A);
  static const Color lightBorder = Color(0xFFE1E7F4);

  static const Color darkCanvas = Color(0xFF0B0F1A);
  static const Color darkSurface = Color(0xFF131A2A);
  static const Color darkInk = Color(0xFFF1F5FA);
  static const Color darkMuted = Color(0xFF94A3B8);
  static const Color darkBorder = Color(0xFF253047);

  static bool get isWidgetTest =>
      !kIsWeb && Platform.environment['FLUTTER_TEST'] == 'true';

  static bool isApplePlatform(BuildContext context) {
    final override = debugDefaultTargetPlatformOverride;
    if (override != null) {
      return override == TargetPlatform.iOS || override == TargetPlatform.macOS;
    }
    if (kIsWeb) return false;
    return Platform.isIOS || Platform.isMacOS;
  }

  static bool isMacOSPlatform(BuildContext context) {
    final override = debugDefaultTargetPlatformOverride;
    if (override != null) return override == TargetPlatform.macOS;
    if (kIsWeb) return false;
    return Platform.isMacOS;
  }

  static bool isIOSPlatform(BuildContext context) {
    final override = debugDefaultTargetPlatformOverride;
    if (override != null) return override == TargetPlatform.iOS;
    if (kIsWeb) return false;
    return Platform.isIOS;
  }
}

/// Zero-idle-GPU layered deep-cobalt & mint ambient backdrop behind translucent
/// Apple Liquid Glass surfaces. Keeping the backdrop static prevents continuous
/// 60/120fps BackdropFilter invalidation and battery drain.
class LexoraGlassBackdrop extends StatelessWidget {
  const LexoraGlassBackdrop({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final isApple = LexoraPalette.isApplePlatform(context);
    if (!isApple) return child;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isMac = LexoraPalette.isMacOSPlatform(context);
    return RepaintBoundary(
      child: CustomPaint(
        painter: _LexoraAmbientBackdropPainter(isDark: isDark, isMac: isMac),
        child: child,
      ),
    );
  }
}

class _LexoraAmbientBackdropPainter extends CustomPainter {
  const _LexoraAmbientBackdropPainter({
    required this.isDark,
    required this.isMac,
  });

  final bool isDark;
  final bool isMac;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final basePaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: isDark
            ? [
                const Color(0xFF0B1120).withValues(alpha: isMac ? .36 : .95),
                const Color(0xFF101930).withValues(alpha: isMac ? .30 : .94),
                const Color(0xFF0A1424).withValues(alpha: isMac ? .38 : .97),
              ]
            : [
                const Color(0xFFEEF3FF).withValues(alpha: isMac ? .28 : .92),
                const Color(0xFFF6F8FD).withValues(alpha: isMac ? .22 : .95),
                const Color(0xFFECFAF5).withValues(alpha: isMac ? .26 : .92),
              ],
      ).createShader(rect);
    canvas.drawRect(rect, basePaint);

    final radius = (size.width > size.height ? size.width : size.height) * 0.56;
    final orb1Center = Offset(size.width * 0.22, size.height * 0.14);
    final orb1 = Paint()
      ..shader = RadialGradient(
        colors: [
          LexoraPalette.brandBlue.withValues(alpha: isDark ? .24 : .13),
          LexoraPalette.brandBlue.withValues(alpha: 0),
        ],
      ).createShader(Rect.fromCircle(center: orb1Center, radius: radius));
    canvas.drawCircle(orb1Center, radius, orb1);

    final orb2Center = Offset(size.width * 0.82, size.height * 0.78);
    final orb2 = Paint()
      ..shader = RadialGradient(
        colors: [
          LexoraPalette.accentMint.withValues(alpha: isDark ? .18 : .11),
          LexoraPalette.accentMint.withValues(alpha: 0),
        ],
      ).createShader(Rect.fromCircle(center: orb2Center, radius: radius * 0.88));
    canvas.drawCircle(orb2Center, radius * 0.88, orb2);
  }

  @override
  bool shouldRepaint(covariant _LexoraAmbientBackdropPainter oldDelegate) =>
      oldDelegate.isDark != isDark || oldDelegate.isMac != isMac;
}

/// Multi-layered Liquid Glass surface on iOS/macOS (frosted blur + specular
/// top-left rim + translucent tint) and crisp editorial card on Android/Windows/Linux,
/// enhanced with pointer-following Spotlight hover glow and optional luminous
/// cobalt-mint highlight border (`borderBeam`). Zero idle GPU animation cost.
class LexoraGlassSurface extends StatefulWidget {
  const LexoraGlassSurface({
    super.key,
    required this.child,
    this.padding,
    this.margin,
    this.borderRadius,
    this.blurSigma = 22,
    this.tintColor,
    this.elevated = false,
    this.borderBeam = false,
  });

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final BorderRadius? borderRadius;
  final double blurSigma;
  final Color? tintColor;
  final bool elevated;
  final bool borderBeam;

  @override
  State<LexoraGlassSurface> createState() => _LexoraGlassSurfaceState();
}

class _LexoraGlassSurfaceState extends State<LexoraGlassSurface> {
  Offset? _hoverPosition;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final isApple = LexoraPalette.isApplePlatform(context);
    final radius =
        widget.borderRadius ?? BorderRadius.circular(isApple ? 20 : 18);

    final innerContent = Material(
      type: MaterialType.transparency,
      child: widget.padding != null
          ? Padding(padding: widget.padding!, child: widget.child)
          : widget.child,
    );

    Widget surfaceWithEffects(Widget decoratedSurface) {
      final spotlightPosition = _hoverPosition;
      if (spotlightPosition == null && !widget.borderBeam) {
        return decoratedSurface;
      }
      return Stack(
        fit: StackFit.passthrough,
        children: [
          decoratedSurface,
          if (spotlightPosition != null)
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(
                  painter: _SpotlightPainter(
                    center: spotlightPosition,
                    isDark: isDark,
                  ),
                ),
              ),
            ),
          if (widget.borderBeam)
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(
                  painter: _LuminousRimPainter(
                    borderRadius: radius,
                    isDark: isDark,
                  ),
                ),
              ),
            ),
        ],
      );
    }

    final Widget core = !isApple
        ? Container(
            margin: widget.margin,
            decoration: BoxDecoration(
              borderRadius: radius,
              boxShadow: widget.elevated
                  ? [
                      BoxShadow(
                        color: const Color(0xFF0F172A).withValues(
                          alpha: isDark ? .28 : .06,
                        ),
                        blurRadius: 22,
                        offset: const Offset(0, 8),
                      ),
                    ]
                  : [
                      BoxShadow(
                        color: const Color(0xFF0F172A).withValues(
                          alpha: isDark ? .16 : .03,
                        ),
                        blurRadius: 12,
                        offset: const Offset(0, 3),
                      ),
                    ],
            ),
            child: ClipRRect(
              borderRadius: radius,
              child: surfaceWithEffects(
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: widget.tintColor ?? scheme.surface,
                    borderRadius: radius,
                    border: Border.all(
                      color: scheme.outlineVariant.withValues(
                        alpha: isDark ? .55 : .78,
                      ),
                      width: 1,
                    ),
                  ),
                  child: innerContent,
                ),
              ),
            ),
          )
        : Container(
            margin: widget.margin,
            decoration: BoxDecoration(
              borderRadius: radius,
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFF0E1B4D).withValues(
                    alpha: isDark
                        ? (widget.elevated ? .36 : .22)
                        : (widget.elevated ? .10 : .055),
                  ),
                  blurRadius: widget.elevated ? 28 : 18,
                  offset: Offset(0, widget.elevated ? 10 : 5),
                ),
              ],
            ),
            child: RepaintBoundary(
              child: ClipRRect(
                borderRadius: radius,
                child: BackdropFilter(
                  filter: ImageFilter.blur(
                    sigmaX: widget.blurSigma,
                    sigmaY: widget.blurSigma,
                  ),
                  child: surfaceWithEffects(
                    DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: radius,
                        color:
                            widget.tintColor ??
                            (isDark
                                ? const Color(0xFF161F34).withValues(
                                    alpha: widget.elevated ? .66 : .56,
                                  )
                                : Colors.white.withValues(
                                    alpha: widget.elevated ? .74 : .64,
                                  )),
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: isDark
                              ? [
                                  Colors.white.withValues(alpha: .09),
                                  Colors.white.withValues(alpha: .02),
                                ]
                              : [
                                  Colors.white.withValues(alpha: .52),
                                  Colors.white.withValues(alpha: .14),
                                ],
                        ),
                        border: Border.all(
                          color: Color.lerp(
                            isDark
                                ? Colors.white.withValues(alpha: .22)
                                : Colors.white.withValues(alpha: .92),
                            isDark
                                ? Colors.white.withValues(alpha: .06)
                                : LexoraPalette.brandBlue.withValues(alpha: .12),
                            .45,
                          )!,
                          width: 1,
                        ),
                      ),
                      child: innerContent,
                    ),
                  ),
                ),
              ),
            ),
          );

    if (LexoraPalette.isWidgetTest || MediaQuery.disableAnimationsOf(context)) {
      return core;
    }
    return MouseRegion(
      opaque: false,
      onHover: (event) => setState(() => _hoverPosition = event.localPosition),
      onExit: (_) => setState(() => _hoverPosition = null),
      child: core,
    );
  }
}

class _SpotlightPainter extends CustomPainter {
  const _SpotlightPainter({required this.center, required this.isDark});

  final Offset center;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    const radius = 190.0;
    final paint = Paint()
      ..shader = RadialGradient(
        colors: [
          (isDark ? LexoraPalette.accentMintLight : LexoraPalette.brandBlue)
              .withValues(alpha: isDark ? .13 : .10),
          LexoraPalette.accentMint.withValues(alpha: isDark ? .05 : .04),
          Colors.transparent,
        ],
        stops: const [0, 0.42, 1],
      ).createShader(Rect.fromCircle(center: center, radius: radius));
    canvas.drawCircle(center, radius, paint);
  }

  @override
  bool shouldRepaint(covariant _SpotlightPainter oldDelegate) =>
      oldDelegate.center != center || oldDelegate.isDark != isDark;
}

class _LuminousRimPainter extends CustomPainter {
  const _LuminousRimPainter({required this.borderRadius, required this.isDark});

  final BorderRadius borderRadius;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rrect = borderRadius.toRRect(rect.deflate(0.75));
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          (isDark ? LexoraPalette.brandBlueDark : LexoraPalette.brandBlue)
              .withValues(alpha: isDark ? .55 : .42),
          LexoraPalette.accentMintLight.withValues(alpha: isDark ? .62 : .55),
          (isDark ? Colors.white : LexoraPalette.brandBlue).withValues(
            alpha: .16,
          ),
        ],
      ).createShader(rect);
    canvas.drawRRect(rrect, paint);
  }

  @override
  bool shouldRepaint(covariant _LuminousRimPainter oldDelegate) =>
      oldDelegate.isDark != isDark || oldDelegate.borderRadius != borderRadius;
}

/// Compact pill badge with Liquid Glass highlight on Apple and crisp editorial
/// fill on other platforms.
class LexoraBadgePill extends StatelessWidget {
  const LexoraBadgePill({
    super.key,
    required this.label,
    this.icon,
    this.accent,
    this.highlighted = false,
  });

  final String label;
  final IconData? icon;
  final Color? accent;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final color = accent ?? scheme.primary;
    final bg = highlighted
        ? color.withValues(alpha: isDark ? .24 : .12)
        : (isDark
              ? Colors.white.withValues(alpha: .07)
              : scheme.surfaceContainerHighest.withValues(alpha: .65));
    final border = highlighted
        ? color.withValues(alpha: isDark ? .38 : .22)
        : scheme.outlineVariant.withValues(alpha: isDark ? .35 : .65);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: border, width: 0.9),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(
              icon,
              size: 14,
              color: highlighted ? color : scheme.onSurfaceVariant,
            ),
            const SizedBox(width: 5),
          ],
          Text(
            label,
            style: theme.textTheme.labelMedium?.copyWith(
              color: highlighted ? color : scheme.onSurface,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.1,
            ),
          ),
        ],
      ),
    );
  }
}
