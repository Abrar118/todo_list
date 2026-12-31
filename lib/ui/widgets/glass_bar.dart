import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../../core/app_colors.dart';
import '../../core/app_tokens.dart';

/// The floating tab bar's glass: the page behind shows through blurred and a
/// little richer in colour, under a thin bright rim. Drawn by Flutter to look
/// like Apple's Liquid Glass; it is not the system material, so it does not
/// bend light at the edges.
class GlassBar extends StatelessWidget {
  final Widget child;

  /// The tab to lay a lens of tint under, or null for none.
  final int? selected;
  final int count;

  const GlassBar({
    super.key,
    required this.child,
    required this.count,
    this.selected,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    // Increase Contrast asks for a surface that can be read, not seen through.
    final solid = MediaQuery.highContrastOf(context);
    final radius = BorderRadius.circular(AppRadii.lg + 8);
    Color fill(double alpha) =>
        solid ? colors.card : colors.card.withValues(alpha: alpha);

    Widget glass = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [fill(dark ? 0.62 : 0.66), fill(dark ? 0.45 : 0.45)],
        ),
        border: Border.all(
          color: solid
              ? colors.borderStrong
              : Colors.white.withValues(alpha: dark ? 0.18 : 0.75),
        ),
      ),
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          // The bar's own ink needs a Material above it.
          Material(type: MaterialType.transparency, child: child),
          if (selected case final index?)
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedAlign(
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : AppMotion.standard,
                  curve: AppMotion.curve,
                  alignment: Alignment(
                    count < 2 ? 0.0 : index / (count - 1) * 2 - 1,
                    0,
                  ),
                  child: FractionallySizedBox(
                    widthFactor: 1 / count,
                    heightFactor: 1,
                    child: Padding(
                      padding: const EdgeInsets.all(AppSpacing.xs),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: radius,
                          color: colors.accent.withValues(alpha: 0.14),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );

    if (!solid) {
      glass = BackdropFilter(
        filter: ImageFilter.compose(
          outer: const ColorFilter.matrix(_saturate),
          inner: ImageFilter.blur(
            sigmaX: 18,
            sigmaY: 18,
            tileMode: TileMode.mirror,
          ),
        ),
        child: glass,
      );
    }

    return DecoratedBox(
      // Outer only, so the shadow never shows through the glass.
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: const [
          BoxShadow(
            color: Color(0x33000000),
            blurRadius: 20,
            offset: Offset(0, 8),
            blurStyle: BlurStyle.outer,
          ),
        ],
      ),
      child: ClipRRect(borderRadius: radius, child: glass),
    );
  }

  /// Saturation 1.6, weighted by luminance.
  static const List<double> _saturate = [
    1.4724, -0.4291, -0.0433, 0, 0, //
    -0.1276, 1.1709, -0.0433, 0, 0, //
    -0.1276, -0.4291, 1.5567, 0, 0, //
    0, 0, 0, 1, 0, //
  ];
}
