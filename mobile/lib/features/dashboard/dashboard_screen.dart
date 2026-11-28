import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../app/theme.dart';
import '../../core/network/dio_client.dart';
import '../auth/auth_repository.dart';
import '../digital_twin/avatar_provider.dart';
import 'chat_interface.dart';
import 'simulator_panel.dart';

class DashboardScreen extends ConsumerStatefulWidget {
  final bool demoMode;

  const DashboardScreen({super.key, this.demoMode = false});

  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen> {
  Map<String, dynamic>? _data;
  Map<String, dynamic>? _injuryRisk;
  (double, double)? _simOverride;
  int _rightTab = 0; // 0: Chat, 1: Simulate
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool forceRefresh = false}) async {
    if (widget.demoMode) {
      setState(() {
        _data = {
          'mobility': 88.0,
          'stability': 76.0,
          'quality': 92.0,
          'cardio': 82.0,
          'recovery': 95.0,
          'reserve': 60.0,
          'confidence': 'High',
          'change_point_alert': 'Left knee varus increased by 4% during descent phase.',
          'trend_data': [
            {'name': 'W1', 'mobility': 78, 'stability': 65},
            {'name': 'W2', 'mobility': 80, 'stability': 62},
            {'name': 'W3', 'mobility': 83, 'stability': 58},
            {'name': 'W4', 'mobility': 88, 'stability': 76},
          ],
        };
        _injuryRisk = {
          'risk_score': 28,
          'risk_level': 'Low',
          'recommendation': 'Training load is well-managed. Proceed with planned program.',
        };
        _loading = false;
      });
      return;
    }

    final uid = ref.read(authProvider).user?.uid ?? 'test-user';
    final api = ref.read(apiClientProvider);
    if (forceRefresh) {
      api.resetReachability();
    }

    // Hydrate cached SQLite snapshot immediately so offline / returning views open without spinning.
    final cachedDash = await api.readLocalCache<Map<String, dynamic>>('dashboard_$uid');
    final cachedRisk = await api.readLocalCache<Map<String, dynamic>>('injury_risk_$uid');
    if (mounted && cachedDash != null) {
      setState(() {
        _data = cachedDash;
        _injuryRisk = cachedRisk;
        _loading = false;
      });
    } else if (_data == null && mounted) {
      setState(() => _loading = true);
    }

    try {
      final results = await Future.wait([
        api.getDashboard(uid),
        api.getInjuryRisk(uid).catchError((_) => <String, dynamic>{}),
      ]);
      final dash = results[0];
      final risk = results[1];
      if (mounted) {
        setState(() {
          _data = dash;
          if (risk.isNotEmpty) _injuryRisk = risk;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _data ??= {
            'mobility': 0.0,
            'stability': 0.0,
            'quality': 0.0,
            'cardio': 0.0,
            'recovery': 0.0,
            'reserve': 0.0,
            'confidence': 'None',
            'trend_data': [],
          };
          _loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<int>(scanRevisionProvider, (_, _) => _load(forceRefresh: true));
    ref.listen<String?>(authProvider.select((s) => s.user?.uid), (prev, next) {
      if (next != null && prev != next) _load();
    });
    if (_loading || _data == null) {
      return const Center(child: CircularProgressIndicator());
    }

    final mobility = (_data!['mobility'] as num?)?.toDouble() ?? 0;
    final stability = (_data!['stability'] as num?)?.toDouble() ?? 0;
    final quality = (_data!['quality'] as num?)?.toDouble() ?? 0;
    final cardio = (_data!['cardio'] as num?)?.toDouble() ?? 0;
    final recovery = _simOverride?.$2 ?? ((_data!['recovery'] as num?)?.toDouble() ?? 0);
    final reserve = _simOverride?.$1 ?? ((_data!['reserve'] as num?)?.toDouble() ?? 0);
    final alert = _data!['change_point_alert']?.toString();
    final trend = (_data!['trend_data'] as List?) ?? [];

    return RefreshIndicator(
      onRefresh: () => _load(forceRefresh: true),
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.demoMode ? 'Demo Twin Overview' : 'Digital Twin Overview',
                      style: const TextStyle(fontSize: 25, fontWeight: FontWeight.w900),
                    ),
                    Text(
                      'Confidence: ${_data!['confidence'] ?? 'Medium'} · Native Flutter Twin',
                      style: const TextStyle(color: AppColors.textMuted, fontSize: 12),
                    ),
                  ],
                ),
              ),
              ElevatedButton.icon(
                onPressed: () => context.go('/capture'),
                icon: const Icon(Icons.camera_alt_rounded, size: 17),
                label: const Text('Capture'),
              ),
            ],
          ),
          if (alert != null && alert.isNotEmpty) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.amber.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.amber.withValues(alpha: 0.45)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.warning_amber_rounded, color: AppColors.amber),
                  const SizedBox(width: 10),
                  Expanded(child: Text(alert, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600))),
                ],
              ),
            ),
          ],
          const SizedBox(height: 16),
          GridView.count(
            crossAxisCount: MediaQuery.sizeOf(context).width > 640 ? 3 : 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            crossAxisSpacing: 10,
            mainAxisSpacing: 10,
            childAspectRatio: 1.65,
            children: [
              _ScoreCard(label: 'Mobility', value: mobility, color: AppColors.cyan),
              _ScoreCard(label: 'Stability', value: stability, color: AppColors.purple),
              _ScoreCard(label: 'Quality', value: quality, color: AppColors.emerald),
              _ScoreCard(label: 'Cardio', value: cardio, color: AppColors.orange),
              _ScoreCard(label: 'Recovery', value: recovery, color: AppColors.emerald),
              _ScoreCard(label: 'Reserve', value: reserve, color: AppColors.primary),
            ],
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Holistic Capability Fingerprint', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                  const SizedBox(height: 12),
                  Padding(
                    padding: const EdgeInsets.only(top: 6, bottom: 12),
                    child: SizedBox(
                      height: 242,
                    child: RadarChart(
                      RadarChartData(
                        radarShape: RadarShape.polygon,
                        tickCount: 4,
                        ticksTextStyle: const TextStyle(fontSize: 9, color: Colors.transparent),
                        radarBorderData: const BorderSide(color: AppColors.border),
                        gridBorderData: const BorderSide(color: AppColors.border, width: 0.8),
                        tickBorderData: const BorderSide(color: Colors.transparent),
                        getTitle: (idx, _) {
                          const titles = ['Mobility', 'Stability', 'Quality', 'Cardio', 'Recovery', 'Reserve'];
                          return RadarChartTitle(text: titles[idx]);
                        },
                        dataSets: [
                          RadarDataSet(
                            fillColor: AppColors.cyan.withValues(alpha: 0.25),
                            borderColor: AppColors.cyan,
                            borderWidth: 2.5,
                            dataEntries: [
                              RadarEntry(value: mobility),
                              RadarEntry(value: stability),
                              RadarEntry(value: quality),
                              RadarEntry(value: cardio),
                              RadarEntry(value: recovery),
                              RadarEntry(value: reserve),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  ),
                ],
              ),
            ),
          ),
          if (trend.isNotEmpty) ...[
            const SizedBox(height: 14),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Mobility & Stability Trend', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 160,
                      child: LineChart(
                        LineChartData(
                          borderData: FlBorderData(show: false),
                          gridData: const FlGridData(show: true, drawVerticalLine: false),
                          titlesData: const FlTitlesData(show: false),
                          lineBarsData: [
                            LineChartBarData(
                              spots: trend.asMap().entries.map((e) => FlSpot(e.key.toDouble(), ((e.value as Map)['mobility'] as num?)?.toDouble() ?? 75)).toList(),
                              color: AppColors.cyan,
                              isCurved: true,
                              barWidth: 3,
                            ),
                            LineChartBarData(
                              spots: trend.asMap().entries.map((e) => FlSpot(e.key.toDouble(), ((e.value as Map)['stability'] as num?)?.toDouble() ?? 70)).toList(),
                              color: AppColors.purple,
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
          ],
          if (_injuryRisk != null) ...[
            const SizedBox(height: 14),
            Card(
              child: ListTile(
                leading: const CircleAvatar(backgroundColor: AppColors.cardMuted, child: Icon(Icons.shield_rounded, color: AppColors.emerald)),
                title: Text('7-Day Injury Risk: ${_injuryRisk!['risk_score'] ?? 0}% (${_injuryRisk!['risk_level'] ?? 'Low'})', style: const TextStyle(fontWeight: FontWeight.w800)),
                subtitle: Text(_injuryRisk!['recommendation']?.toString() ?? '', style: const TextStyle(fontSize: 12)),
              ),
            ),
          ],
          const SizedBox(height: 14),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  SegmentedButton<int>(
                    segments: const [
                      ButtonSegment(value: 0, label: Text('Twin Chat')),
                      ButtonSegment(value: 1, label: Text('What-If Simulator')),
                    ],
                    selected: {_rightTab},
                    onSelectionChanged: (v) {
                      setState(() {
                        _rightTab = v.first;
                        if (_rightTab == 0) _simOverride = null;
                      });
                    },
                  ),
                  const SizedBox(height: 14),
                  if (_rightTab == 0)
                    const ChatInterfaceWidget()
                  else
                    SimulatorPanelWidget(
                      currentReserve: reserve,
                      currentRecovery: recovery,
                      onSimulate: (res, rec) => setState(() => _simOverride = (res, rec)),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ScoreCard extends StatelessWidget {
  final String label;
  final double value;
  final Color color;

  const _ScoreCard({required this.label, required this.value, required this.color});

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: const TextStyle(fontSize: 12, color: AppColors.textMuted, fontWeight: FontWeight.w600)),
            Text('${value.toStringAsFixed(1)}%', style: TextStyle(fontSize: 23, fontWeight: FontWeight.w900, color: color)),
          ],
        ),
      ),
    );
  }
}
