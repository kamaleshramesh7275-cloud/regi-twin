import 'dart:async';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../app/theme.dart';
import '../../core/network/dio_client.dart';
import '../auth/auth_repository.dart';
import '../digital_twin/avatar_provider.dart';

class CapturesScreen extends ConsumerStatefulWidget {
  const CapturesScreen({super.key});

  @override
  ConsumerState<CapturesScreen> createState() => _CapturesScreenState();
}

class _CapturesScreenState extends ConsumerState<CapturesScreen> {
  List<dynamic> _sessions = [];
  Map<String, dynamic>? _replay;
  int _frameIndex = 0;
  bool _playing = false;
  Timer? _playTimer;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool forceRefresh = false}) async {
    final uid = ref.read(authProvider).user?.uid ?? 'test-user';
    final api = ref.read(apiClientProvider);
    if (forceRefresh) api.resetReachability();

    final cached = await api.readLocalCache<List<dynamic>>('sessions_history_$uid');
    if (mounted && cached != null) {
      setState(() {
        _sessions = cached;
        _loading = false;
      });
    } else if (_sessions.isEmpty && mounted) {
      setState(() => _loading = true);
    }

    try {
      final hist = await api.getSessionHistory(uid).catchError((_) => cached ?? <dynamic>[]);
      if (mounted) {
        setState(() {
          _sessions = hist;
          _loading = false;
        });
      }
    } finally {
      if (mounted && _loading) setState(() => _loading = false);
    }
  }

  Future<void> _openReplay(String sessionId) async {
    try {
      final data = await ref.read(apiClientProvider).getCaptureReplay(sessionId);
      if (mounted) {
        setState(() {
          _replay = data;
          _frameIndex = 0;
          _playing = false;
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Replay unavailable: $e')));
      }
    }
  }

  void _togglePlay(int totalFrames) {
    if (_playing) {
      _playTimer?.cancel();
      setState(() => _playing = false);
      return;
    }
    if (totalFrames == 0) return;
    setState(() => _playing = true);
    _playTimer = Timer.periodic(const Duration(milliseconds: 120), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      setState(() {
        _frameIndex = (_frameIndex + 1) % totalFrames;
      });
    });
  }

  @override
  void dispose() {
    _playTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<int>(scanRevisionProvider, (_, _) => _load(forceRefresh: true));
    ref.listen<String?>(authProvider.select((s) => s.user?.uid), (prev, next) {
      if (next != null && prev != next) _load();
    });
    if (_replay != null) {
      final kinematics = (_replay!['kinematics'] as List?) ?? [];
      final anomalies = (_replay!['anomalies'] as List?) ?? [];
      final landmarkFrames = (((_replay!['pose_landmarks'] as Map?)?['frames']) as List?) ?? const [];
      final safeIdx = kinematics.isEmpty ? 0 : _frameIndex.clamp(0, kinematics.length - 1);
      final currentFrame = kinematics.isNotEmpty ? kinematics[safeIdx] as Map : <String, dynamic>{};
      final stress = (currentFrame['stress'] as Map?)?.map((k, v) => MapEntry(k.toString(), (v as num).toDouble())) ?? <String, double>{};
      final frameAngleIdx = landmarkFrames.isEmpty || kinematics.isEmpty
          ? 0
          : ((safeIdx / kinematics.length) * landmarkFrames.length).floor().clamp(0, landmarkFrames.length - 1);
      final skeletonPts = landmarkFrames.isNotEmpty
          ? (landmarkFrames[frameAngleIdx] as List).map((e) => (e as num).toDouble()).toList()
          : const <double>[];

      return ListView(
        padding: const EdgeInsets.all(20),
        children: [
          TextButton.icon(
            onPressed: () {
              _playTimer?.cancel();
              setState(() => _replay = null);
            },
            icon: const Icon(Icons.arrow_back),
            label: const Text('Back to Captures'),
          ),
          Text(
            '${_replay!['task_type'] ?? 'Session'} Replay',
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      if (skeletonPts.length >= 22)
                        Column(
                          children: [
                            const Text('2D Pose Replay', style: TextStyle(fontSize: 11, color: AppColors.cyan, fontWeight: FontWeight.w700)),
                            const SizedBox(height: 6),
                            Container(
                              height: 220,
                              width: 145,
                              decoration: BoxDecoration(
                                color: const Color(0xFF0A101D),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(color: AppColors.cyan.withValues(alpha: 0.25)),
                              ),
                              child: CustomPaint(painter: _ReplaySkeletonPainter(points: skeletonPts)),
                            ),
                          ],
                        ),
                      Column(
                        children: [
                          const Text('Tissue Strain', style: TextStyle(fontSize: 11, color: AppColors.amber, fontWeight: FontWeight.w700)),
                          const SizedBox(height: 6),
                          SizedBox(
                            height: 220,
                            width: 140,
                            child: CustomPaint(painter: _MuscleHeatmap2DPainter(stressLevels: stress)),
                          ),
                        ],
                      ),
                    ],
                  ),
                  if (kinematics.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Slider(
                      value: safeIdx.toDouble(),
                      min: 0,
                      max: (kinematics.length - 1).toDouble().clamp(1, 9999),
                      onChanged: (v) => setState(() => _frameIndex = v.round()),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        ElevatedButton.icon(
                          onPressed: () => _togglePlay(kinematics.length),
                          icon: Icon(_playing ? Icons.pause : Icons.play_arrow),
                          label: Text(_playing ? 'Pause' : 'Play Replay'),
                        ),
                        const SizedBox(width: 12),
                        Text('Frame ${safeIdx + 1}/${kinematics.length}', style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          if (kinematics.isNotEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Knee Angle Trajectory (°)', style: TextStyle(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 180,
                      child: LineChart(
                        LineChartData(
                          borderData: FlBorderData(show: false),
                          gridData: const FlGridData(show: true, drawVerticalLine: false),
                          titlesData: FlTitlesData(
                            topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                            rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                            leftTitles: AxisTitles(
                              sideTitles: SideTitles(
                                showTitles: true,
                                reservedSize: 36,
                                interval: 30,
                                getTitlesWidget: (v, _) => Text('${v.round()}°', style: const TextStyle(fontSize: 10, color: AppColors.textMuted)),
                              ),
                            ),
                            bottomTitles: AxisTitles(
                              sideTitles: SideTitles(
                                showTitles: true,
                                interval: (kinematics.length / 4).clamp(1, 50).toDouble(),
                                getTitlesWidget: (v, _) => Text('F${v.round()}', style: const TextStyle(fontSize: 10, color: AppColors.textMuted)),
                              ),
                            ),
                          ),
                          lineBarsData: [
                            LineChartBarData(
                              spots: kinematics.asMap().entries.map((e) {
                                final angMap = ((e.value as Map)['angles'] as Map?);
                                final ang = (angMap?['Left Knee'] ?? angMap?['leftKnee']) as num?;
                                return FlSpot(e.key.toDouble(), ang?.toDouble() ?? 160);
                              }).toList(),
                              color: AppColors.cyan,
                              isCurved: true,
                              dotData: const FlDotData(show: false),
                            ),
                            LineChartBarData(
                              spots: kinematics.asMap().entries.map((e) {
                                final angMap = ((e.value as Map)['angles'] as Map?);
                                final ang = (angMap?['Right Knee'] ?? angMap?['rightKnee']) as num?;
                                return FlSpot(e.key.toDouble(), ang?.toDouble() ?? 160);
                              }).toList(),
                              color: AppColors.purple,
                              isCurved: true,
                              dotData: const FlDotData(show: false),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (anomalies.isNotEmpty) ...[
            const SizedBox(height: 12),
            const Text('Detected Anomalies', style: TextStyle(fontWeight: FontWeight.w800)),
            for (final a in anomalies)
              Card(
                color: AppColors.red.withValues(alpha: 0.12),
                child: ListTile(
                  leading: const Icon(Icons.warning_amber_rounded, color: AppColors.red),
                  title: Text((a as Map)['type']?.toString() ?? 'Anomaly'),
                  subtitle: Text(a['description']?.toString() ?? ''),
                ),
              ),
          ],
        ],
      );
    }

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text('Latest Captures', style: TextStyle(fontSize: 25, fontWeight: FontWeight.w900)),
          const SizedBox(height: 14),
          if (_loading)
            const Center(child: Padding(padding: EdgeInsets.all(32), child: CircularProgressIndicator()))
          else if (_sessions.isEmpty)
            const Card(child: Padding(padding: EdgeInsets.all(20), child: Text('No capture sessions recorded yet.')))
          else
            for (final s in _sessions)
              Card(
                margin: const EdgeInsets.only(bottom: 10),
                child: ListTile(
                  leading: const CircleAvatar(backgroundColor: AppColors.cardMuted, child: Icon(Icons.play_arrow_rounded, color: AppColors.cyan)),
                  title: Text((s as Map)['task_type']?.toString() ?? 'Session', style: const TextStyle(fontWeight: FontWeight.w800)),
                  subtitle: Text('ROM: ${s['rom'] ?? '—'}° · Symmetry: ${(((s['symmetry'] as num?) ?? 0.9) * 100).round()}%'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _openReplay((s['id'] ?? s['session_id']).toString()),
                ),
              ),
        ],
      ),
    );
  }
}

class _MuscleHeatmap2DPainter extends CustomPainter {
  final Map<String, double> stressLevels;
  _MuscleHeatmap2DPainter({required this.stressLevels});

  Color _colorFor(double? v) {
    if (v == null) return const Color(0xFF1E293B);
    final n = v.clamp(0.0, 100.0);
    if (n < 50) return Color.lerp(AppColors.cyan, AppColors.amber, n / 50.0)!;
    return Color.lerp(AppColors.amber, AppColors.red, (n - 50) / 50.0)!;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final bg = Paint()..color = const Color(0xFF0F172A);
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.25, 4, w * 0.5, h - 8), const Radius.circular(18)), bg);

    // Cervical/Neck & Arms & Lumbar
    canvas.drawCircle(Offset(w * 0.50, h * 0.08), 8, Paint()..color = _colorFor(stressLevels['neck']));
    canvas.drawRect(Rect.fromLTWH(w * 0.14, h * 0.14, w * 0.09, h * 0.18), Paint()..color = _colorFor(stressLevels['left_arm']));
    canvas.drawRect(Rect.fromLTWH(w * 0.77, h * 0.14, w * 0.09, h * 0.18), Paint()..color = _colorFor(stressLevels['right_arm']));
    canvas.drawRect(Rect.fromLTWH(w * 0.34, h * 0.12, w * 0.32, h * 0.10), Paint()..color = _colorFor(stressLevels['lumbar']));
    // Thighs
    canvas.drawRect(Rect.fromLTWH(w * 0.28, h * 0.24, w * 0.18, h * 0.25), Paint()..color = _colorFor(stressLevels['left_thigh']));
    canvas.drawRect(Rect.fromLTWH(w * 0.54, h * 0.24, w * 0.18, h * 0.25), Paint()..color = _colorFor(stressLevels['right_thigh']));
    // Knees
    canvas.drawCircle(Offset(w * 0.37, h * 0.56), 11, Paint()..color = _colorFor(stressLevels['left_knee']));
    canvas.drawCircle(Offset(w * 0.63, h * 0.56), 11, Paint()..color = _colorFor(stressLevels['right_knee']));
    // Shins
    canvas.drawRect(Rect.fromLTWH(w * 0.31, h * 0.64, w * 0.12, h * 0.28), Paint()..color = _colorFor(stressLevels['left_shin']));
    canvas.drawRect(Rect.fromLTWH(w * 0.57, h * 0.64, w * 0.12, h * 0.28), Paint()..color = _colorFor(stressLevels['right_shin']));
  }

  @override
  bool shouldRepaint(_MuscleHeatmap2DPainter oldDelegate) => true;
}

class _ReplaySkeletonPainter extends CustomPainter {
  final List<double> points;
  _ReplaySkeletonPainter({required this.points});

  // Matches PoseCaptureScreen._replayLandmarkOrder indices (11 core nodes = 22 doubles)
  static const _bones = [
    (0, 1), (0, 2), (1, 2),
    (1, 3), (2, 4),
    (1, 5), (2, 6), (5, 6),
    (5, 7), (7, 9),
    (6, 8), (8, 10),
  ];

  Offset? _pt(int idx, Size size) {
    if (idx * 2 + 1 >= points.length) return null;
    final nx = points[idx * 2];
    final ny = points[idx * 2 + 1];
    if (nx < 0 || ny < 0) return null;
    return Offset(nx * size.width, ny * size.height);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final bonePaint = Paint()
      ..color = AppColors.cyan
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round;
    final jointPaint = Paint()..color = AppColors.emerald;

    for (final (a, b) in _bones) {
      final p1 = _pt(a, size);
      final p2 = _pt(b, size);
      if (p1 != null && p2 != null) {
        canvas.drawLine(p1, p2, bonePaint);
      }
    }
    for (var i = 0; i < 11; i++) {
      final p = _pt(i, size);
      if (p != null) {
        canvas.drawCircle(p, i == 0 ? 5.0 : 3.2, jointPaint);
      }
    }
  }

  @override
  bool shouldRepaint(_ReplaySkeletonPainter oldDelegate) => true;
}
