import 'package:bett_box/common/common.dart';
import 'package:flutter/material.dart';

/// Lightweight Liquid Glass style ambient background inspired by Flash.
///
/// Pure static gradients painted once inside a RepaintBoundary: zero
/// BackdropFilter, zero blur passes, zero textures and no running animations,
/// so memory and frame cost stay negligible even with hundreds of cards.
class LiquidGlassAmbientBackground extends StatelessWidget {
  const LiquidGlassAmbientBackground({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final isLight = scheme.brightness == Brightness.light;
    final base = scheme.pageColor;
    final cyanGlow = Color.lerp(scheme.primary, const Color(0xFF38D4F2), 0.55)!;
    final indigoGlow = Color.lerp(scheme.primary, const Color(0xFF6366E8), 0.65)!;

    return RepaintBoundary(
      child: IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(color: base),
          child: Stack(
            fit: StackFit.expand,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      cyanGlow.withValues(alpha: isLight ? 0.17 : 0.24),
                      Colors.transparent,
                      indigoGlow.withValues(alpha: isLight ? 0.14 : 0.24),
                    ],
                    stops: const [0.0, 0.52, 1.0],
                  ),
                ),
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(0.85, -0.92),
                    radius: 1.05,
                    colors: [
                      scheme.primary.withValues(alpha: isLight ? 0.10 : 0.16),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
