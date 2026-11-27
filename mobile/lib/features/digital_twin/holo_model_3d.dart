import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../app/theme.dart';
import 'holo_overlay_2d.dart';

enum SkinPreset { ecorche, clay, realistic, anatomy, thermal }

class _SkinStyle {
  final String label;
  final Color baseColor;
  final Color bgColor;

  const _SkinStyle(this.label, this.baseColor, this.bgColor);
}

const Map<SkinPreset, _SkinStyle> _kSkinStyles = {
  SkinPreset.ecorche: _SkinStyle('Écorché Anatomy', Color(0xFFD89B8A), Color(0xFF3E424A)),
  SkinPreset.clay: _SkinStyle('Anatomical Clay', Color(0xFFDBE0E6), Color(0xFF323740)),
  SkinPreset.realistic: _SkinStyle('Realistic Human', Color(0xFFC68642), Color(0xFF383C44)),
  SkinPreset.anatomy: _SkinStyle('Anatomy Scan', Color(0xFF1565C0), Color(0xFF0A1628)),
  SkinPreset.thermal: _SkinStyle('Thermal Imaging', Color(0xFF3A3A3A), Color(0xFF15171C)),
};

/// Anatomical zone world-space centers normalized to mesh bounding box matching HoloModel3D.tsx.
const Map<String, List<double>> _kZoneCenters = {
  'head': [0, 1.68, 0.04],
  'neck': [0, 1.52, 0.02],
  'chest': [0, 1.38, 0.08],
  'lumbar': [0, 1.15, 0.06],
  'left_shoulder': [0.16, 1.45, 0],
  'right_shoulder': [-0.16, 1.45, 0],
  'left_arm': [0.22, 1.25, 0],
  'right_arm': [-0.22, 1.25, 0],
  'left_forearm': [0.28, 1.05, 0],
  'right_forearm': [-0.28, 1.05, 0],
  'left_hip': [0.10, 0.95, 0.02],
  'right_hip': [-0.10, 0.95, 0.02],
  'left_thigh': [0.11, 0.75, 0.02],
  'right_thigh': [-0.11, 0.75, 0.02],
  'left_knee': [0.12, 0.52, 0.05],
  'right_knee': [-0.12, 0.52, 0.05],
  'left_shin': [0.12, 0.30, 0.04],
  'right_shin': [-0.12, 0.30, 0.04],
  'left_ankle': [0.12, 0.10, 0.02],
  'right_ankle': [-0.12, 0.10, 0.02],
};

const Map<String, double> _kZoneRadii = {
  'head': 0.14, 'neck': 0.09, 'chest': 0.20, 'lumbar': 0.18,
  'left_shoulder': 0.14, 'right_shoulder': 0.14,
  'left_arm': 0.12, 'right_arm': 0.12,
  'left_forearm': 0.11, 'right_forearm': 0.11,
  'left_hip': 0.15, 'right_hip': 0.15,
  'left_thigh': 0.15, 'right_thigh': 0.15,
  'left_knee': 0.13, 'right_knee': 0.13,
  'left_shin': 0.12, 'right_shin': 0.12,
  'left_ankle': 0.10, 'right_ankle': 0.10,
};

class _ParsedMesh {
  final Float32List vertices; // x, y, z normalized so height ~ 1.78, y>=0
  final Int32List triangles; // v0, v1, v2 indices (decimated for smooth 60fps Canvas.drawVertices)
  final Float32List vertexNormals; // smooth Gouraud normals nx, ny, nz per vertex

  const _ParsedMesh(this.vertices, this.triangles, this.vertexNormals);
}

Future<_ParsedMesh> _parseObjInIsolate(String rawObj) {
  return Isolate.run(() {
    final verts = <double>[];
    final faces = <int>[];
    double minY = double.infinity;
    double maxY = double.negativeInfinity;

    for (final line in rawObj.split('\n')) {
      final t = line.trim();
      if (t.startsWith('v ')) {
        final parts = t.split(RegExp(r'\s+'));
        if (parts.length >= 4) {
          final x = double.tryParse(parts[1]) ?? 0;
          final y = double.tryParse(parts[2]) ?? 0;
          final z = double.tryParse(parts[3]) ?? 0;
          if (y < minY) minY = y;
          if (y > maxY) maxY = y;
          verts..add(x)..add(y)..add(z);
        }
      } else if (t.startsWith('f ')) {
        final parts = t.split(RegExp(r'\s+')).skip(1).toList();
        if (parts.length >= 3) {
          int parseIdx(String token) => (int.tryParse(token.split('/').first) ?? 1) - 1;
          final i0 = parseIdx(parts[0]);
          for (int k = 1; k + 1 < parts.length; k++) {
            faces..add(i0)..add(parseIdx(parts[k]))..add(parseIdx(parts[k + 1]));
          }
        }
      }
    }

    // Normalize scale to ~1.78m standing height centered at X=0, Z=0, Y=0..1.78
    final height = (maxY - minY).abs() > 0.001 ? (maxY - minY) : 1.0;
    final scale = 1.78 / height;
    for (int i = 0; i < verts.length; i += 3) {
      verts[i] = verts[i] * scale;
      verts[i + 1] = (verts[i + 1] - minY) * scale;
      verts[i + 2] = verts[i + 2] * scale;
    }

    // Build contiguous triangles and accumulate smooth per-vertex Gouraud normals
    const stride = 3;
    final triList = <int>[];
    final maxV = verts.length ~/ 3;
    final vNormals = Float32List(maxV * 3);

    for (int i = 0; i + 2 < faces.length; i += stride) {
      final a = faces[i];
      final b = faces[i + 1];
      final c = faces[i + 2];
      if (a < 0 || b < 0 || c < 0 || a >= maxV || b >= maxV || c >= maxV) continue;
      triList..add(a)..add(b)..add(c);

      final ax = verts[a * 3], ay = verts[a * 3 + 1], az = verts[a * 3 + 2];
      final bx = verts[b * 3], by = verts[b * 3 + 1], bz = verts[b * 3 + 2];
      final cx = verts[c * 3], cy = verts[c * 3 + 1], cz = verts[c * 3 + 2];

      final ux = bx - ax, uy = by - ay, uz = bz - az;
      final vx = cx - ax, vy = cy - ay, vz = cz - az;
      final nx = uy * vz - uz * vy;
      final ny = uz * vx - ux * vz;
      final nz = ux * vy - uy * vx;

      for (final vi in [a, b, c]) {
        vNormals[vi * 3] += nx;
        vNormals[vi * 3 + 1] += ny;
        vNormals[vi * 3 + 2] += nz;
      }
    }

    for (int v = 0; v < maxV; v++) {
      final nx = vNormals[v * 3];
      final ny = vNormals[v * 3 + 1];
      final nz = vNormals[v * 3 + 2];
      final len = math.sqrt(nx * nx + ny * ny + nz * nz);
      if (len > 1e-6) {
        vNormals[v * 3] = nx / len;
        vNormals[v * 3 + 1] = ny / len;
        vNormals[v * 3 + 2] = nz / len;
      } else {
        vNormals[v * 3 + 2] = 1.0;
      }
    }

    return _ParsedMesh(
      Float32List.fromList(verts),
      Int32List.fromList(triList),
      vNormals,
    );
  });
}

/// Interactive Native 3D Digital Twin Mesh + 2D HoloOverlay switcher.
/// Runs pure Dart + GPU Canvas.drawVertices with Gouraud per-vertex shading.
class HoloModel3DViewport extends StatefulWidget {
  final Map<String, double> riskData;
  final Map<String, String> confidenceData;
  final String? selectedZone;
  final ValueChanged<String> onZoneClick;
  final double userHeightCm;
  final String? userSex;

  const HoloModel3DViewport({
    super.key,
    required this.riskData,
    required this.confidenceData,
    required this.selectedZone,
    required this.onZoneClick,
    this.userHeightCm = 178,
    this.userSex,
  });

  @override
  State<HoloModel3DViewport> createState() => _HoloModel3DViewportState();
}

class _HoloModel3DViewportState extends State<HoloModel3DViewport> with SingleTickerProviderStateMixin {
  String _viewMode = '3d'; // '3d' | 'scan'
  bool _heatMapEnabled = true;
  SkinPreset _preset = SkinPreset.ecorche;
  _ParsedMesh? _mesh;
  double _yaw = 0.25;
  double _pitch = 0.08;
  double _zoom = 1.0;
  late final AnimationController _pulseCtrl;

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400))..repeat(reverse: true);
    _loadMesh();
  }

  Future<void> _loadMesh() async {
    try {
      final raw = await rootBundle.loadString('assets/models/FinalBaseMesh.obj');
      final parsed = await _parseObjInIsolate(raw);
      if (mounted) setState(() => _mesh = parsed);
    } catch (_) {}
  }

  void _cyclePreset() {
    final values = SkinPreset.values;
    setState(() => _preset = values[(_preset.index + 1) % values.length]);
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final style = _kSkinStyles[_preset]!;

    return Stack(
      fit: StackFit.expand,
      children: [
        if (_viewMode == 'scan')
          HoloOverlay2D(
            riskData: widget.riskData,
            selectedZone: widget.selectedZone,
            onZoneTap: widget.onZoneClick,
          )
        else
          Container(
            color: style.bgColor,
            child: _mesh == null
                ? const Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircularProgressIndicator(color: AppColors.cyan),
                        SizedBox(height: 12),
                        Text('Calibrating 3D Twin Mesh...', style: TextStyle(fontSize: 12, color: AppColors.cyan, fontWeight: FontWeight.w700)),
                      ],
                    ),
                  )
                : LayoutBuilder(
                    builder: (ctx, constraints) {
                      final viewportSize = Size(constraints.maxWidth, constraints.maxHeight);
                      return GestureDetector(
                        onScaleUpdate: (details) {
                          setState(() {
                            _yaw += details.focalPointDelta.dx * 0.012;
                            _pitch = (_pitch + details.focalPointDelta.dy * 0.008).clamp(-0.6, 0.6);
                            if (details.scale != 1.0) {
                              _zoom = (_zoom * details.scale).clamp(0.7, 2.0);
                            }
                          });
                        },
                        onTapDown: (d) => _hitTest3DZone(d.localPosition, viewportSize),
                        child: AnimatedBuilder(
                          animation: _pulseCtrl,
                          builder: (_, _) => CustomPaint(
                            painter: _Mesh3DPainter(
                              mesh: _mesh!,
                              yaw: _yaw,
                              pitch: _pitch,
                              zoom: _zoom,
                              skinColor: style.baseColor,
                              riskData: widget.riskData,
                              selectedZone: widget.selectedZone,
                              heatMapEnabled: _heatMapEnabled,
                              pulse: _pulseCtrl.value,
                              heightScale: (widget.userHeightCm / 178.0).clamp(0.84, 1.16),
                              widthScale: (widget.userSex ?? '').toLowerCase() == 'female' ? 0.94 : 1.0,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),

        // Top-Left Controls
        Positioned(
          top: 12,
          left: 12,
          right: 12,
          child: Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              _PillButton(
                icon: _viewMode == '3d' ? Icons.qr_code_scanner_rounded : Icons.view_in_ar_rounded,
                label: _viewMode == '3d' ? '2D Scan Overlay' : '3D Mesh View',
                active: _viewMode == 'scan',
                onTap: () => setState(() => _viewMode = _viewMode == '3d' ? 'scan' : '3d'),
              ),
              if (_viewMode == '3d') ...[
                _PillButton(
                  icon: Icons.local_fire_department_rounded,
                  label: 'Heat Map ${_heatMapEnabled ? 'ON' : 'OFF'}',
                  active: _heatMapEnabled,
                  activeColor: AppColors.orange,
                  onTap: () => setState(() => _heatMapEnabled = !_heatMapEnabled),
                ),
                _PillButton(
                  icon: Icons.layers_rounded,
                  label: style.label,
                  onTap: _cyclePreset,
                ),
              ],
            ],
          ),
        ),

        // Floating InfoCard for selected zone
        if (widget.selectedZone != null)
          Positioned(
            bottom: 12,
            right: 12,
            child: _ZoneInfoCard(
              zone: widget.selectedZone!,
              risk: (widget.riskData[widget.selectedZone!] ?? 0).round(),
              confidence: widget.confidenceData[widget.selectedZone!] ?? 'medium',
            ),
          ),
      ],
    );
  }

  void _hitTest3DZone(Offset tap, Size size) {
    final cy = math.cos(_yaw);
    final sy = math.sin(_yaw);
    final cp = math.cos(_pitch);
    final sp = math.sin(_pitch);
    final baseScale = math.min(size.width, size.height) * 0.45 * _zoom;
    final heightScale = (widget.userHeightCm / 178.0).clamp(0.84, 1.16);
    final widthScale = (widget.userSex ?? '').toLowerCase() == 'female' ? 0.94 : 1.0;

    String? bestZone;
    double bestDist = double.infinity;

    for (final entry in _kZoneCenters.entries) {
      final p = entry.value;
      final x = p[0] * widthScale;
      final y = (p[1] - 0.89) * heightScale;
      final z = p[2];

      final rx = x * cy - z * sy;
      final rz1 = x * sy + z * cy;
      final ry = y * cp - rz1 * sp;
      final sx = size.width / 2 + rx * baseScale;
      final syScreen = size.height / 2 - ry * baseScale;

      final dist = (Offset(sx, syScreen) - tap).distance;
      if (dist < bestDist) {
        bestDist = dist;
        bestZone = entry.key;
      }
    }

    if (bestZone != null && bestDist < 42) {
      widget.onZoneClick(bestZone);
    }
  }
}

class _Mesh3DPainter extends CustomPainter {
  final _ParsedMesh mesh;
  final double yaw;
  final double pitch;
  final double zoom;
  final Color skinColor;
  final Map<String, double> riskData;
  final String? selectedZone;
  final bool heatMapEnabled;
  final double pulse;
  final double heightScale;
  final double widthScale;

  _Mesh3DPainter({
    required this.mesh,
    required this.yaw,
    required this.pitch,
    required this.zoom,
    required this.skinColor,
    required this.riskData,
    required this.selectedZone,
    required this.heatMapEnabled,
    required this.pulse,
    required this.heightScale,
    required this.widthScale,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final cy = math.cos(yaw);
    final sy = math.sin(yaw);
    final cp = math.cos(pitch);
    final sp = math.sin(pitch);
    final scale = math.min(size.width, size.height) * 0.45 * zoom;
    final halfW = size.width / 2;
    final halfH = size.height / 2;

    final verts = mesh.vertices;
    final tris = mesh.triangles;
    final vNorms = mesh.vertexNormals;
    final triCount = tris.length ~/ 3;

    final depths = List<int>.generate(triCount, (i) => i);
    final triDepths = Float32List(triCount);

    for (int t = 0; t < triCount; t++) {
      final a = tris[t * 3];
      final b = tris[t * 3 + 1];
      final c = tris[t * 3 + 2];
      final zAvg = (verts[a * 3 + 2] + verts[b * 3 + 2] + verts[c * 3 + 2]) / 3.0;
      final xAvg = ((verts[a * 3] + verts[b * 3] + verts[c * 3]) / 3.0) * widthScale;
      final yAvg = (((verts[a * 3 + 1] + verts[b * 3 + 1] + verts[c * 3 + 1]) / 3.0) - 0.89) * heightScale;
      final rz1 = xAvg * sy + zAvg * cy;
      triDepths[t] = yAvg * sp + rz1 * cp;
    }

    // Back-to-front painter's sort
    depths.sort((i, j) => triDepths[i].compareTo(triDepths[j]));

    final positions = Float32List(triCount * 6);
    final colors = Int32List(triCount * 3);
    final baseR = (skinColor.r * 255).round();
    final baseG = (skinColor.g * 255).round();
    final baseB = (skinColor.b * 255).round();

    int out = 0;
    for (int idx = 0; idx < triCount; idx++) {
      final t = depths[idx];
      final aIdx = tris[t * 3];
      final bIdx = tris[t * 3 + 1];
      final cIdx = tris[t * 3 + 2];

      // Quick front-facing check from averaged vertex normal
      final fz = (vNorms[aIdx * 3 + 2] + vNorms[bIdx * 3 + 2] + vNorms[cIdx * 3 + 2]) / 3.0;
      final fx = (vNorms[aIdx * 3] + vNorms[bIdx * 3] + vNorms[cIdx * 3]) / 3.0;
      final fy = (vNorms[aIdx * 3 + 1] + vNorms[bIdx * 3 + 1] + vNorms[cIdx * 3 + 1]) / 3.0;
      final fRz1 = fx * sy + fz * cy;
      final fRz = fy * sp + fRz1 * cp;
      if (fRz < -0.18) continue;

      for (int k = 0; k < 3; k++) {
        final vi = tris[t * 3 + k];
        final x = verts[vi * 3] * widthScale;
        final y = verts[vi * 3 + 1];
        final z = verts[vi * 3 + 2];

        final yc = (y - 0.89) * heightScale;
        final rx = x * cy - z * sy;
        final rz1 = x * sy + z * cy;
        final ry = yc * cp - rz1 * sp;

        positions[out * 2] = halfW + rx * scale;
        positions[out * 2 + 1] = halfH - ry * scale;

        // Per-vertex Gouraud diffuse + rim light
        final nx = vNorms[vi * 3], ny = vNorms[vi * 3 + 1], nz = vNorms[vi * 3 + 2];
        final rnx = nx * cy - nz * sy;
        final rnz1 = nx * sy + nz * cy;
        final rny = ny * cp - rnz1 * sp;
        final rnz = ny * sp + rnz1 * cp;
        final diffuse = math.max(0.0, rnx * 0.42 + rny * 0.48 + rnz * 0.76);
        final rim = math.pow(1.0 - rnz.abs().clamp(0.0, 1.0), 2.2).toDouble() * 0.18;
        final light = (0.34 + 0.66 * diffuse + rim).clamp(0.28, 1.18);

        var r = (baseR * light).clamp(0, 255).toDouble();
        var g = (baseG * light).clamp(0, 255).toDouble();
        var b = (baseB * light).clamp(0, 255).toDouble();

        if (heatMapEnabled) {
          double bestFactor = 0.0;
          Color heatCol = AppColors.emerald;
          for (final entry in _kZoneCenters.entries) {
            final zone = entry.key;
            final center = entry.value;
            final radius = _kZoneRadii[zone] ?? 0.13;
            final dx = x - center[0];
            final dy = y - center[1];
            final dz = z - center[2];
            final dist = math.sqrt(dx * dx + dy * dy + dz * dz);
            if (dist >= radius) continue;

            var factor = math.pow(1.0 - (dist / radius), 1.6).toDouble();
            final risk = riskData[zone] ?? 0.0;
            if (risk > 60) factor *= 0.8 + 0.2 * pulse;
            if (zone == selectedZone) factor = (factor * 1.4).clamp(0.0, 1.0);

            if (factor > bestFactor) {
              bestFactor = factor;
              heatCol = risk > 60
                  ? Color.lerp(AppColors.amber, AppColors.red, ((risk - 60) / 40).clamp(0.0, 1.0))!
                  : risk > 30
                      ? Color.lerp(AppColors.emerald, AppColors.amber, ((risk - 30) / 30).clamp(0.0, 1.0))!
                      : AppColors.emerald;
            }
          }
          if (bestFactor > 0.02) {
            final alpha = (bestFactor * 0.72).clamp(0.0, 0.78);
            r = r * (1 - alpha) + (heatCol.r * 255) * alpha;
            g = g * (1 - alpha) + (heatCol.g * 255) * alpha;
            b = b * (1 - alpha) + (heatCol.b * 255) * alpha;
          }
        }

        colors[out] = (0xFF << 24) | (r.round() << 16) | (g.round() << 8) | b.round();
        out++;
      }
    }

    if (out > 0) {
      final usedVerts = Float32List.sublistView(positions, 0, out * 2);
      final usedColors = Int32List.sublistView(colors, 0, out);
      final uiVerts = ui.Vertices.raw(ui.VertexMode.triangles, usedVerts, colors: usedColors);
      canvas.drawVertices(uiVerts, ui.BlendMode.srcOver, Paint());
    }
  }

  @override
  bool shouldRepaint(_Mesh3DPainter oldDelegate) => true;
}

class _PillButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;
  final Color activeColor;
  final VoidCallback onTap;

  const _PillButton({
    required this.icon,
    required this.label,
    this.active = false,
    this.activeColor = AppColors.cyan,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: active ? activeColor.withValues(alpha: 0.22) : Colors.black.withValues(alpha: 0.65),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: active ? activeColor : Colors.white24),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: active ? activeColor : Colors.white70),
            const SizedBox(width: 6),
            Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: active ? activeColor : Colors.white)),
          ],
        ),
      ),
    );
  }
}

class _ZoneInfoCard extends StatelessWidget {
  final String zone;
  final int risk;
  final String confidence;

  const _ZoneInfoCard({required this.zone, required this.risk, required this.confidence});

  @override
  Widget build(BuildContext context) {
    final label = zone.replaceAll('_', ' ').toUpperCase();
    final color = AppColors.riskColor(risk);
    return Container(
      width: 195,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(child: Text(label, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12))),
              Text('$risk%', style: TextStyle(fontWeight: FontWeight.w900, color: color, fontSize: 14)),
            ],
          ),
          const SizedBox(height: 4),
          Text('Confidence: $confidence', style: const TextStyle(fontSize: 10, color: AppColors.textMuted)),
          if (risk > 60)
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text('Elevated strain detected', style: TextStyle(fontSize: 10, color: AppColors.red, fontWeight: FontWeight.w700)),
            ),
        ],
      ),
    );
  }
}
