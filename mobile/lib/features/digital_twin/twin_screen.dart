import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../app/theme.dart';
import '../../core/network/dio_client.dart';
import '../../core/storage/app_database.dart';
import '../auth/auth_repository.dart';
import 'avatar_provider.dart';
import 'holo_model_3d.dart';

const Map<String, Map<String, String>> _kDetailedZoneMeta = {
  'head': {
    'label': 'Cranial & Vestibular',
    'injuries': 'Vestibular Drift · Tension Load',
    'rootCause': 'Compensatory upper cervical lock affecting balance symmetry.',
    'immediateAction': 'Gaze-stabilization drills (3x30s) and suboccipital release.',
    'longTermRisk': 'Sustained upper-quarter tension if visual-cervical coupling lags.',
    'exercise': 'Neck Isometric & Chin Tuck',
  },
  'neck': {
    'label': 'Cervical Spine',
    'injuries': 'Forward Head Posture · C4-C6 Shear',
    'rootCause': 'Anterior head translation with upper-trapezius dominance.',
    'immediateAction': 'Chin tucks with overpressure (3x10) and scapular depressions.',
    'longTermRisk': 'Cervicogenic headaches and facet compression if uncorrected.',
    'exercise': 'Chin Tuck & Deep Neck Flexor Hold',
  },
  'chest': {
    'label': 'Thoracic & Pectoral Wall',
    'injuries': 'Thoracic Hypomobility · Pec Minor Shortening',
    'rootCause': 'Anterior rounded posture pulling scapulae into protraction.',
    'immediateAction': 'Foam roller thoracic extensions (2x12) + doorway pec stretch.',
    'longTermRisk': 'Limits overhead flexion and shifts load into lumbar segments.',
    'exercise': 'Thoracic Spine Extensions',
  },
  'left_shoulder': {
    'label': 'Left Shoulder Girdle',
    'injuries': 'Scapular Dyskinesis · Impingement Bias',
    'rootCause': 'Asymmetric upper trapezius tone vs weak lower trapezius.',
    'immediateAction': 'Face pulls (3x15) and wall slides with upward rotation cue.',
    'longTermRisk': 'Rotator cuff tendinopathy under high pressing volume.',
    'exercise': 'Scapular Wall Slides',
  },
  'right_shoulder': {
    'label': 'Right Shoulder Girdle',
    'injuries': 'Glenohumeral Elevation Asymmetry',
    'rootCause': 'Contralateral rib/pelvic tilt altering scapulohumeral rhythm.',
    'immediateAction': 'Banded external rotations (3x15) and prone Y-T-Ws.',
    'longTermRisk': 'Elevated subacromial impingement risk during overhead work.',
    'exercise': 'Banded External Rotation',
  },
  'lumbar': {
    'label': 'Lower Back (Lumbar)',
    'injuries': 'Lumbar Instability · Flexion / Extension Shear',
    'rootCause': 'Core bracing deficit with pelvic tilt under squatting or heavy load.',
    'immediateAction': 'Dead bug bracing (3x10) and prone cobra (3x15). Avoid rounding.',
    'longTermRisk': 'Progressive L4/L5 disc stress when paired with acute leg fatigue.',
    'exercise': 'Dead Bug Core Bracing',
  },
  'left_hip': {
    'label': 'Left Hip Complex',
    'injuries': 'Gluteus Medius Inhibition · TFL Tightness',
    'rootCause': 'Pelvic drop or lateral shift during single-leg stance.',
    'immediateAction': 'Side-lying clamshells (3x15) and hip flexor half-kneeling stretch.',
    'longTermRisk': 'Propagates valgus moment down into left knee joint line.',
    'exercise': 'Side-Lying Clamshells',
  },
  'right_hip': {
    'label': 'Right Hip Complex',
    'injuries': 'Pelvic Asymmetry · Deep External Rotator Strain',
    'rootCause': 'Compensatory hip hiking from contralateral weakness.',
    'immediateAction': 'Banded monster walks (2x15 steps) + glute bridge holds.',
    'longTermRisk': 'Chronic SI joint irritation if left unaddressed.',
    'exercise': 'Banded Glute Bridges',
  },
  'left_thigh': {
    'label': 'Left Quadriceps / Hamstrings',
    'injuries': 'Eccentric Overload · High Acute Tonnage',
    'rootCause': 'Heavy knee-dominant training paired with recovery/protein deficit.',
    'immediateAction': 'Tempo Spanish squats (3x12) + post-workout 35g protein feed.',
    'longTermRisk': 'Tendon stiffness reducing knee deceleration control.',
    'exercise': 'Slow Eccentric Step-Downs',
  },
  'right_thigh': {
    'label': 'Right Quadriceps / Hamstrings',
    'injuries': 'Posterior Chain Imbalance',
    'rootCause': 'Quad dominance masking hamstring deceleration weakness.',
    'immediateAction': 'Single-leg Romanian deadlifts (3x8/side).',
    'longTermRisk': 'Hamstring strain vulnerability during high-speed sprinting.',
    'exercise': 'Single-Leg Romanian Deadlift',
  },
  'left_knee': {
    'label': 'Left Knee',
    'injuries': 'Patellofemoral Stress · Valgus Overload',
    'rootCause': 'Quad weakness + hip abductor deficit causing medial collapse.',
    'immediateAction': 'Slow eccentric step-downs (3x10) + banded hip abduction.',
    'longTermRisk': 'Accelerated medial compartment cartilage wear within 12–18 months.',
    'exercise': 'Slow Eccentric Step-Downs',
  },
  'right_knee': {
    'label': 'Right Knee',
    'injuries': 'Moderate Valgus Stress',
    'rootCause': 'Compensatory loading from contralateral hip/ankle deficit.',
    'immediateAction': 'Clamshells (3x15) and terminal knee extensions.',
    'longTermRisk': 'Risk escalates within 3 months if asymmetry persists.',
    'exercise': 'Banded Lateral Monster Walks',
  },
  'left_shin': {
    'label': 'Left Tibia / Anterior Chain',
    'injuries': 'Medial Tibial Stress · Ankle Stiffness Compensation',
    'rootCause': 'Dorsiflexion restriction transferring shock up the tibia.',
    'immediateAction': 'Tibialis raises (3x15) and knee-to-wall ankle mobilizations.',
    'longTermRisk': 'Shin splints if running mileage spikes >15% week-over-week.',
    'exercise': 'Single-Leg Balance on Foam Pad',
  },
  'right_shin': {
    'label': 'Right Tibia / Anterior Chain',
    'injuries': 'Impact Deceleration Fatigue',
    'rootCause': 'Calf fatigue reducing shock absorption during heel strike.',
    'immediateAction': 'Eccentric calf lowers (3x12) + soleus iso holds.',
    'longTermRisk': 'Achilles & anterior tibial overload under fatigue.',
    'exercise': 'Single-Leg Calf Raise',
  },
  'left_ankle': {
    'label': 'Left Ankle / Foot',
    'injuries': 'Dorsiflexion Restriction · Inversion Instability',
    'rootCause': 'Restricted talocrural glide forcing medial knee compensation.',
    'immediateAction': 'Banded ankle dorsiflexion mobilizations + single-leg balance.',
    'longTermRisk': 'Lateral sprain recurrence and downstream knee valgus.',
    'exercise': 'Single-Leg Balance on Foam Pad',
  },
  'right_ankle': {
    'label': 'Right Ankle / Foot',
    'injuries': 'Proprioceptive Lag',
    'rootCause': 'Uneven weight distribution during closed-chain tasks.',
    'immediateAction': 'Star-excursion reach balance (3x6/direction).',
    'longTermRisk': 'Compensatory hip/lumbar rotation up the kinetic chain.',
    'exercise': 'Single-Leg Balance on Foam Pad',
  },
};

class TwinScreen extends ConsumerStatefulWidget {
  const TwinScreen({super.key});

  @override
  ConsumerState<TwinScreen> createState() => _TwinScreenState();
}

class _TwinScreenState extends ConsumerState<TwinScreen> {
  String _mode = 'active'; // active | projection
  bool _withTreatment = false;
  bool _dynamicFusion = true;
  int _projIdx = 0;
  String? _selectedZone = 'left_knee';
  Map<String, double> _baseRisks = {};
  Map<String, double> _fusedRisks = {};
  Map<String, String> _confidence = {};
  Map<String, double> _poseAngles = {};
  Map<String, dynamic> _latestScanMeta = {};
  List<dynamic> _projections = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _applySnapshot({
    required Map<String, dynamic> dash,
    required List<dynamic> proj,
    required Map<String, dynamic> deepFull,
    Map<String, dynamic>? localMeta,
  }) {
    final risks = <String, double>{};
    if (dash['zone_risks'] is Map) {
      (dash['zone_risks'] as Map).forEach((k, v) {
        if (v is num) risks[k.toString()] = v.toDouble();
      });
    } else if (localMeta?['zone_risks'] is Map) {
      (localMeta!['zone_risks'] as Map).forEach((k, v) {
        if (v is num) risks[k.toString()] = v.toDouble();
      });
    }
    final conf = <String, String>{};
    if (dash['zone_confidence'] is Map) {
      (dash['zone_confidence'] as Map).forEach((k, v) {
        conf[k.toString()] = v.toString();
      });
    }

    final poseAngles = <String, double>{};
    final deepM = deepFull['metrics'] as Map?;
    if (deepM != null) {
      void addNum(String targetKey, String metricKey) {
        final v = deepM[metricKey];
        if (v is num) poseAngles[targetKey] = v.toDouble();
      }
      addNum('Shoulder Tilt', 'shoulder_tilt_deg');
      addNum('Hip Tilt', 'hip_tilt_deg');
      addNum('Head Forward', 'head_forward_deg');
      addNum('Knee Valgus', 'knee_valgus_deg');
      addNum('Trunk Lean', 'trunk_lean_deg');
      addNum('ROM', 'rom_deg');
    }
    final avAngles = ref.read(avatarProvider).lastScanAngles;
    if (poseAngles.isEmpty && avAngles.isNotEmpty) {
      poseAngles.addAll(avAngles);
    } else if (poseAngles.isEmpty && localMeta?['angles'] is Map) {
      (localMeta!['angles'] as Map).forEach((k, v) {
        if (v is num) poseAngles[k.toString()] = v.toDouble();
      });
    }

    String? bestZone = _selectedZone;
    if (risks.isNotEmpty) {
      final sorted = risks.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
      if (sorted.first.value > 0 && (bestZone == null || (risks[bestZone] ?? 0) == 0)) {
        bestZone = sorted.first.key;
      }
    }

    setState(() {
      _baseRisks = risks;
      _fusedRisks = Map<String, double>.from(risks);
      _confidence = conf;
      _poseAngles = poseAngles;
      _latestScanMeta = {
        if (localMeta != null) ...localMeta,
        if (deepM != null) ...deepM,
      };
      _projections = proj;
      _selectedZone = bestZone;
      _loading = false;
    });
  }

  Future<void> _load({bool forceRefresh = false}) async {
    final uid = ref.read(authProvider).user?.uid ?? 'test-user';
    final api = ref.read(apiClientProvider);
    if (forceRefresh) api.resetReachability();

    // 1. Immediate SQLite cache hydration (renders 3D mesh in <30ms offline or online).
    final cachedDash = await AppDatabase.instance.getCache<Map<String, dynamic>>('dashboard_$uid');
    final cachedProj = await AppDatabase.instance.getCache<List<dynamic>>('projections_$uid') ?? <dynamic>[];
    final cachedMetrics = await AppDatabase.instance.getCache<Map<String, dynamic>>('latest_deep_metrics_$uid');
    final localMeta = await AppDatabase.instance.getCache<Map<String, dynamic>>('latest_scan_meta_$uid');

    if (mounted) {
      _applySnapshot(
        dash: cachedDash ?? const <String, dynamic>{},
        proj: cachedProj,
        deepFull: cachedMetrics != null ? {'metrics': cachedMetrics} : const <String, dynamic>{},
        localMeta: localMeta,
      );
    }

    // 2. Parallel background refresh without blocking 3D canvas render.
    try {
      final results = await Future.wait([
        api.getDashboard(uid).catchError((_) => <String, dynamic>{}),
        api.getDynamicProjections(uid).catchError((_) => <dynamic>[]),
        api.getDeepInsightsFull(uid).catchError((_) => <String, dynamic>{}),
      ]);
      final dash = results[0] as Map<String, dynamic>;
      final proj = results[1] as List<dynamic>;
      final deepFull = results[2] as Map<String, dynamic>;
      if (!mounted) return;
      if (dash.isNotEmpty || proj.isNotEmpty || deepFull.isNotEmpty) {
        _applySnapshot(
          dash: dash.isNotEmpty ? dash : (cachedDash ?? const <String, dynamic>{}),
          proj: proj.isNotEmpty ? proj : cachedProj,
          deepFull: deepFull,
          localMeta: localMeta,
        );
      }

      // Dynamic workout + nutrition load fusion (non-blocking).
      if (_baseRisks.isNotEmpty) {
        final fusionInputs = await Future.wait([
          api.getWorkouts(uid, limit: 8).catchError((_) => <dynamic>[]),
          api.getWeeklyNutrition(uid).catchError((_) => <String, dynamic>{}),
        ]);
        final workouts = fusionInputs[0] as List<dynamic>;
        final weekNut = fusionInputs[1] as Map<String, dynamic>;
        final dyn = await api.calculateDynamicRisk(
          _baseRisks.map((k, v) => MapEntry(k, v)),
          {
            'workouts': workouts,
            'nutrition': weekNut['weekly_summary'] ?? {'history': weekNut['nutrition'] ?? []},
          },
        );
        if (mounted) {
          setState(() {
            _fusedRisks = dyn.map(
              (k, v) => MapEntry(k.toString(), v is num ? v.toDouble() : (_baseRisks[k] ?? 0.0)),
            );
          });
        }
      }
    } catch (_) {
      if (mounted && _loading) setState(() => _loading = false);
    }
  }

  Map<String, double> _activeRisks() {
    if (_mode == 'projection' && _projections.isNotEmpty) {
      final frame = _projections[_projIdx.clamp(0, _projections.length - 1)] as Map;
      final src = (_withTreatment ? frame['withTreatment'] : frame['zones']) as Map?;
      if (src != null) {
        return src.map((k, v) => MapEntry(k.toString(), (v as num).toDouble()));
      }
    }
    return _dynamicFusion ? _fusedRisks : _baseRisks;
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<int>(scanRevisionProvider, (_, _) => _load(forceRefresh: true));
    ref.listen<String?>(authProvider.select((s) => s.user?.uid), (prev, next) {
      if (next != null && prev != next) _load();
    });
    final avatar = ref.watch(avatarProvider);
    final risks = _activeRisks();
    final effectivePoseAngles = _poseAngles.isNotEmpty ? _poseAngles : avatar.lastScanAngles;
    final zoneMeta = _selectedZone != null ? _kDetailedZoneMeta[_selectedZone!] : null;
    final latestTask = _latestScanMeta['task_type']?.toString() ?? avatar.lastTaskType;
    final latestSym = _latestScanMeta['bilateral_symmetry']?.toString();
    final latestGrf = _latestScanMeta['ground_reaction_force_bw']?.toString();
    final latestRom = (_poseAngles['ROM'] ?? avatar.lastScanAngles['ROM']);

    return RefreshIndicator(
      onRefresh: () => _load(forceRefresh: true),
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Row(
            children: [
              const Expanded(child: Text('3D Digital Twin', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900))),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'active', label: Text('Active')),
                  ButtonSegment(value: 'projection', label: Text('Forecast')),
                ],
                selected: {_mode},
                onSelectionChanged: (v) => setState(() => _mode = v.first),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (latestTask != null && latestTask.isNotEmpty)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: AppColors.cyan.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppColors.cyan.withValues(alpha: 0.30)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.sensors_rounded, color: AppColors.cyan, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '$latestTask · ${latestRom != null ? 'ROM ${latestRom.round()}° · ' : ''}${latestSym != null ? 'Sym $latestSym' : 'Synced'}${latestGrf != null ? ' · GRF $latestGrf' : ''}',
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.white),
                    ),
                  ),
                  TextButton(
                    onPressed: () => context.go('/capture'),
                    style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                    child: const Text('New Scan', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800)),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 10),
          if (_mode == 'projection' && _projections.isNotEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        for (var i = 0; i < _projections.length; i++)
                          ChoiceChip(
                            label: Text((_projections[i] as Map)['horizon']?.toString() ?? 'H$i', style: const TextStyle(fontSize: 11)),
                            selected: _projIdx == i,
                            onSelected: (_) => setState(() => _projIdx = i),
                          ),
                      ],
                    ),
                    SwitchListTile(
                      dense: true,
                      title: const Text('Simulate Rehab Treatment Adherence'),
                      value: _withTreatment,
                      onChanged: (v) => setState(() => _withTreatment = v),
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 6),
          if (_mode == 'active')
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Dynamic Workout & Nutrition Load Fusion', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
              subtitle: const Text('Adjusts joint risk heat using recent leg volume & protein recovery', style: TextStyle(fontSize: 11, color: AppColors.textMuted)),
              value: _dynamicFusion,
              onChanged: (v) => setState(() => _dynamicFusion = v),
            ),
          const SizedBox(height: 8),
          SizedBox(
            height: 410,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : HoloModel3DViewport(
                      riskData: risks,
                      confidenceData: _confidence,
                      poseAngles: effectivePoseAngles,
                      selectedZone: _selectedZone,
                      onZoneClick: (z) => setState(() => _selectedZone = z),
                      userHeightCm: avatar.userHeightCm ?? 178,
                      userSex: avatar.userSex,
                    ),
            ),
          ),
          const SizedBox(height: 14),
          if (_selectedZone != null)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            zoneMeta?['label'] ?? _selectedZone!.replaceAll('_', ' ').toUpperCase(),
                            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
                          ),
                        ),
                        Chip(
                          label: Text('${(risks[_selectedZone!] ?? 0).round()}% Risk'),
                          backgroundColor: AppColors.riskColor(risks[_selectedZone!] ?? 0).withValues(alpha: 0.2),
                        ),
                      ],
                    ),
                    if (zoneMeta != null) ...[
                      if (effectivePoseAngles.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          'Measured Scan Telemetry — Shoulder ${(effectivePoseAngles['Shoulder Tilt'] ?? 0).toStringAsFixed(1)}° · '
                          'Hip ${(effectivePoseAngles['Hip Tilt'] ?? 0).toStringAsFixed(1)}° · '
                          'Valgus ${(effectivePoseAngles['Knee Valgus'] ?? 0).toStringAsFixed(1)}° · '
                          'Trunk ${(effectivePoseAngles['Trunk Lean'] ?? 0).toStringAsFixed(1)}°',
                          style: const TextStyle(fontSize: 11.5, color: AppColors.cyan, fontWeight: FontWeight.w700),
                        ),
                      ],
                      const SizedBox(height: 8),
                      Text(zoneMeta['injuries']!, style: const TextStyle(color: AppColors.amber, fontWeight: FontWeight.w700, fontSize: 12)),
                      const SizedBox(height: 6),
                      Text('Root Cause: ${zoneMeta['rootCause']}', style: const TextStyle(fontSize: 13, color: AppColors.textSecondary)),
                      const SizedBox(height: 6),
                      Text('Action: ${zoneMeta['immediateAction']}', style: const TextStyle(fontSize: 13, color: AppColors.emerald)),
                      const SizedBox(height: 6),
                      Text('Trajectory: ${zoneMeta['longTermRisk']}', style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton.icon(
                            onPressed: () => context.go('/exercises'),
                            icon: const Icon(Icons.fitness_center_rounded, size: 16),
                            label: Text('Protocol: ${zoneMeta['exercise']}'),
                          ),
                          ElevatedButton.icon(
                            onPressed: () => context.go('/programs'),
                            icon: const Icon(Icons.auto_awesome_rounded, size: 16),
                            label: const Text('Rehab Plan'),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
          const SizedBox(height: 12),
          const Text('All Anatomical Risk Zones', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: kAllZoneIds.map((z) {
              final r = (risks[z] ?? 0).round();
              return ActionChip(
                label: Text('${z.replaceAll('_', ' ')}: $r%', style: const TextStyle(fontSize: 11)),
                backgroundColor: _selectedZone == z ? AppColors.cyan.withValues(alpha: 0.25) : null,
                onPressed: () => setState(() => _selectedZone = z),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }
}
