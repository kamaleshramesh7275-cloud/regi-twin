import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../app/theme.dart';
import '../../core/network/dio_client.dart';
import '../../core/sync/sync_manager.dart';
import '../auth/auth_repository.dart';
import '../digital_twin/holo_overlay_2d.dart';

class WorkoutStrainScreen extends ConsumerStatefulWidget {
  const WorkoutStrainScreen({super.key});

  @override
  ConsumerState<WorkoutStrainScreen> createState() => _WorkoutStrainScreenState();
}

class _WorkoutStrainScreenState extends ConsumerState<WorkoutStrainScreen> {
  double _acwr = 1.05;
  bool _isColdStart = false;
  double _readiness = 84;
  int _rpe = 7;
  String _painZone = 'lumbar';
  int _painVas = 2;
  Map<String, double> _muscleStrain = {
    'Chest': 55,
    'Back': 60,
    'Shoulders': 50,
    'Arms': 45,
    'Quads': 65,
    'Hamstrings': 55,
    'Core': 45,
  };
  List<dynamic> _painHistory = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final uid = ref.read(authProvider).user?.uid ?? 'test-user';
    final api = ref.read(apiClientProvider);
    final results = await Future.wait([
      api.getWorkoutStats(uid).catchError((_) => <String, dynamic>{}),
      api.getPainHistory(uid).catchError((_) => <dynamic>[]),
      api.getMuscleSoreness(uid).catchError((_) => <String, dynamic>{}),
    ]);
    final stats = results[0] as Map<String, dynamic>;
    final pain = results[1] as List<dynamic>;
    final sore = results[2] as Map<String, dynamic>;
    if (!mounted) return;
    setState(() {
      _acwr = (stats['acwr'] as num?)?.toDouble() ?? 1.05;
      _isColdStart = (stats['is_cold_start'] as bool?) ?? false;
      _readiness = (stats['readiness_score'] as num?)?.toDouble() ?? 84;
      if (stats['muscle_strain'] is Map) {
        final raw = stats['muscle_strain'] as Map;
        _muscleStrain = raw.map((k, v) => MapEntry(k.toString(), (v as num).toDouble()));
      }
      if (sore['zone_scores'] is Map && (sore['zone_scores'] as Map).isNotEmpty) {
        final saved = sore['zone_scores'] as Map;
        for (final entry in saved.entries) {
          final k = entry.key.toString();
          if (_muscleStrain.containsKey(k) && entry.value is num) {
            _muscleStrain[k] = ((entry.value as num).toDouble() * 10.0).clamp(0, 100);
          }
        }
      }
      if (sore['session_rpe'] is num) {
        _rpe = (sore['session_rpe'] as num).toInt().clamp(1, 10);
      }
      _painHistory = pain;
    });
  }

  Future<void> _saveSorenessMatrix() async {
    final uid = ref.read(authProvider).user?.uid ?? 'test-user';
    final zoneScores = _muscleStrain.map((k, v) => MapEntry(k, (v / 10.0).round().clamp(0, 10)));
    try {
      await ref.read(apiClientProvider).saveMuscleSoreness(
            uid,
            zoneScores: zoneScores,
            sessionRpe: _rpe,
          );
    } catch (_) {
      await ref.read(syncManagerProvider.notifier).enqueue('soreness', {
        'userId': uid,
        'zone_scores': zoneScores,
        'session_rpe': _rpe,
      });
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Muscle soreness & session RPE synced to Twin recovery score!')),
      );
      await _load();
    }
  }

  Map<String, double> _zoneHeatmapRisks() {
    final chest = _muscleStrain['Chest'] ?? 40;
    final back = _muscleStrain['Back'] ?? 40;
    final shoulders = _muscleStrain['Shoulders'] ?? 40;
    final arms = _muscleStrain['Arms'] ?? 35;
    final quads = _muscleStrain['Quads'] ?? 45;
    final hams = _muscleStrain['Hamstrings'] ?? 45;
    return {
      'chest': chest,
      'lumbar': back,
      'left_shoulder': shoulders,
      'right_shoulder': shoulders,
      'left_arm': arms,
      'right_arm': arms,
      'left_forearm': arms * 0.75,
      'right_forearm': arms * 0.75,
      'left_hip': (back + hams) / 2.0,
      'right_hip': (back + hams) / 2.0,
      'left_thigh': quads,
      'right_thigh': quads,
      'left_knee': (quads + hams) * 0.45,
      'right_knee': (quads + hams) * 0.45,
      'left_shin': hams * 0.65,
      'right_shin': hams * 0.65,
    };
  }

  (Color, String, String) _acwrMeta() {
    if (_isColdStart) return (AppColors.cyan, 'Baseline Building', 'Gathering initial 28-day training load baseline.');
    if (_acwr > 1.5) return (AppColors.red, 'Overreach Danger (>1.5)', 'High acute spike. Significant injury risk.');
    if (_acwr >= 1.3) return (AppColors.amber, 'Caution Zone (1.3–1.5)', 'Approaching fatigue threshold. Prioritize recovery.');
    if (_acwr >= 0.8) return (AppColors.emerald, 'Optimal Sweet Spot (0.8–1.3)', 'Progressive overload with low injury risk.');
    return (AppColors.cyan, 'Deload / Recovery (<0.8)', 'Below chronic capacity.');
  }

  Future<void> _submitPain() async {
    final uid = ref.read(authProvider).user?.uid ?? 'test-user';
    try {
      await ref.read(apiClientProvider).logPain(uid, _painZone, _painVas);
    } catch (_) {
      await ref.read(syncManagerProvider.notifier).enqueue('pain', {
        'userId': uid,
        'zone': _painZone,
        'score': _painVas,
      });
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Logged VAS $_painVas/10 for $_painZone')));
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final (acwrColor, acwrTitle, acwrDesc) = _acwrMeta();

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text('Muscular Strain & ACWR', style: TextStyle(fontSize: 25, fontWeight: FontWeight.w900)),
          const SizedBox(height: 14),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(acwrTitle, style: TextStyle(color: acwrColor, fontWeight: FontWeight.w800, fontSize: 15)),
                        const SizedBox(height: 4),
                        Text('ACWR: ${_acwr.toStringAsFixed(2)}', style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900)),
                        const SizedBox(height: 4),
                        Text(acwrDesc, style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
                      ],
                    ),
                  ),
                  Column(
                    children: [
                      const Text('Readiness', style: TextStyle(fontSize: 11, color: AppColors.textMuted)),
                      Text('${_readiness.round()}%', style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w900, color: AppColors.emerald)),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Muscle Soreness & Strain Matrix', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 230,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: HoloOverlay2D(
                        riskData: _zoneHeatmapRisks(),
                        selectedZone: _painZone,
                        onZoneTap: (z) => setState(() => _painZone = z),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  for (final entry in _muscleStrain.entries) ...[
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(entry.key, style: const TextStyle(fontSize: 13)),
                        Text('${entry.value.round()}%', style: TextStyle(color: AppColors.riskColor(entry.value), fontWeight: FontWeight.w700)),
                      ],
                    ),
                    Slider(
                      value: entry.value.clamp(0, 100),
                      max: 100,
                      activeColor: AppColors.riskColor(entry.value),
                      onChanged: (v) => setState(() => _muscleStrain[entry.key] = v),
                    ),
                  ],
                  const SizedBox(height: 6),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: _saveSorenessMatrix,
                      icon: const Icon(Icons.save_rounded, size: 18),
                      label: const Text('Save Soreness & Session RPE'),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Borg CR10 Session RPE: $_rpe / 10', style: const TextStyle(fontWeight: FontWeight.w800)),
                  Slider(
                    value: _rpe.toDouble(),
                    min: 1,
                    max: 10,
                    divisions: 9,
                    onChanged: (v) => setState(() => _rpe = v.round()),
                  ),
                  const Divider(),
                  const Text('Joint Pain Check-In (VAS 0–10)', style: TextStyle(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: _painZone,
                    items: const [
                      'lumbar', 'left_knee', 'right_knee', 'neck',
                      'left_shoulder', 'right_shoulder', 'left_hip', 'right_hip', 'left_ankle', 'right_ankle'
                    ].map((z) => DropdownMenuItem(value: z, child: Text(z.replaceAll('_', ' ').toUpperCase()))).toList(),
                    onChanged: (v) => setState(() => _painZone = v ?? 'lumbar'),
                  ),
                  Slider(
                    value: _painVas.toDouble(),
                    min: 0,
                    max: 10,
                    divisions: 10,
                    label: '$_painVas/10',
                    onChanged: (v) => setState(() => _painVas = v.round()),
                  ),
                  ElevatedButton(onPressed: _submitPain, child: const Text('Log Pain Check-In')),
                ],
              ),
            ),
          ),
          if (_painHistory.isNotEmpty) ...[
            const SizedBox(height: 16),
            const Text('Recent Pain Logs', style: TextStyle(fontWeight: FontWeight.w800)),
            for (final p in _painHistory.take(8))
              ListTile(
                dense: true,
                title: Text('${(p as Map)['zone']} — VAS ${p['score']}/10'),
                subtitle: Text(p['timestamp']?.toString() ?? ''),
              ),
          ],
        ],
      ),
    );
  }
}
