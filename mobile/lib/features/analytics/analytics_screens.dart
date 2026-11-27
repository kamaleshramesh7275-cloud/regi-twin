import 'dart:io';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import '../../app/theme.dart';
import '../../core/network/dio_client.dart';
import '../auth/auth_repository.dart';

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

  Future<void> _load() async {
    setState(() => _loading = true);
    final uid = ref.read(authProvider).user?.uid ?? 'test-user';
    final res = await ref.read(apiClientProvider).getAnalyticsSummary(uid).catchError((_) => <String, dynamic>{});
    if (mounted) {
      setState(() {
        _summary = res;
        _loading = false;
      });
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
    final romTrend = (_summary?['rom_trend'] as List?) ??
        const [
          {'date': 'W1', 'rom': 82, 'symmetry': 74},
          {'date': 'W2', 'rom': 90, 'symmetry': 81},
          {'date': 'W3', 'rom': 98, 'symmetry': 88},
          {'date': 'W4', 'rom': 106, 'symmetry': 93},
        ];
    final painTrend = (_summary?['pain_trend'] as List?) ?? [];

    return RefreshIndicator(
      onRefresh: _load,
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
                                interval: 1,
                                getTitlesWidget: (v, _) {
                                  final idx = v.round();
                                  if (idx < 0 || idx >= romTrend.length) return const SizedBox.shrink();
                                  final lbl = (romTrend[idx] as Map)['date']?.toString() ?? 'S$idx';
                                  return Padding(
                                    padding: const EdgeInsets.only(top: 5),
                                    child: Text(lbl, style: const TextStyle(fontSize: 9.5, color: AppColors.textMuted)),
                                  );
                                },
                              ),
                            ),
                          ),
                          lineBarsData: [
                            LineChartBarData(
                              spots: romTrend.asMap().entries.map((e) => FlSpot(e.key.toDouble(), ((e.value as Map)['rom'] as num?)?.toDouble() ?? 90)).toList(),
                              color: AppColors.primary,
                              isCurved: true,
                              barWidth: 3,
                            ),
                            LineChartBarData(
                              spots: romTrend.asMap().entries.map((e) => FlSpot(e.key.toDouble(), ((e.value as Map)['symmetry'] as num?)?.toDouble() ?? 85)).toList(),
                              color: AppColors.emerald,
                              isCurved: true,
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

  Future<void> _load() async {
    final uid = ref.read(authProvider).user?.uid ?? 'test-user';
    final res = await ref.read(apiClientProvider).getSessionHistory(uid).catchError((_) => <dynamic>[]);
    if (mounted) setState(() { _sessions = res; _loading = false; });
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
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
            Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: ListTile(
                leading: const Icon(Icons.history_rounded, color: AppColors.cyan),
                title: Text((s as Map)['task_type']?.toString() ?? 'Session', style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text('${s['timestamp'] ?? ''} · ROM ${s['rom'] ?? '—'}° · Symmetry ${(((s['symmetry'] as num?) ?? 0.9) * 100).round()}%'),
              ),
            ),
      ],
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
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final uid = ref.read(authProvider).user?.uid ?? 'test-user';
    final api = ref.read(apiClientProvider);
    final letter = await api.getWeeklyLetter(uid).catchError((_) => 'Complete a capture session to generate your AI weekly briefing.');
    final deep = await api.getDeepInsights(uid).catchError((_) => 'AI Biomechanical Deep Insights require FastAPI + Groq API connectivity.');
    if (mounted) {
      setState(() {
        _weeklyLetter = letter;
        _deepInsights = deep;
        _loading = false;
      });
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
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text('AI Clinical Insights', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900)),
          const SizedBox(height: 14),
          if (_loading)
            const Center(child: Padding(padding: EdgeInsets.all(32), child: CircularProgressIndicator()))
          else ...[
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
