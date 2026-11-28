import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../app/theme.dart';
import 'avatar_provider.dart';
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

/// Verified world-space zone centers matching the A-pose bounding box of FinalBaseMesh.obj
/// (normalized to Y=0..1.78m, A-pose arms spanning X=±0.20..±0.48m).
const Map<String, List<double>> _kZoneCenters = {
  'head': [0, 1.68, 0.02],
  'neck': [0, 1.54, 0.01],
  'chest': [0, 1.37, 0.06],
  'lumbar': [0, 1.13, 0.04],
  'left_shoulder': [0.20, 1.43, -0.02],
  'right_shoulder': [-0.20, 1.43, -0.02],
  'left_arm': [0.29, 1.26, -0.04],
  'right_arm': [-0.29, 1.26, -0.04],
  'left_forearm': [0.40, 1.03, -0.04],
  'right_forearm': [-0.40, 1.03, -0.04],
  'left_hip': [0.10, 0.94, 0.02],
  'right_hip': [-0.10, 0.94, 0.02],
  'left_thigh': [0.10, 0.72, 0.02],
  'right_thigh': [-0.10, 0.72, 0.02],
  'left_knee': [0.10, 0.51, 0.03],
  'right_knee': [-0.10, 0.51, 0.03],
  'left_shin': [0.10, 0.30, 0.01],
  'right_shin': [-0.10, 0.30, 0.01],
  'left_ankle': [0.10, 0.10, 0.03],
  'right_ankle': [-0.10, 0.10, 0.03],
};

const Map<String, double> _kZoneRadii = {
  'head': 0.16, 'neck': 0.11, 'chest': 0.21, 'lumbar': 0.19,
  'left_shoulder': 0.15, 'right_shoulder': 0.15,
  'left_arm': 0.15, 'right_arm': 0.15,
  'left_forearm': 0.15, 'right_forearm': 0.15,
  'left_hip': 0.15, 'right_hip': 0.15,
  'left_thigh': 0.16, 'right_thigh': 0.16,
  'left_knee': 0.14, 'right_knee': 0.14,
  'left_shin': 0.14, 'right_shin': 0.14,
  'left_ankle': 0.12, 'right_ankle': 0.12,
};

class _ParsedMesh {
  final Float32List vertices; // decimated x, y, z (height ~1.78, y>=0)
  final Int32List triangles; // v0, v1, v2 indices
  final Float32List vertexNormals; // smooth Gouraud normals nx, ny, nz
  final Uint8List vertexZoneIdx; // primary bound kAllZoneIds index (0..19) or 255
  final Float32List vertexZoneWeight; // anatomical falloff weight 0..1

  const _ParsedMesh(
    this.vertices,
    this.triangles,
    this.vertexNormals,
    this.vertexZoneIdx,
    this.vertexZoneWeight,
  );
}

Future<_ParsedMesh> _parseObjInIsolate(String rawObj) {
  return Isolate.run(() {
    final rawVerts = <double>[];
    final rawFaces = <int>[];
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
          rawVerts..add(x)..add(y)..add(z);
        }
      } else if (t.startsWith('f ')) {
        final parts = t.split(RegExp(r'\s+')).skip(1).toList();
        if (parts.length >= 3) {
          int parseIdx(String token) => (int.tryParse(token.split('/').first) ?? 1) - 1;
          final i0 = parseIdx(parts[0]);
          for (int k = 1; k + 1 < parts.length; k++) {
            rawFaces..add(i0)..add(parseIdx(parts[k]))..add(parseIdx(parts[k + 1]));
          }
        }
      }
    }

    final height = (maxY - minY).abs() > 0.001 ? (maxY - minY) : 1.0;
    final scale = 1.78 / height;
    final rawCount = rawVerts.length ~/ 3;

    // Normalize all vertices first
    for (int i = 0; i < rawVerts.length; i += 3) {
      rawVerts[i] = rawVerts[i] * scale;
      rawVerts[i + 1] = (rawVerts[i + 1] - minY) * scale;
      rawVerts[i + 2] = rawVerts[i + 2] * scale;
    }

    // Spatial voxel clustering decimation (~0.024m grid) for silky 60fps Canvas.drawVertices
    const double cellSize = 0.024;
    final cellToNewIdx = <int, int>{};
    final oldToNew = Int32List(rawCount);
    final sumX = <double>[];
    final sumY = <double>[];
    final sumZ = <double>[];
    final counts = <int>[];

    for (int v = 0; v < rawCount; v++) {
      final vx = rawVerts[v * 3];
      final vy = rawVerts[v * 3 + 1];
      final vz = rawVerts[v * 3 + 2];
      final gx = (vx / cellSize).round() + 512;
      final gy = (vy / cellSize).round() + 512;
      final gz = (vz / cellSize).round() + 512;
      final key = (gx << 22) | (gy << 11) | gz;

      var newIdx = cellToNewIdx[key];
      if (newIdx == null) {
        newIdx = sumX.length;
        cellToNewIdx[key] = newIdx;
        sumX.add(vx);
        sumY.add(vy);
        sumZ.add(vz);
        counts.add(1);
      } else {
        sumX[newIdx] += vx;
        sumY[newIdx] += vy;
        sumZ[newIdx] += vz;
        counts[newIdx] += 1;
      }
      oldToNew[v] = newIdx;
    }

    final maxV = sumX.length;
    final verts = Float32List(maxV * 3);
    for (int v = 0; v < maxV; v++) {
      final c = counts[v].toDouble();
      verts[v * 3] = sumX[v] / c;
      verts[v * 3 + 1] = sumY[v] / c;
      verts[v * 3 + 2] = sumZ[v] / c;
    }

    // Build non-degenerate triangles & smooth Gouraud vertex normals
    final triList = <int>[];
    final seenTris = <int>{};
    final vNormals = Float32List(maxV * 3);

    for (int i = 0; i + 2 < rawFaces.length; i += 3) {
      final ra = rawFaces[i];
      final rb = rawFaces[i + 1];
      final rc = rawFaces[i + 2];
      if (ra < 0 || rb < 0 || rc < 0 || ra >= rawCount || rb >= rawCount || rc >= rawCount) continue;

      final a = oldToNew[ra];
      final b = oldToNew[rb];
      final c = oldToNew[rc];
      if (a == b || b == c || c == a) continue;

      // Sort key to eliminate collapsed duplicate faces
      var t0 = a, t1 = b, t2 = c;
      if (t0 > t1) { final tmp = t0; t0 = t1; t1 = tmp; }
      if (t1 > t2) { final tmp = t1; t1 = t2; t2 = tmp; }
      if (t0 > t1) { final tmp = t0; t0 = t1; t1 = tmp; }
      final triKey = (t0 << 30) | (t1 << 15) | t2;
      if (!seenTris.add(triKey)) continue;

      triList..add(a)..add(b)..add(c);

      final ax = verts[a * 3], ay = verts[a * 3 + 1], az = verts[a * 3 + 2];
      final bx = verts[b * 3], by = verts[b * 3 + 1], bz = verts[b * 3 + 2];
      final cx = verts[c * 3], cy = verts[c * 3 + 1], cz = verts[c * 3 + 2];

      final ux = bx - ax, uy = by - ay, uz = bz - az;
      final vx = cx - ax, vy = cy - ay, vz = cz - az;
      final nx = uy * vz - uz * vy;
      final ny = uz * vx - ux * vz;
      final nz = ux * vy - uy * vx;

      vNormals[a * 3] += nx; vNormals[a * 3 + 1] += ny; vNormals[a * 3 + 2] += nz;
      vNormals[b * 3] += nx; vNormals[b * 3 + 1] += ny; vNormals[b * 3 + 2] += nz;
      vNormals[c * 3] += nx; vNormals[c * 3 + 1] += ny; vNormals[c * 3 + 2] += nz;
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

    // Precompute zone weights per vertex once (zero per-frame 20-zone loops!)
    final zoneIdx = Uint8List(maxV);
    final zoneWeight = Float32List(maxV);
    final zoneIds = kAllZoneIds;

    for (int v = 0; v < maxV; v++) {
      final x = verts[v * 3];
      final y = verts[v * 3 + 1];
      final z = verts[v * 3 + 2];

      int bestZi = 255;
      double bestW = 0.0;
      final isOuterArm = x.abs() > 0.21 && y > 0.84;

      for (int zi = 0; zi < zoneIds.length; zi++) {
        final zone = zoneIds[zi];
        final isArmZone = zone.contains('arm') || zone.contains('shoulder');
        if (isOuterArm && !isArmZone) continue;
        if (!isOuterArm && (zone.contains('_arm') || zone.contains('forearm'))) continue;

        final center = _kZoneCenters[zone]!;
        final radius = _kZoneRadii[zone] ?? 0.14;
        final dx = x - center[0];
        final dy = y - center[1];
        final dz = z - center[2];
        final dist = math.sqrt(dx * dx + dy * dy + dz * dz);
        if (dist >= radius) continue;

        final factor = math.pow(1.0 - (dist / radius), 1.45).toDouble();
        if (factor > bestW) {
          bestW = factor;
          bestZi = zi;
        }
      }
      zoneIdx[v] = bestZi;
      zoneWeight[v] = bestW;
    }

    return _ParsedMesh(
      verts,
      Int32List.fromList(triList),
      vNormals,
      zoneIdx,
      zoneWeight,
    );
  });
}

/// Interactive Native 3D Digital Twin Mesh + 2D HoloOverlay switcher.
/// Runs pure Dart + GPU Canvas.drawVertices with decimated mesh geometry,
/// pre-bound 20-zone heatmap shading, clickable 3D joint pins, camera presets,
/// auto-spin, and live posture articulation driven by scan telemetry.
class HoloModel3DViewport extends StatefulWidget {
  final Map<String, double> riskData;
  final Map<String, String> confidenceData;
  final Map<String, double> poseAngles;
  final String? selectedZone;
  final ValueChanged<String> onZoneClick;
  final double userHeightCm;
  final String? userSex;

  const HoloModel3DViewport({
    super.key,
    required this.riskData,
    required this.confidenceData,
    this.poseAngles = const {},
    required this.selectedZone,
    required this.onZoneClick,
    this.userHeightCm = 178,
    this.userSex,
  });

  @override
  State<HoloModel3DViewport> createState() => _HoloModel3DViewportState();
}

class _HoloModel3DViewportState extends State<HoloModel3DViewport> with TickerProviderStateMixin {
  String _viewMode = '3d'; // '3d' | 'scan'
  bool _heatMapEnabled = true;
  bool _applyPosture = true;
  bool _autoRotate = false;
  SkinPreset _preset = SkinPreset.ecorche;
  _ParsedMesh? _mesh;
  double _yaw = 0.22;
  double _pitch = 0.06;
  double _zoom = 1.04;
  late final AnimationController _pulseCtrl;
  late final AnimationController _spinCtrl;

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 1600))..repeat(reverse: true);
    _spinCtrl = AnimationController(vsync: this, duration: const Duration(seconds: 12))
      ..addListener(() {
        if (_autoRotate && mounted) {
          setState(() => _yaw = (_yaw + 0.015) % (math.pi * 2));
        }
      });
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

  void _toggleAutoRotate() {
    setState(() {
      _autoRotate = !_autoRotate;
      if (_autoRotate) {
        _spinCtrl.repeat();
      } else {
        _spinCtrl.stop();
      }
    });
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    _spinCtrl.dispose();
    super.dispose();
  }

  List<double> _deformPoint(double x, double y, double z, double heightScale, double widthScale, double breath) {
    var dx = x * widthScale;
    var dy = y;
    var dz = z;

    if (_applyPosture && widget.poseAngles.isNotEmpty) {
      final shoulderTilt = (widget.poseAngles['Shoulder Tilt'] ?? 0.0).clamp(-15.0, 15.0) * math.pi / 180.0;
      final trunkLean = (widget.poseAngles['Trunk Lean'] ?? 0.0).clamp(-20.0, 20.0) * math.pi / 180.0;
      final headFwd = (widget.poseAngles['Head Forward'] ?? 0.0).clamp(0.0, 25.0);
      final valgus = (widget.poseAngles['Knee Valgus'] ?? 0.0).clamp(0.0, 25.0);

      if (dy > 0.94) {
        final torsoLever = ((dy - 0.94) / 0.84).clamp(0.0, 1.0);
        // Subtle lateral + sagittal postural lean from latest scan
        dx += torsoLever * math.sin(shoulderTilt) * 0.28;
        dz += torsoLever * math.sin(trunkLean) * 0.32;
      }
      if (dy > 1.48) {
        final headLever = ((dy - 1.48) / 0.30).clamp(0.0, 1.0);
        dz += headLever * (headFwd / 25.0) * 0.055;
      }
      if (dy > 0.22 && dy < 0.80 && dx.abs() > 0.03) {
        final kneeBand = 1.0 - ((dy - 0.51).abs() / 0.29).clamp(0.0, 1.0);
        final inward = (valgus / 25.0) * 0.032 * kneeBand;
        dx += dx > 0 ? -inward : inward;
      }
    }

    // Subtle physiological chest expansion
    if (dy > 1.24 && dy < 1.50 && dx.abs() < 0.20) {
      dz += breath * 0.006;
    }

    return [dx, (dy - 0.89) * heightScale, dz];
  }

  List<_ProjectedZonePin> _computeProjectedPins(Size size) {
    final cy = math.cos(_yaw);
    final sy = math.sin(_yaw);
    final cp = math.cos(_pitch);
    final sp = math.sin(_pitch);
    final baseScale = math.min(size.width, size.height) * 0.45 * _zoom;
    final heightScale = (widget.userHeightCm / 178.0).clamp(0.84, 1.16);
    final widthScale = (widget.userSex ?? '').toLowerCase() == 'female' ? 0.94 : 1.0;

    final pins = <_ProjectedZonePin>[];
    for (final zone in kAllZoneIds) {
      final p = _kZoneCenters[zone]!;
      final d = _deformPoint(p[0], p[1], p[2], heightScale, widthScale, 0);
      final rx = d[0] * cy - d[2] * sy;
      final rz1 = d[0] * sy + d[2] * cy;
      final ry = d[1] * cp - rz1 * sp;
      final depth = d[1] * sp + rz1 * cp;

      pins.add(_ProjectedZonePin(
        zone: zone,
        screenPos: Offset(size.width / 2 + rx * baseScale, size.height / 2 - ry * baseScale),
        depth: depth,
        risk: (widget.riskData[zone] ?? 0).round(),
      ));
    }
    pins.sort((a, b) => a.depth.compareTo(b.depth));
    return pins;
  }

  @override
  Widget build(BuildContext context) {
    final style = _kSkinStyles[_preset]!;
    final hasPostureData = widget.poseAngles.isNotEmpty;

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
                      final pins = _computeProjectedPins(viewportSize);

                      return GestureDetector(
                        onScaleUpdate: (details) {
                          if (_autoRotate) {
                            _spinCtrl.stop();
                            _autoRotate = false;
                          }
                          setState(() {
                            _yaw += details.focalPointDelta.dx * 0.012;
                            _pitch = (_pitch + details.focalPointDelta.dy * 0.008).clamp(-0.6, 0.6);
                            if (details.scale != 1.0) {
                              _zoom = (_zoom * details.scale).clamp(0.7, 2.1);
                            }
                          });
                        },
                        onTapDown: (d) => _hitTestPins(d.localPosition, pins),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            AnimatedBuilder(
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
                                  poseAngles: _applyPosture ? widget.poseAngles : const {},
                                ),
                              ),
                            ),
                            // Interactive clickable 3D joint pin markers
                            for (final pin in pins)
                              if (pin.depth >= -0.14 || pin.zone == widget.selectedZone)
                                Positioned(
                                  left: pin.screenPos.dx - 11,
                                  top: pin.screenPos.dy - 11,
                                  child: GestureDetector(
                                    onTap: () => widget.onZoneClick(pin.zone),
                                    child: Container(
                                      width: 22,
                                      height: 22,
                                      alignment: Alignment.center,
                                      child: AnimatedContainer(
                                        duration: const Duration(milliseconds: 180),
                                        width: pin.zone == widget.selectedZone ? 14 : (pin.risk >= 55 ? 11 : 7),
                                        height: pin.zone == widget.selectedZone ? 14 : (pin.risk >= 55 ? 11 : 7),
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          color: pin.zone == widget.selectedZone
                                              ? AppColors.cyan
                                              : (pin.risk >= 60
                                                  ? AppColors.red
                                                  : pin.risk >= 30
                                                      ? AppColors.amber
                                                      : Colors.white.withValues(alpha: 0.45)),
                                          border: Border.all(
                                            color: pin.zone == widget.selectedZone ? Colors.white : Colors.black54,
                                            width: pin.zone == widget.selectedZone ? 2 : 1,
                                          ),
                                          boxShadow: pin.zone == widget.selectedZone || pin.risk >= 55
                                              ? [
                                                  BoxShadow(
                                                    color: (pin.zone == widget.selectedZone ? AppColors.cyan : AppColors.red)
                                                        .withValues(alpha: 0.65),
                                                    blurRadius: 8,
                                                  ),
                                                ]
                                              : null,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                          ],
                        ),
                      );
                    },
                  ),
          ),

        // Top Controls Bar
        Positioned(
          top: 10,
          left: 10,
          right: 10,
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _PillButton(
                icon: _viewMode == '3d' ? Icons.qr_code_scanner_rounded : Icons.view_in_ar_rounded,
                label: _viewMode == '3d' ? '2D Scan' : '3D Mesh',
                active: _viewMode == 'scan',
                onTap: () => setState(() => _viewMode = _viewMode == '3d' ? 'scan' : '3d'),
              ),
              if (_viewMode == '3d') ...[
                _PillButton(
                  icon: Icons.local_fire_department_rounded,
                  label: 'Heat ${_heatMapEnabled ? 'ON' : 'OFF'}',
                  active: _heatMapEnabled,
                  activeColor: AppColors.orange,
                  onTap: () => setState(() => _heatMapEnabled = !_heatMapEnabled),
                ),
                if (hasPostureData)
                  _PillButton(
                    icon: Icons.accessibility_new_rounded,
                    label: 'Scan Pose',
                    active: _applyPosture,
                    activeColor: AppColors.emerald,
                    onTap: () => setState(() => _applyPosture = !_applyPosture),
                  ),
                _PillButton(
                  icon: _autoRotate ? Icons.pause_circle_rounded : Icons.threesixty_rounded,
                  label: _autoRotate ? 'Spinning' : 'Spin',
                  active: _autoRotate,
                  onTap: _toggleAutoRotate,
                ),
                _PillButton(
                  icon: Icons.layers_rounded,
                  label: style.label.split(' ').first,
                  onTap: _cyclePreset,
                ),
              ],
            ],
          ),
        ),

        // Bottom-left Camera Angle Quick Presets (3D only)
        if (_viewMode == '3d')
          Positioned(
            bottom: 12,
            left: 10,
            child: Row(
              children: [
                _MiniAngleChip(label: 'Front', onTap: () => setState(() { _autoRotate = false; _spinCtrl.stop(); _yaw = 0.0; _pitch = 0.05; })),
                const SizedBox(width: 4),
                _MiniAngleChip(label: 'Side', onTap: () => setState(() { _autoRotate = false; _spinCtrl.stop(); _yaw = 1.55; _pitch = 0.05; })),
                const SizedBox(width: 4),
                _MiniAngleChip(label: 'Back', onTap: () => setState(() { _autoRotate = false; _spinCtrl.stop(); _yaw = math.pi; _pitch = 0.05; })),
              ],
            ),
          ),

        // Bottom-right InfoCard for selected zone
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

  void _hitTestPins(Offset tap, List<_ProjectedZonePin> pins) {
    String? bestZone;
    double bestDist = double.infinity;
    for (final pin in pins) {
      if (pin.depth < -0.22) continue;
      final d = (pin.screenPos - tap).distance;
      if (d < bestDist) {
        bestDist = d;
        bestZone = pin.zone;
      }
    }
    if (bestZone != null && bestDist < 40) {
      widget.onZoneClick(bestZone);
    }
  }
}

class _ProjectedZonePin {
  final String zone;
  final Offset screenPos;
  final double depth;
  final int risk;

  const _ProjectedZonePin({
    required this.zone,
    required this.screenPos,
    required this.depth,
    required this.risk,
  });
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
  final Map<String, double> poseAngles;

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
    required this.poseAngles,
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
    final zIdx = mesh.vertexZoneIdx;
    final zW = mesh.vertexZoneWeight;
    final triCount = tris.length ~/ 3;

    // Preload zone risk values into flat Float64List for fast inner loop lookup
    final zoneRisks = Float64List(kAllZoneIds.length);
    int selZoneIndex = -1;
    for (int zi = 0; zi < kAllZoneIds.length; zi++) {
      final zid = kAllZoneIds[zi];
      zoneRisks[zi] = riskData[zid] ?? 0.0;
      if (zid == selectedZone) selZoneIndex = zi;
    }

    final hasPose = poseAngles.isNotEmpty;
    final shRad = (poseAngles['Shoulder Tilt'] ?? 0.0).clamp(-15.0, 15.0) * math.pi / 180.0;
    final trRad = (poseAngles['Trunk Lean'] ?? 0.0).clamp(-20.0, 20.0) * math.pi / 180.0;
    final hdFwd = (poseAngles['Head Forward'] ?? 0.0).clamp(0.0, 25.0);
    final valDeg = (poseAngles['Knee Valgus'] ?? 0.0).clamp(0.0, 25.0);
    final breathZ = math.sin(pulse * math.pi) * 0.005;

    final depths = List<int>.generate(triCount, (i) => i);
    final triDepths = Float32List(triCount);

    for (int t = 0; t < triCount; t++) {
      final a = tris[t * 3];
      final b = tris[t * 3 + 1];
      final c = tris[t * 3 + 2];
      final xAvg = ((verts[a * 3] + verts[b * 3] + verts[c * 3]) / 3.0) * widthScale;
      final yAvg = (((verts[a * 3 + 1] + verts[b * 3 + 1] + verts[c * 3 + 1]) / 3.0) - 0.89) * heightScale;
      final zAvg = (verts[a * 3 + 2] + verts[b * 3 + 2] + verts[c * 3 + 2]) / 3.0;
      final rz1 = xAvg * sy + zAvg * cy;
      triDepths[t] = yAvg * sp + rz1 * cp;
    }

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

      final fx = (vNorms[aIdx * 3] + vNorms[bIdx * 3] + vNorms[cIdx * 3]) / 3.0;
      final fy = (vNorms[aIdx * 3 + 1] + vNorms[bIdx * 3 + 1] + vNorms[cIdx * 3 + 1]) / 3.0;
      final fz = (vNorms[aIdx * 3 + 2] + vNorms[bIdx * 3 + 2] + vNorms[cIdx * 3 + 2]) / 3.0;
      final fRz1 = fx * sy + fz * cy;
      final fRz = fy * sp + fRz1 * cp;
      if (fRz < -0.20) continue;

      for (int k = 0; k < 3; k++) {
        final vi = tris[t * 3 + k];
        var x = verts[vi * 3] * widthScale;
        final y = verts[vi * 3 + 1];
        var z = verts[vi * 3 + 2];

        if (hasPose) {
          if (y > 0.94) {
            final lever = ((y - 0.94) / 0.84).clamp(0.0, 1.0);
            x += lever * math.sin(shRad) * 0.28;
            z += lever * math.sin(trRad) * 0.32;
          }
          if (y > 1.48) {
            final hLever = ((y - 1.48) / 0.30).clamp(0.0, 1.0);
            z += hLever * (hdFwd / 25.0) * 0.055;
          }
          if (y > 0.22 && y < 0.80 && x.abs() > 0.03) {
            final kneeBand = 1.0 - ((y - 0.51).abs() / 0.29).clamp(0.0, 1.0);
            final inward = (valDeg / 25.0) * 0.032 * kneeBand;
            x += x > 0 ? -inward : inward;
          }
        }
        if (y > 1.24 && y < 1.50 && x.abs() < 0.20) {
          z += breathZ;
        }

        final yc = (y - 0.89) * heightScale;
        final rx = x * cy - z * sy;
        final rz1 = x * sy + z * cy;
        final ry = yc * cp - rz1 * sp;

        positions[out * 2] = halfW + rx * scale;
        positions[out * 2 + 1] = halfH - ry * scale;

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

        final zi = zIdx[vi];
        if (heatMapEnabled && zi < 20) {
          var factor = zW[vi];
          final risk = zoneRisks[zi];
          final isSel = zi == selZoneIndex;

          if (risk > 2.0 || isSel) {
            Color heatCol;
            double strength;
            if (isSel) {
              heatCol = risk > 60 ? AppColors.red : (risk > 30 ? AppColors.amber : AppColors.cyan);
              strength = (factor * (0.75 + 0.2 * pulse)).clamp(0.0, 0.9);
            } else {
              if (risk > 60) {
                factor *= 0.82 + 0.18 * pulse;
                heatCol = Color.lerp(AppColors.amber, AppColors.red, ((risk - 60) / 40).clamp(0.0, 1.0))!;
              } else if (risk > 25) {
                heatCol = Color.lerp(AppColors.emerald, AppColors.amber, ((risk - 25) / 35).clamp(0.0, 1.0))!;
              } else {
                heatCol = AppColors.emerald;
              }
              strength = (factor * (risk / 100.0) * 1.15).clamp(0.0, 0.86);
            }
            if (strength > 0.02) {
              r = r * (1 - strength) + (heatCol.r * 255) * strength;
              g = g * (1 - strength) + (heatCol.g * 255) * strength;
              b = b * (1 - strength) + (heatCol.b * 255) * strength;
            }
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
            Icon(icon, size: 14, color: active ? activeColor : Colors.white70),
            const SizedBox(width: 5),
            Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: active ? activeColor : Colors.white)),
          ],
        ),
      ),
    );
  }
}

class _MiniAngleChip extends StatelessWidget {
  final String label;
  final VoidCallback onTap;

  const _MiniAngleChip({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.62),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: Colors.white24),
        ),
        child: Text(label, style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: Colors.white)),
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
