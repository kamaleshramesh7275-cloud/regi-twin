import 'dart:io';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import '../../app/theme.dart';
import '../../core/network/dio_client.dart';
import '../auth/auth_repository.dart';
import '../digital_twin/avatar_provider.dart';

class AnalyticsScreen extends ConsumerStatefulWidget {
  const AnalyticsScreen({super.key});

  @override
  ConsumerState<AnalyticsScreen> createState() => _AnalyticsScreenState();
}

class _AnalyticsScreenState extends ConsumerState<AnalyticsScreen> {
  Map<String, dynamic>? _summary;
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

    final cached = await api.readLocalCache<Map<String, dynamic>>('analytics_summary_$uid');
    if (mounted && cached != null) {
      setState(() {
        _summary = cached;
        _loading = false;
      });
    } else if (_summary == null && mounted) {
      setState(() => _loading = true);
    }

    try {
      final res = await api.getAnalyticsSummary(uid).catchError((_) => cached ?? <String, dynamic>{});
      if (mounted) {
        setState(() {
          _summary = res;
          _loading = false;
        });
      }
    } finally {
      if (mounted && _loading) setState(() => _loading = false);
    }
  }

  Future<void> _sharePdfReport() async {
    final uid = ref.read(authProvider).user?.uid ?? 'test-user';
    try {
      final bytes = await ref.read(apiClientProvider).downloadClinicalReportPdf(uid);
      if (bytes.length < 8) {
        throw Exception('Empty PDF response received');
      }
      final dir = await getTemporaryDirectory();
      final f = File('${dir.path}/PhysioTwin_Clinical_Report.pdf');
      await f.writeAsBytes(bytes);
      await Share.shareXFiles([XFile(f.path)], text: 'PhysioTwin Biomechanical Clinical Report');
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('PDF download failed: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<int>(scanRevisionProvider, (_, _) => _load(forceRefresh: true));
    ref.listen<String?>(authProvider.select((s) => s.user?.uid), (prev, next) {
      if (next != null && prev != next) _load();
    });
    final romTrend = (_summary?['rom_trend'] as List?) ?? const [];
    final painTrend = (_summary?['pain_trend'] as List?) ?? const [];

    double pct(num? raw) {
      if (raw == null) return 0.0;
      final v = raw.toDouble();
      return v <= 1.0 ? v * 100.0 : v;
    }

    return RefreshIndicator(
      onRefresh: () => _load(forceRefresh: true),
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Row(
            children: [
              const Expanded(
                child: Text('Biomechanical Analytics', style: TextStyle(fontSize: 23, fontWeight: FontWeight.w900)),
              ),
              const SizedBox(width: 10),
              OutlinedButton.icon(
                onPressed: _sharePdfReport,
                icon: const Icon(Icons.picture_as_pdf_rounded, size: 17),
                label: const Text('PDF Report'),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (_loading)
            const Center(child: Padding(padding: EdgeInsets.all(32), child: CircularProgressIndicator()))
          else ...[
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(child: Text('Range of Motion & Symmetry Trend', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15))),
                        Row(
                          children: [
                            Text('● ROM', style: TextStyle(color: AppColors.primary, fontSize: 11, fontWeight: FontWeight.w700)),
                            SizedBox(width: 8),
                            Text('● Sym', style: TextStyle(color: AppColors.emerald, fontSize: 11, fontWeight: FontWeight.w700)),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    if (romTrend.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 28),
                        child: Center(
                          child: Text(
                            'No scans captured yet. Complete a Pose Capture scan to see real ROM & symmetry trajectories.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: AppColors.textMuted, fontSize: 13),
                          ),
                        ),
                      )
                    else
                      SizedBox(
                        height: 210,
                        child: LineChart(
                          LineChartData(
                            borderData: FlBorderData(show: false),
                            gridData: const FlGridData(show: true, drawVerticalLine: false),
                            lineTouchData: LineTouchData(
                              touchTooltipData: LineTouchTooltipData(getTooltipColor: (_) => AppColors.surface),
                            ),
                            titlesData: FlTitlesData(
                              topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                              rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                              leftTitles: AxisTitles(
                                sideTitles: SideTitles(
                                  showTitles: true,
                                  reservedSize: 34,
                                  getTitlesWidget: (v, _) => Text('${v.round()}', style: const TextStyle(fontSize: 10, color: AppColors.textMuted)),
                                ),
                              ),
                              bottomTitles: AxisTitles(
                                sideTitles: SideTitles(
                                  showTitles: true,
                                  interval: (romTrend.length / 4).ceilToDouble().clamp(1, 30),
                                  getTitlesWidget: (v, _) {
                                    final idx = v.round();
                                    if (idx < 0 || idx >= romTrend.length) return const SizedBox.shrink();
                                    final lbl = (romTrend[idx] as Map)['date']?.toString() ?? 'S${idx + 1}';
                                    return Padding(
                                      padding: const EdgeInsets.only(top: 5),
                                      child: Text(lbl.split(' ').first, style: const TextStyle(fontSize: 9.5, color: AppColors.textMuted)),
                                    );
                                  },
                                ),
                              ),
                            ),
                            lineBarsData: [
                              LineChartBarData(
                                spots: romTrend.asMap().entries.map((e) => FlSpot(e.key.toDouble(), ((e.value as Map)['rom'] as num?)?.toDouble() ?? 0)).toList(),
                                color: AppColors.primary,
                                isCurved: romTrend.length > 1,
                                barWidth: 3,
                              ),
                              LineChartBarData(
                                spots: romTrend.asMap().entries.map((e) => FlSpot(e.key.toDouble(), pct((e.value as Map)['symmetry'] as num?))).toList(),
                                color: AppColors.emerald,
                                isCurved: romTrend.length > 1,
                                barWidth: 2.5,
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Pain Score Trend', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                    const SizedBox(height: 12),
                    if (painTrend.isEmpty)
                      const Text('No pain logs recorded yet. Log VAS check-ins in Workout Strain.', style: TextStyle(color: AppColors.textMuted, fontSize: 13))
                    else
                      SizedBox(
                        height: 160,
                        child: BarChart(
                          BarChartData(
                            borderData: FlBorderData(show: false),
                            gridData: const FlGridData(show: false),
                            titlesData: const FlTitlesData(show: false),
                            barGroups: painTrend.asMap().entries.map((e) {
                              final score = ((e.value as Map)['score'] as num?)?.toDouble() ?? 0;
                              return BarChartGroupData(
                                x: e.key,
                                barRods: [BarChartRodData(toY: score, color: AppColors.red, width: 14, borderRadius: BorderRadius.circular(4))],
                              );
                            }).toList(),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class TimelineScreen extends ConsumerStatefulWidget {
  const TimelineScreen({super.key});

  @override
  ConsumerState<TimelineScreen> createState() => _TimelineScreenState();
}

class _TimelineScreenState extends ConsumerState<TimelineScreen> {
  List<dynamic> _sessions = [];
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
    }
    try {
      final res = await api.getSessionHistory(uid).catchError((_) => cached ?? <dynamic>[]);
      if (mounted) setState(() { _sessions = res; _loading = false; });
    } finally {
      if (mounted && _loading) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<int>(scanRevisionProvider, (_, _) => _load(forceRefresh: true));
    ref.listen<String?>(authProvider.select((s) => s.user?.uid), (prev, next) {
      if (next != null && prev != next) _load();
    });
    return RefreshIndicator(
      onRefresh: () => _load(forceRefresh: true),
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text('Assessment Timeline', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900)),
          const SizedBox(height: 14),
          if (_loading)
            const Center(child: CircularProgressIndicator())
          else if (_sessions.isEmpty)
            const Card(child: Padding(padding: EdgeInsets.all(20), child: Text('No movement sessions logged yet.')))
          else
            for (final s in _sessions)
              Builder(builder: (_) {
                final symRaw = ((s as Map)['symmetry'] as num?)?.toDouble() ?? 0.9;
                final symPct = symRaw <= 1.0 ? (symRaw * 100).round() : symRaw.round();
                return Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  child: ListTile(
                    leading: const Icon(Icons.history_rounded, color: AppColors.cyan),
                    title: Text(s['task_type']?.toString() ?? 'Session', style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text('${s['timestamp'] ?? ''} · ROM ${s['rom'] ?? '—'}° · Symmetry $symPct%'),
                  ),
                );
              }),
        ],
      ),
    );
  }
}

class InsightsScreen extends ConsumerStatefulWidget {
  const InsightsScreen({super.key});

  @override
  ConsumerState<InsightsScreen> createState() => _InsightsScreenState();
}

class _InsightsScreenState extends ConsumerState<InsightsScreen> {
  String _weeklyLetter = '';
  String _deepInsights = '';
  Map<String, dynamic> _metrics = {};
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

    final cachedLetter = await api.readLocalCache<String>('weekly_letter_$uid');
    final cachedDeep = await api.readLocalCache<String>('deep_insights_$uid');
    final cachedMetrics = await api.readLocalCache<Map<String, dynamic>>('latest_deep_metrics_$uid');
    if (mounted && (cachedLetter != null || cachedDeep != null || cachedMetrics != null)) {
      setState(() {
        if (cachedLetter != null && cachedLetter.isNotEmpty) _weeklyLetter = cachedLetter;
        if (cachedDeep != null && cachedDeep.isNotEmpty) _deepInsights = cachedDeep;
        if (cachedMetrics != null) _metrics = cachedMetrics;
        _loading = false;
      });
    } else if (mounted && _deepInsights.isEmpty && _weeklyLetter.isEmpty) {
      setState(() => _loading = true);
    }

    try {
      final results = await Future.wait([
        api.getWeeklyLetter(uid).catchError((_) => cachedLetter ?? 'Complete a capture session to generate your AI weekly briefing.'),
        api.getDeepInsightsFull(uid).catchError((_) => <String, dynamic>{
              'insights': cachedDeep ?? 'Complete a live or gallery capture session to unlock deep biomechanical insights.',
              if (cachedMetrics != null) 'metrics': cachedMetrics,
            }),
      ]);
      final letter = results[0] as String;
      final deepFull = results[1] as Map<String, dynamic>;
      if (mounted) {
        setState(() {
          _weeklyLetter = letter;
          _deepInsights = deepFull['insights']?.toString() ?? '';
          _metrics = deepFull['metrics'] is Map ? Map<String, dynamic>.from(deepFull['metrics'] as Map) : {};
          _loading = false;
        });
      }
    } finally {
      if (mounted && _loading) setState(() => _loading = false);
    }
  }

  String _formatClinicalText(String raw) {
    return raw
        .replaceAll(RegExp(r'^#{1,4}\s*', multiLine: true), '')
        .replaceAll('**', '')
        .replaceAll(RegExp(r'^---+$', multiLine: true), '')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<int>(scanRevisionProvider, (_, _) => _load(forceRefresh: true));
    ref.listen<String?>(authProvider.select((s) => s.user?.uid), (prev, next) {
      if (next != null && prev != next) _load();
    });
    return RefreshIndicator(
      onRefresh: () => _load(forceRefresh: true),
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text('AI Clinical Insights', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900)),
          const SizedBox(height: 14),
          if (_loading)
            const Center(child: Padding(padding: EdgeInsets.all(32), child: CircularProgressIndicator()))
          else ...[
            if (_metrics.isNotEmpty) ...[
              GridView.count(
                crossAxisCount: 2,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                crossAxisSpacing: 10,
                mainAxisSpacing: 10,
                childAspectRatio: 1.9,
                children: [
                  _TelemetryTile(label: 'Bilateral Symmetry', value: '${_metrics['bilateral_symmetry'] ?? '—'}', color: AppColors.emerald),
                  _TelemetryTile(label: 'Ground Reaction', value: '${_metrics['ground_reaction_force_bw'] ?? '—'}', color: AppColors.cyan),
                  _TelemetryTile(label: 'Spine L4-L5 Flex', value: '${_metrics['spine_lumbar_flexion'] ?? '—'}', color: AppColors.purple),
                  _TelemetryTile(label: 'Valgus Velocity', value: '${_metrics['valgus_velocity'] ?? '—'}', color: AppColors.amber),
                  _TelemetryTile(label: 'Angular Accel', value: '${_metrics['angular_acceleration'] ?? '—'}', color: AppColors.primary),
                  _TelemetryTile(label: 'Form Fatigue Decay', value: '${_metrics['reps_decay'] ?? '—'}', color: AppColors.orange),
                ],
              ),
              const SizedBox(height: 14),
            ],
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Weekly Capability Briefing', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: AppColors.cyan)),
                    const SizedBox(height: 8),
                    Text(_formatClinicalText(_weeklyLetter), style: const TextStyle(height: 1.5, color: AppColors.textSecondary)),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Biomechanical Deep Report', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: AppColors.emerald)),
                    const SizedBox(height: 8),
                    Text(_formatClinicalText(_deepInsights), style: const TextStyle(height: 1.5, color: AppColors.textSecondary)),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _TelemetryTile extends StatelessWidget {
  final String label;
  final String value;
  final Color color;

  const _TelemetryTile({required this.label, required this.value, required this.color});

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 10.5, color: AppColors.textMuted, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: color)),
          ],
        ),
      ),
    );
  }
}
