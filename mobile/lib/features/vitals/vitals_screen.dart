import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../app/theme.dart';
import '../../core/network/dio_client.dart';
import '../../core/storage/app_database.dart';
import '../../core/sync/sync_manager.dart';
import '../auth/auth_repository.dart';
import 'health_connect_service.dart';

class VitalsScreen extends ConsumerStatefulWidget {
  const VitalsScreen({super.key});

  @override
  ConsumerState<VitalsScreen> createState() => _VitalsScreenState();
}

class _VitalsScreenState extends ConsumerState<VitalsScreen> {
  Map<String, dynamic>? _latest;
  List<dynamic> _history = [];
  List<VitalReadingModel> _localReadings = [];
  bool _loading = true;
  bool _syncingHc = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool forceRefresh = false}) async {
    final uid = ref.read(authProvider).user?.uid ?? 'test-user';
    final api = ref.read(apiClientProvider);
    if (forceRefresh) api.resetReachability();

    final localFuture = AppDatabase.instance.getLocalVitals(uid);
    final cachedLatest = await api.readLocalCache<Map<String, dynamic>>('wearable_latest_$uid');
    final cachedHist = await api.readLocalCache<List<dynamic>>('wearable_history_${uid}_10');
    final localRows = await localFuture;

    if (mounted && (localRows.isNotEmpty || cachedLatest != null || cachedHist != null)) {
      setState(() {
        if (cachedLatest != null) _latest = cachedLatest;
        if (cachedHist != null) _history = cachedHist;
        _localReadings = localRows.map(VitalReadingModel.fromDb).toList();
        _loading = false;
      });
    } else if (_latest == null && mounted) {
      setState(() => _loading = true);
    }

    try {
      final results = await Future.wait([
        api.getLatestWearable(uid).catchError((_) => cachedLatest ?? <String, dynamic>{'source': 'not_synced'}),
        api.getWearableHistory(uid, limit: 10).catchError((_) => cachedHist ?? <dynamic>[]),
        AppDatabase.instance.getLocalVitals(uid),
      ]);
      if (!mounted) return;
      setState(() {
        _latest = results[0] as Map<String, dynamic>;
        _history = results[1] as List<dynamic>;
        _localReadings = (results[2] as List<Map<String, dynamic>>)
            .map(VitalReadingModel.fromDb)
            .toList();
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _runHealthConnectSync() async {
    setState(() => _syncingHc = true);
    final uid = ref.read(authProvider).user?.uid ?? 'test-user';
    final svc = HealthConnectService(ref.read(apiClientProvider), AppDatabase.instance);

    final avail = await svc.checkAvailability();
    if (!avail.available) {
      if (mounted) {
        setState(() => _syncingHc = false);
        _showInfoDialog('Health Connect Unavailable', '${avail.message}\n\nInstall Google Health Connect and sync your Realme Link / smartwatch app first.');
      }
      return;
    }

    final granted = await svc.requestPermissions();
    if (!granted) {
      if (mounted) {
        setState(() => _syncingHc = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Health Connect read permissions were not granted.')),
        );
      }
      return;
    }

    final res = await svc.syncVitals(uid);
    if (mounted) {
      setState(() => _syncingHc = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            res.success
                ? 'Synced ${res.readingsCount} readings from Health Connect!'
                : 'Health Connect sync failed: ${res.error}',
          ),
        ),
      );
      await _load();
    }
  }

  Future<void> _openManualCheckin() async {
    String selectedType = 'heart_rate';
    final valueCtrl = TextEditingController(text: '64');
    final noteCtrl = TextEditingController();
    const configs = {
      'heart_rate': ('Resting Heart Rate', 'bpm', '64'),
      'hrv': ('Heart Rate Variability (HRV)', 'ms', '68'),
      'spo2': ('Blood Oxygen (SpO2)', '%', '98'),
      'sleep': ('Total Sleep Duration', 'hrs', '7.5'),
      'steps': ('Daily Step Count', 'steps', '8500'),
      'readiness': ('Subjective Readiness', '/100', '85'),
    };

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => Padding(
          padding: EdgeInsets.fromLTRB(20, 20, 20, MediaQuery.viewInsetsOf(ctx).bottom + 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('Manual Vital Check-In', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              const SizedBox(height: 14),
              DropdownButtonFormField<String>(
                initialValue: selectedType,
                decoration: const InputDecoration(labelText: 'Vital Metric'),
                items: configs.entries
                    .map((e) => DropdownMenuItem(value: e.key, child: Text('${e.value.$1} (${e.value.$2})')))
                    .toList(),
                onChanged: (v) {
                  if (v == null) return;
                  setModalState(() {
                    selectedType = v;
                    valueCtrl.text = configs[v]!.$3;
                  });
                },
              ),
              const SizedBox(height: 12),
              TextField(
                controller: valueCtrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(labelText: 'Value (${configs[selectedType]!.$2})'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: noteCtrl,
                decoration: const InputDecoration(labelText: 'Optional Note'),
              ),
              const SizedBox(height: 16),
              ElevatedButton(
                onPressed: () async {
                  final val = double.tryParse(valueCtrl.text.trim());
                  const ranges = {
                    'heart_rate': (30.0, 220.0),
                    'hrv': (5.0, 250.0),
                    'spo2': (70.0, 100.0),
                    'sleep': (0.5, 16.0),
                    'steps': (0.0, 80000.0),
                    'readiness': (0.0, 100.0),
                  };
                  final bounds = ranges[selectedType]!;
                  if (val == null || val < bounds.$1 || val > bounds.$2) {
                    ScaffoldMessenger.of(ctx).showSnackBar(
                      SnackBar(
                        content: Text(
                          'Enter a realistic ${configs[selectedType]!.$1} between ${bounds.$1} and ${bounds.$2} ${configs[selectedType]!.$2}.',
                        ),
                      ),
                    );
                    return;
                  }
                  final uid = ref.read(authProvider).user?.uid ?? 'test-user';
                  final nowIso = DateTime.now().toIso8601String();
                  await AppDatabase.instance.saveLocalVital(
                    id: 'manual-$selectedType-${DateTime.now().millisecondsSinceEpoch}',
                    userId: uid,
                    type: selectedType,
                    value: val,
                    unit: configs[selectedType]!.$2,
                    timestamp: nowIso,
                    source: 'manual',
                    note: noteCtrl.text.trim().isEmpty ? null : noteCtrl.text.trim(),
                  );

                  final syncPayload = <String, dynamic>{'source': 'manual'};
                  if (selectedType == 'heart_rate') syncPayload['heart_rate'] = val;
                  if (selectedType == 'hrv') syncPayload['hrv'] = val;
                  if (selectedType == 'spo2') syncPayload['spo2'] = val;
                  if (selectedType == 'steps') syncPayload['steps'] = val.round();
                  if (selectedType == 'sleep') syncPayload['sleep_hours'] = val;
                  if (selectedType == 'readiness') syncPayload['readiness_score'] = val.round();

                  try {
                    await ref.read(apiClientProvider).syncWearableData(uid, syncPayload);
                  } catch (_) {
                    await ref.read(syncManagerProvider.notifier).enqueue('vitals', {
                      'userId': uid,
                      'data': syncPayload,
                    });
                  }

                  if (ctx.mounted) Navigator.pop(ctx);
                  await _load();
                },
                child: const Text('Save Vital Reading'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _importWearableCsv() async {
    final res = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['csv'],
    );
    if (res == null || res.files.single.path == null) return;
    final uid = ref.read(authProvider).user?.uid ?? 'test-user';
    try {
      final result = await ref.read(apiClientProvider).importWearableCsv(uid, File(res.files.single.path!));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Imported ${result['imported'] ?? 0} rows from ${result['source'] ?? 'CSV'}')),
        );
        await _load();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('CSV import failed: $e')));
      }
    }
  }

  void _showInfoDialog(String title, String body) {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('OK')),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hr = _latest?['heart_rate'];
    final hrv = _latest?['hrv'];
    final spo2 = _latest?['spo2'];
    final steps = _latest?['steps'];
    final sleepHrs = _latest?['sleep_hours'];
    final readiness = _latest?['readiness_score'];

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text('Vitals & Recovery Sync', style: TextStyle(fontSize: 25, fontWeight: FontWeight.w900)),
          const SizedBox(height: 4),
          const Text(
            'Android Health Connect (Realme Watch / Wearables) + manual vitals & CSV import.',
            style: TextStyle(color: AppColors.textMuted, fontSize: 13),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ElevatedButton.icon(
                onPressed: _syncingHc ? null : _runHealthConnectSync,
                style: ElevatedButton.styleFrom(backgroundColor: AppColors.emerald, foregroundColor: Colors.black),
                icon: _syncingHc
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.watch_rounded, size: 18),
                label: const Text('Sync Health Connect'),
              ),
              OutlinedButton.icon(
                onPressed: _openManualCheckin,
                icon: const Icon(Icons.edit_note_rounded, size: 18),
                label: const Text('Manual Check-In'),
              ),
              OutlinedButton.icon(
                onPressed: _importWearableCsv,
                icon: const Icon(Icons.upload_file_rounded, size: 18),
                label: const Text('Import CSV'),
              ),
            ],
          ),
          const SizedBox(height: 20),
          if (_loading)
            const Center(child: Padding(padding: EdgeInsets.all(40), child: CircularProgressIndicator()))
          else ...[
            GridView.count(
              crossAxisCount: MediaQuery.sizeOf(context).width > 640 ? 3 : 2,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              crossAxisSpacing: 10,
              mainAxisSpacing: 10,
              childAspectRatio: 1.55,
              children: [
                _VitalTile(label: 'Heart Rate', value: hr != null ? '${(hr as num).round()} bpm' : '—', icon: Icons.favorite_rounded, color: AppColors.red),
                _VitalTile(label: 'HRV', value: hrv != null ? '${(hrv as num).round()} ms' : '—', icon: Icons.timeline_rounded, color: AppColors.cyan),
                _VitalTile(label: 'SpO2', value: spo2 != null ? '${(spo2 as num).round()}%' : '—', icon: Icons.water_drop_rounded, color: AppColors.indigo),
                _VitalTile(label: 'Sleep', value: sleepHrs != null ? '${sleepHrs}h' : '—', icon: Icons.nightlight_round, color: AppColors.purple),
                _VitalTile(label: 'Steps', value: steps != null ? '$steps' : '—', icon: Icons.directions_walk_rounded, color: AppColors.emerald),
                _VitalTile(label: 'Readiness', value: readiness != null ? '$readiness/100' : '—', icon: Icons.battery_charging_full_rounded, color: AppColors.amber),
              ],
            ),
            const SizedBox(height: 18),
            if (_history.isNotEmpty)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text('Heart Rate & HRV Trend', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                          Row(
                            children: [
                              Text('● HR', style: TextStyle(color: AppColors.red, fontSize: 11, fontWeight: FontWeight.w700)),
                              SizedBox(width: 8),
                              Text('● HRV', style: TextStyle(color: AppColors.cyan, fontSize: 11, fontWeight: FontWeight.w700)),
                            ],
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      SizedBox(
                        height: 205,
                        child: LineChart(
                          LineChartData(
                            gridData: const FlGridData(show: true, drawVerticalLine: false),
                            lineTouchData: LineTouchData(
                              touchTooltipData: LineTouchTooltipData(
                                getTooltipColor: (_) => AppColors.surface,
                              ),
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
                                    if (idx < 0 || idx >= _history.length) return const SizedBox.shrink();
                                    final lbl = _history[idx]['date']?.toString() ?? 'D$idx';
                                    return Padding(
                                      padding: const EdgeInsets.only(top: 6),
                                      child: Text(lbl, style: const TextStyle(fontSize: 10, color: AppColors.textMuted)),
                                    );
                                  },
                                ),
                              ),
                            ),
                            borderData: FlBorderData(show: false),
                            lineBarsData: [
                              LineChartBarData(
                                spots: _history.asMap().entries.map((e) {
                                  final v = (e.value['heart_rate'] as num?)?.toDouble() ?? 65.0;
                                  return FlSpot(e.key.toDouble(), v);
                                }).toList(),
                                isCurved: true,
                                color: AppColors.red,
                                barWidth: 3,
                              ),
                              LineChartBarData(
                                spots: _history.asMap().entries.map((e) {
                                  final v = (e.value['hrv'] as num?)?.toDouble() ?? 55.0;
                                  return FlSpot(e.key.toDouble(), v);
                                }).toList(),
                                isCurved: true,
                                color: AppColors.cyan,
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
            const SizedBox(height: 18),
            const Text('Recent On-Device Readings', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            if (_localReadings.isEmpty)
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(18),
                  child: Text('No local readings recorded yet. Sync Health Connect or log manually.', style: TextStyle(color: AppColors.textMuted)),
                ),
              )
            else
              for (final r in _localReadings.take(12))
                Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    title: Text('${r.type.toUpperCase()} · ${r.value} ${r.unit}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                    subtitle: Text('${r.source} · ${r.timestamp}', style: const TextStyle(fontSize: 11, color: AppColors.textMuted)),
                  ),
                ),
          ],
        ],
      ),
    );
  }
}

class _VitalTile extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;
  final Color color;

  const _VitalTile({required this.label, required this.value, required this.icon, required this.color});

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(label, style: const TextStyle(fontSize: 12, color: AppColors.textMuted, fontWeight: FontWeight.w600)),
                Icon(icon, color: color, size: 18),
              ],
            ),
            Text(value, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: color)),
          ],
        ),
      ),
    );
  }
}
