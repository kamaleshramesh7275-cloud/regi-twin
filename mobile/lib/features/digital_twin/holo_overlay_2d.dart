import 'package:flutter/material.dart';
import '../../app/theme.dart';

/// Polygon vertices in 0..100 normalized anatomical canvas space matching HoloOverlay.tsx.
const Map<String, List<Offset>> kAnatomicalPolygons = {
  'head': [Offset(43, 4), Offset(57, 4), Offset(59, 14), Offset(41, 14)],
  'neck': [Offset(45, 15), Offset(55, 15), Offset(57, 19), Offset(43, 19)],
  'chest': [Offset(35, 20), Offset(65, 20), Offset(63, 33), Offset(37, 33)],
  'lumbar': [Offset(38, 34), Offset(62, 34), Offset(63, 45), Offset(37, 45)],
  'left_shoulder': [Offset(66, 20), Offset(75, 23), Offset(74, 31), Offset(64, 28)],
  'right_shoulder': [Offset(34, 20), Offset(25, 23), Offset(26, 31), Offset(36, 28)],
  'left_arm': [Offset(73, 32), Offset(79, 46), Offset(72, 48), Offset(65, 34)],
  'right_arm': [Offset(27, 32), Offset(21, 46), Offset(28, 48), Offset(35, 34)],
  'left_forearm': [Offset(80, 47), Offset(84, 62), Offset(77, 63), Offset(72, 49)],
  'right_forearm': [Offset(20, 47), Offset(16, 62), Offset(23, 63), Offset(28, 49)],
  'left_hip': [Offset(51, 46), Offset(64, 46), Offset(66, 54), Offset(51, 57)],
  'right_hip': [Offset(49, 46), Offset(36, 46), Offset(34, 54), Offset(49, 57)],
  'left_thigh': [Offset(52, 58), Offset(65, 55), Offset(58, 73), Offset(50, 73)],
  'right_thigh': [Offset(48, 58), Offset(35, 55), Offset(42, 73), Offset(50, 73)],
  'left_knee': [Offset(50, 74), Offset(58, 74), Offset(56, 80), Offset(49, 80)],
  'right_knee': [Offset(50, 74), Offset(42, 74), Offset(44, 80), Offset(51, 80)],
  'left_shin': [Offset(49, 81), Offset(55, 81), Offset(53, 94), Offset(48, 94)],
  'right_shin': [Offset(51, 81), Offset(45, 81), Offset(47, 94), Offset(52, 94)],
  'left_ankle': [Offset(47, 95), Offset(53, 95), Offset(55, 98), Offset(46, 98)],
  'right_ankle': [Offset(53, 95), Offset(47, 95), Offset(45, 98), Offset(54, 98)],
};

/// Pure-Flutter 2D holographic anatomical overlay ported from HoloOverlay.tsx.
class HoloOverlay2D extends StatefulWidget {
  final Map<String, double> riskData;
  final String? selectedZone;
  final ValueChanged<String> onZoneTap;

  const HoloOverlay2D({
    super.key,
    required this.riskData,
    required this.selectedZone,
    required this.onZoneTap,
  });

  @override
  State<HoloOverlay2D> createState() => _HoloOverlay2DState();
}

class _HoloOverlay2DState extends State<HoloOverlay2D> with SingleTickerProviderStateMixin {
  late final AnimationController _pulseCtrl;

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400))..repeat(reverse: true);
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    super.dispose();
  }

  void _handleTap(TapDownDetails details, Size size) {
    final nx = (details.localPosition.dx / size.width) * 100.0;
    final ny = (details.localPosition.dy / size.height) * 100.0;
    final tap = Offset(nx, ny);

    for (final entry in kAnatomicalPolygons.entries) {
      final poly = entry.value;
      final path = Path()..addPolygon(poly, true);
      if (path.contains(tap)) {
        widget.onZoneTap(entry.key);
        return;
      }
    }

    // Fallback nearest centroid within generous radius
    String? closest;
    double bestDist = double.infinity;
    for (final entry in kAnatomicalPolygons.entries) {
      final pts = entry.value;
      final cx = pts.map((p) => p.dx).reduce((a, b) => a + b) / pts.length;
      final cy = pts.map((p) => p.dy).reduce((a, b) => a + b) / pts.length;
      final dist = (Offset(cx, cy) - tap).distance;
      if (dist < bestDist) {
        bestDist = dist;
        closest = entry.key;
      }
    }
    if (closest != null && bestDist < 12) {
      widget.onZoneTap(closest);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xFF020A14),
      alignment: Alignment.center,
      child: AspectRatio(
        aspectRatio: 1 / 1.55,
        child: LayoutBuilder(
          builder: (ctx, constraints) {
            final size = Size(constraints.maxWidth, constraints.maxHeight);
            return GestureDetector(
              onTapDown: (d) => _handleTap(d, size),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Opacity(
                    opacity: 0.9,
                    child: Image.asset('assets/images/holographic_body.png', fit: BoxFit.contain),
                  ),
                  AnimatedBuilder(
                    animation: _pulseCtrl,
                    builder: (_, _) => CustomPaint(
                      painter: _HoloPolygonPainter(
                        riskData: widget.riskData,
                        selectedZone: widget.selectedZone,
                        pulse: _pulseCtrl.value,
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _HoloPolygonPainter extends CustomPainter {
  final Map<String, double> riskData;
  final String? selectedZone;
  final double pulse;

  _HoloPolygonPainter({
    required this.riskData,
    required this.selectedZone,
    required this.pulse,
  });

  @override
  void paint(Canvas canvas, Size size) {
    // Technical cyan grid
    final gridPaint = Paint()
      ..color = AppColors.cyan.withValues(alpha: 0.08)
      ..strokeWidth = 0.7;
    const step = 18.0;
    for (double x = 0; x < size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
    }
    for (double y = 0; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    for (final entry in kAnatomicalPolygons.entries) {
      final zone = entry.key;
      final risk = riskData[zone] ?? 0.0;
      final isSelected = selectedZone == zone;

      Color fill = Colors.transparent;
      double alpha = 0.0;
      if (risk >= 70) {
        fill = AppColors.red;
        alpha = 0.42 + 0.18 * pulse;
      } else if (risk >= 55) {
        fill = AppColors.amber;
        alpha = 0.36;
      } else if (risk >= 35) {
        fill = AppColors.emerald;
        alpha = 0.16;
      }
      if (isSelected) {
        fill = risk >= 55 ? fill : AppColors.cyan;
        alpha = alpha < 0.45 ? 0.45 : alpha;
      }

      if (alpha > 0 || isSelected) {
        final scaled = entry.value
            .map((p) => Offset((p.dx / 100.0) * size.width, (p.dy / 100.0) * size.height))
            .toList();
        final path = Path()..addPolygon(scaled, true);

        if (alpha > 0) {
          canvas.drawPath(
            path,
            Paint()
              ..color = fill.withValues(alpha: alpha)
              ..maskFilter = risk >= 55 ? const MaskFilter.blur(BlurStyle.normal, 6) : null,
          );
        }

        if (isSelected) {
          canvas.drawPath(
            path,
            Paint()
              ..color = Colors.white.withValues(alpha: 0.9)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.6,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(_HoloPolygonPainter oldDelegate) => true;
}
