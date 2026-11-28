import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../app/theme.dart';
import '../../core/network/dio_client.dart';
import '../../core/sync/sync_manager.dart';
import '../auth/auth_repository.dart';

class MentalReadinessScreen extends ConsumerStatefulWidget {
  const MentalReadinessScreen({super.key});

  @override
  ConsumerState<MentalReadinessScreen> createState() => _MentalReadinessScreenState();
}

class _MentalReadinessScreenState extends ConsumerState<MentalReadinessScreen> {
  Map<String, dynamic> _data = {};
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
    final cached = await api.readLocalCache<Map<String, dynamic>>('readiness_$uid');
    if (mounted && cached != null) {
      setState(() {
        _data = cached;
        _loading = false;
      });
    } else if (_data.isEmpty && mounted) {
      setState(() => _loading = true);
    }
    try {
      final res = await api.getReadinessSurvey(uid).catchError((_) => cached ?? <String, dynamic>{});
      if (mounted) setState(() { _data = res; _loading = false; });
    } finally {
      if (mounted && _loading) setState(() => _loading = false);
    }
  }

  Future<void> _openSurvey() async {
    double stress = 3, fatigue = 4, complaints = 2, recovery = 7, wellbeing = 7, confidence = 8;
    int tskFearExercise = 2, tskPainWorse = 2, tskUnsafe = 2, tskSerious = 2;
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setM) {
          final computedTsk = ((tskFearExercise + tskPainWorse + tskUnsafe + tskSerious) * 2.75).round().clamp(11, 44);
          return SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(20, 20, 20, MediaQuery.viewInsetsOf(ctx).bottom + 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('Daily RESTQ & TSK Readiness Survey', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                Text('Stress (${stress.round()}/10)', style: const TextStyle(fontSize: 12)),
                Slider(value: stress, max: 10, divisions: 10, onChanged: (v) => setM(() => stress = v)),
                Text('Fatigue (${fatigue.round()}/10)', style: const TextStyle(fontSize: 12)),
                Slider(value: fatigue, max: 10, divisions: 10, onChanged: (v) => setM(() => fatigue = v)),
                Text('Physical Complaints (${complaints.round()}/10)', style: const TextStyle(fontSize: 12)),
                Slider(value: complaints, max: 10, divisions: 10, onChanged: (v) => setM(() => complaints = v)),
                Text('Physical Recovery (${recovery.round()}/10)', style: const TextStyle(fontSize: 12)),
                Slider(value: recovery, max: 10, divisions: 10, onChanged: (v) => setM(() => recovery = v)),
                Text('Well-being (${wellbeing.round()}/10)', style: const TextStyle(fontSize: 12)),
                Slider(value: wellbeing, max: 10, divisions: 10, onChanged: (v) => setM(() => wellbeing = v)),
                Text('Sport Confidence (${confidence.round()}/10)', style: const TextStyle(fontSize: 12)),
                Slider(value: confidence, max: 10, divisions: 10, onChanged: (v) => setM(() => confidence = v)),
                const Divider(),
                Text('TSK-11 Fear Avoidance (Score: $computedTsk / 44)', style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.cyan)),
                const Text('1 = Strongly Disagree · 4 = Strongly Agree', style: TextStyle(fontSize: 11, color: AppColors.textMuted)),
                const SizedBox(height: 6),
                const Text('Afraid exercise might injure me:', style: TextStyle(fontSize: 12)),
                SegmentedButton<int>(
                  segments: const [ButtonSegment(value: 1, label: Text('1')), ButtonSegment(value: 2, label: Text('2')), ButtonSegment(value: 3, label: Text('3')), ButtonSegment(value: 4, label: Text('4'))],
                  selected: {tskFearExercise},
                  onSelectionChanged: (s) => setM(() => tskFearExercise = s.first),
                ),
                const SizedBox(height: 6),
                const Text('Pain would worsen with movement:', style: TextStyle(fontSize: 12)),
                SegmentedButton<int>(
                  segments: const [ButtonSegment(value: 1, label: Text('1')), ButtonSegment(value: 2, label: Text('2')), ButtonSegment(value: 3, label: Text('3')), ButtonSegment(value: 4, label: Text('4'))],
                  selected: {tskPainWorse},
                  onSelectionChanged: (s) => setM(() => tskPainWorse = s.first),
                ),
                const SizedBox(height: 6),
                const Text('Unsafe to stay physically active:', style: TextStyle(fontSize: 12)),
                SegmentedButton<int>(
                  segments: const [ButtonSegment(value: 1, label: Text('1')), ButtonSegment(value: 2, label: Text('2')), ButtonSegment(value: 3, label: Text('3')), ButtonSegment(value: 4, label: Text('4'))],
                  selected: {tskUnsafe},
                  onSelectionChanged: (s) => setM(() => tskUnsafe = s.first),
                ),
                const SizedBox(height: 6),
                const Text('Body signals something seriously wrong:', style: TextStyle(fontSize: 12)),
                SegmentedButton<int>(
                  segments: const [ButtonSegment(value: 1, label: Text('1')), ButtonSegment(value: 2, label: Text('2')), ButtonSegment(value: 3, label: Text('3')), ButtonSegment(value: 4, label: Text('4'))],
                  selected: {tskSerious},
                  onSelectionChanged: (s) => setM(() => tskSerious = s.first),
                ),
                const SizedBox(height: 14),
                ElevatedButton(
                  onPressed: () async {
                    final uid = ref.read(authProvider).user?.uid ?? 'test-user';
                    final payload = {
                      'general_stress': (stress * 10).round(),
                      'emotional_stress': (stress * 8).round(),
                      'social_stress': (stress * 6).round(),
                      'fatigue': (fatigue * 10).round(),
                      'energy_deficit': (fatigue * 8).round(),
                      'physical_complaints': (complaints * 10).round(),
                      'success': (recovery * 10).round(),
                      'social_recovery': (wellbeing * 10).round(),
                      'physical_recovery': (recovery * 10).round(),
                      'well_being': (wellbeing * 10).round(),
                      'kinesiophobia_score': computedTsk,
                      'sport_confidence_score': (confidence * 10).round(),
                    };
                    try {
                      await ref.read(apiClientProvider).submitReadinessSurvey(uid, payload);
                    } catch (_) {
                      await ref.read(syncManagerProvider.notifier).enqueue('survey', {'userId': uid, 'data': payload});
                    }
                    if (ctx.mounted) Navigator.pop(ctx);
                    await _load();
                  },
                  child: const Text('Submit RESTQ & TSK Survey'),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tsk = (_data['kinesiophobia_score'] as num?)?.toInt() ?? 0;
    final rsi = (_data['sport_confidence_score'] as num?)?.toInt() ?? 0;

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Expanded(child: Text('Mental Readiness', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900))),
            ElevatedButton(onPressed: _openSurvey, child: const Text('Take Survey')),
          ],
        ),
        const SizedBox(height: 16),
        if (_loading)
          const Center(child: CircularProgressIndicator())
        else ...[
          Row(
            children: [
              Expanded(child: Card(child: ListTile(title: const Text('TSK Fear Score'), subtitle: Text('$tsk / 44', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: AppColors.cyan))))),
              const SizedBox(width: 10),
              Expanded(child: Card(child: ListTile(title: const Text('ACL-RSI Confidence'), subtitle: Text('$rsi%', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: AppColors.emerald))))),
            ],
          ),
          const SizedBox(height: 14),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: SizedBox(
                height: 220,
                child: RadarChart(
                  RadarChartData(
                    radarBorderData: const BorderSide(color: AppColors.border),
                    gridBorderData: const BorderSide(color: AppColors.border, width: 0.7),
                    tickBorderData: const BorderSide(color: Colors.transparent),
                    ticksTextStyle: const TextStyle(color: Colors.transparent),
                    getTitle: (i, _) {
                      const labels = ['Stress', 'Fatigue', 'Complaints', 'Success', 'Recovery', 'Well-being'];
                      return RadarChartTitle(text: labels[i]);
                    },
                    dataSets: [
                      RadarDataSet(
                        fillColor: AppColors.purple.withValues(alpha: 0.28),
                        borderColor: AppColors.purple,
                        dataEntries: [
                          RadarEntry(value: ((_data['general_stress'] as num?) ?? 30).toDouble()),
                          RadarEntry(value: ((_data['fatigue'] as num?) ?? 35).toDouble()),
                          RadarEntry(value: ((_data['physical_complaints'] as num?) ?? 25).toDouble()),
                          RadarEntry(value: ((_data['success'] as num?) ?? 70).toDouble()),
                          RadarEntry(value: ((_data['physical_recovery'] as num?) ?? 75).toDouble()),
                          RadarEntry(value: ((_data['well_being'] as num?) ?? 80).toDouble()),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}
