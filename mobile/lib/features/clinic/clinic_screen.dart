import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import '../../app/theme.dart';
import '../../core/network/dio_client.dart';
import '../auth/auth_repository.dart';

class ClinicScreen extends ConsumerStatefulWidget {
  const ClinicScreen({super.key});

  @override
  ConsumerState<ClinicScreen> createState() => _ClinicScreenState();
}

class _ClinicScreenState extends ConsumerState<ClinicScreen> {
  int _tab = 0; // 0: OCR Queue, 1: Trends, 2: Alerts, 3: Case Notes
  List<dynamic> _reports = [];
  List<dynamic> _trends = [];
  List<dynamic> _alerts = [];
  List<dynamic> _notes = [];
  Map<String, dynamic>? _activeReview;
  final _labCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();
  bool _loading = true;
  bool _uploading = false;
  bool _confirming = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool forceRefresh = false}) async {
    final uid = ref.read(authProvider).user?.uid ?? 'test-user';
    final api = ref.read(apiClientProvider);
    if (forceRefresh) api.resetReachability();

    final cachedReports = await api.readLocalCache<List<dynamic>>('clinic_reports_$uid');
    final cachedTrends = await api.readLocalCache<Map<String, dynamic>>('clinic_trends_$uid');
    final cachedAlerts = await api.readLocalCache<List<dynamic>>('clinic_alerts_$uid');
    final cachedNotes = await api.readLocalCache<List<dynamic>>('clinic_notes_$uid');
    if (mounted && (cachedReports != null || cachedTrends != null || cachedAlerts != null || cachedNotes != null)) {
      setState(() {
        if (cachedReports != null) _reports = cachedReports;
        if (cachedTrends != null) _trends = (cachedTrends['metrics'] as List?) ?? [];
        if (cachedAlerts != null) _alerts = cachedAlerts;
        if (cachedNotes != null) _notes = cachedNotes;
        _loading = false;
      });
    } else if (mounted && _reports.isEmpty && _trends.isEmpty && _notes.isEmpty) {
      setState(() => _loading = true);
    }

    try {
      final results = await Future.wait([
        api.getClinicReports(uid).catchError((_) => cachedReports ?? <dynamic>[]),
        api.getClinicMetricTrends(uid).catchError((_) => cachedTrends ?? <String, dynamic>{'metrics': <dynamic>[]}),
        api.getClinicNotifications(uid).catchError((_) => cachedAlerts ?? <dynamic>[]),
        api.getCaseNotes(uid).catchError((_) => cachedNotes ?? <dynamic>[]),
      ]);

      if (!mounted) return;
      final reports = results[0] as List<dynamic>;
      final pending = reports.cast<Map>().where((r) => r['status'] == 'pending_review').toList();

      setState(() {
        _reports = reports;
        _trends = ((results[1] as Map)['metrics'] as List?) ?? [];
        _alerts = results[2] as List<dynamic>;
        _notes = results[3] as List<dynamic>;
        if (_activeReview == null && pending.isNotEmpty) {
          _activeReview = Map<String, dynamic>.from(pending.first);
        }
        _loading = false;
      });
    } finally {
      if (mounted && _loading) setState(() => _loading = false);
    }
  }

  Future<void> _uploadFile(File file) async {
    setState(() => _uploading = true);
    final uid = ref.read(authProvider).user?.uid ?? 'test-user';
    try {
      final res = await ref.read(apiClientProvider).uploadClinicReport(
            uid,
            file,
            labName: _labCtrl.text.trim(),
          );
      if (mounted) {
        setState(() {
          _activeReview = {
            'id': res['report_id'],
            'filename': res['filename'],
            'metrics': res['parsed_metrics'] ?? [],
          };
          _uploading = false;
        });
        await _load();
      }
    } catch (e) {
      if (mounted) {
        setState(() => _uploading = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('OCR upload failed: $e')));
      }
    }
  }

  Future<void> _pickReportFile() async {
    final res = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['pdf', 'png', 'jpg', 'jpeg', 'webp'],
    );
    if (res != null && res.files.single.path != null) {
      await _uploadFile(File(res.files.single.path!));
    }
  }

  Future<void> _captureReportPhoto() async {
    final img = await ImagePicker().pickImage(source: ImageSource.camera, imageQuality: 88);
    if (img != null) {
      await _uploadFile(File(img.path));
    }
  }

  Future<void> _confirmActiveReport() async {
    if (_activeReview == null) return;
    setState(() => _confirming = true);
    final reportId = _activeReview!['id'].toString();
    final metrics = (_activeReview!['metrics'] as List? ?? []).map((m) {
      final map = Map<String, dynamic>.from(m as Map);
      return {
        'metric_key': map['metric_key'] ?? 'custom',
        'canonical_name': map['canonical_name'] ?? map['display_name'] ?? 'Metric',
        'value': (map['value'] as num?)?.toDouble() ?? 0.0,
        'unit': map['unit']?.toString() ?? '',
        'ref_low': map['ref_low'],
        'ref_high': map['ref_high'],
        'status': map['status'] ?? 'normal',
        'confidence': map['confidence'] ?? 'high',
        'confidence_score': (map['confidence_score'] as num?)?.toDouble() ?? 1.0,
      };
    }).toList();

    try {
      await ref.read(apiClientProvider).confirmClinicReport(reportId, {'confirmed_metrics': metrics});
      if (mounted) {
        setState(() {
          _activeReview = null;
          _confirming = false;
          _tab = 1;
        });
        await _load();
      }
    } catch (e) {
      if (mounted) {
        setState(() => _confirming = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Confirm failed: $e')));
      }
    }
  }

  Future<void> _addCaseNote() async {
    final text = _noteCtrl.text.trim();
    if (text.isEmpty) return;
    final uid = ref.read(authProvider).user?.uid ?? 'test-user';
    await ref.read(apiClientProvider).createCaseNote(uid, text);
    _noteCtrl.clear();
    await _load();
  }

  @override
  void dispose() {
    _labCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<String?>(authProvider.select((s) => s.user?.uid), (prev, next) {
      if (next != null && prev != next) _load();
    });
    return RefreshIndicator(
      onRefresh: () => _load(forceRefresh: true),
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text('Clinical OCR Portal', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900)),
          const SizedBox(height: 6),
          const Text('Upload lab panels for AI extraction, review metrics, and track biomarker forecasts.', style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
          const SizedBox(height: 14),
          SegmentedButton<int>(
            showSelectedIcon: false,
            style: SegmentedButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            ),
            segments: [
              const ButtonSegment(value: 0, label: Text('OCR', softWrap: false)),
              const ButtonSegment(value: 1, label: Text('Trends', softWrap: false)),
              ButtonSegment(value: 2, label: Text('Alerts (${_alerts.where((a) => a['is_read'] != true).length})', softWrap: false)),
              const ButtonSegment(value: 3, label: Text('Notes', softWrap: false)),
            ],
            selected: {_tab},
            onSelectionChanged: (v) => setState(() => _tab = v.first),
          ),
          const SizedBox(height: 16),
          if (_loading)
            const Center(child: Padding(padding: EdgeInsets.all(32), child: CircularProgressIndicator()))
          else if (_tab == 0) ...[
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: _labCtrl,
                      decoration: const InputDecoration(labelText: 'Diagnostic Lab Name (Optional)', isDense: true),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: ElevatedButton.icon(
                            onPressed: _uploading ? null : _pickReportFile,
                            icon: const Icon(Icons.upload_file_rounded, size: 18),
                            label: Text(_uploading ? 'Uploading...' : 'Upload PDF / Image'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        IconButton.filledTonal(
                          onPressed: _uploading ? null : _captureReportPhoto,
                          icon: const Icon(Icons.camera_alt_rounded),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            if (_activeReview != null) ...[
              const SizedBox(height: 14),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Review Queue: ${_activeReview!['filename']}', style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.amber)),
                      const SizedBox(height: 4),
                      const Text('Verify or edit OCR values before committing to trend analytics:', style: TextStyle(fontSize: 11, color: AppColors.textMuted)),
                      const SizedBox(height: 10),
                      for (final m in (_activeReview!['metrics'] as List? ?? []))
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Row(
                            children: [
                              Expanded(
                                flex: 3,
                                child: Text((m as Map)['canonical_name']?.toString() ?? 'Biomarker', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                              ),
                              SizedBox(
                                width: 88,
                                child: TextFormField(
                                  initialValue: '${m['value'] ?? ''}',
                                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                  decoration: InputDecoration(
                                    isDense: true,
                                    suffixText: m['unit']?.toString() ?? '',
                                  ),
                                  onChanged: (v) {
                                    final parsed = double.tryParse(v.trim());
                                    if (parsed != null) m['value'] = parsed;
                                  },
                                ),
                              ),
                            ],
                          ),
                        ),
                      const SizedBox(height: 10),
                      ElevatedButton(
                        onPressed: _confirming ? null : _confirmActiveReport,
                        child: Text(_confirming ? 'Committing...' : 'Confirm & Commit to Digital Twin'),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: 14),
            Text('Uploaded Reports (${_reports.length})', style: const TextStyle(fontWeight: FontWeight.w800)),
            for (final r in _reports)
              Card(
                margin: const EdgeInsets.only(top: 8),
                child: ListTile(
                  title: Text((r as Map)['filename']?.toString() ?? 'Report'),
                  subtitle: Text('Status: ${r['status']} · Metrics: ${r['total_metrics_found'] ?? 0}'),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline_rounded, color: AppColors.red, size: 20),
                    onPressed: () async {
                      try {
                        await ref.read(apiClientProvider).deleteClinicReport(r['id'].toString());
                        await _load();
                      } catch (_) {}
                    },
                  ),
                  onTap: () => setState(() => _activeReview = Map<String, dynamic>.from(r)),
                ),
              ),
          ] else if (_tab == 1) ...[
            if (_trends.isEmpty)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    children: [
                      const Text('No confirmed lab biomarker trends yet.'),
                      const SizedBox(height: 10),
                      ElevatedButton(
                        onPressed: () async {
                          final uid = ref.read(authProvider).user?.uid ?? 'test-user';
                          await ref.read(apiClientProvider).seedClinicDemo(uid);
                          await _load();
                        },
                        child: const Text('Seed Demo Lab Panel'),
                      ),
                    ],
                  ),
                ),
              )
            else
              for (final item in _trends)
                _buildTrendCard(item as Map),
          ] else if (_tab == 2) ...[
            if (_alerts.isEmpty)
              const Card(child: Padding(padding: EdgeInsets.all(20), child: Text('All biomarkers within expected trajectory.')))
            else
              for (final a in _alerts)
                Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  child: ListTile(
                    leading: const Icon(Icons.notifications_active_rounded, color: AppColors.amber),
                    title: Text((a as Map)['title']?.toString() ?? 'Alert', style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text('${a['message'] ?? ''}\n${a['disclaimer'] ?? ''}', style: const TextStyle(fontSize: 12)),
                    trailing: a['is_read'] == true
                        ? null
                        : TextButton(
                            onPressed: () async {
                              await ref.read(apiClientProvider).markClinicNotificationRead(a['id']);
                              await _load();
                            },
                            child: const Text('Read'),
                          ),
                  ),
                ),
          ] else ...[
            Row(
              children: [
                Expanded(child: TextField(controller: _noteCtrl, decoration: const InputDecoration(hintText: 'Add clinical case note...'))),
                const SizedBox(width: 8),
                ElevatedButton(onPressed: _addCaseNote, child: const Text('Save')),
              ],
            ),
            const SizedBox(height: 12),
            for (final n in _notes)
              Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: ListTile(
                  title: Text((n as Map)['note']?.toString() ?? ''),
                  subtitle: Text(n['timestamp']?.toString() ?? ''),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildTrendCard(Map item) {
    final history = (item['history'] as List?) ?? [];
    final pred = (item['prediction'] as Map?) ?? {};
    final forecastPts = (pred['forecast_points'] as List?) ?? [];
    final refLow = (item['ref_low'] as num?)?.toDouble();
    final refHigh = (item['ref_high'] as num?)?.toDouble();

    final histSpots = history
        .asMap()
        .entries
        .map((e) => FlSpot(e.key.toDouble(), ((e.value as Map)['value'] as num).toDouble()))
        .toList();

    final forecastSpots = <FlSpot>[
      if (histSpots.isNotEmpty) histSpots.last,
      for (var i = 0; i < forecastPts.length; i++)
        FlSpot(
          (histSpots.length + i).toDouble(),
          ((forecastPts[i] as Map)['projected_value'] as num?)?.toDouble() ??
              (histSpots.isNotEmpty ? histSpots.last.y : 0.0),
        ),
    ];

    final allLabels = [
      for (final h in history) ((h as Map)['date']?.toString() ?? ''),
      for (final f in forecastPts) '+${(f as Map)['days_ahead'] ?? ''}d',
    ];

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(item['canonical_name']?.toString() ?? 'Metric', style: const TextStyle(fontWeight: FontWeight.w800)),
                ),
                Text('${item['latest_value'] ?? '—'} ${item['unit'] ?? ''}', style: const TextStyle(color: AppColors.cyan, fontWeight: FontWeight.w900)),
              ],
            ),
            if (refLow != null || refHigh != null || pred['trend_direction'] != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'Ref: ${refLow ?? '–'}–${refHigh ?? '–'} ${item['unit'] ?? ''} · Trend: ${pred['trend_direction'] ?? 'stable'}',
                  style: const TextStyle(fontSize: 11, color: AppColors.textMuted),
                ),
              ),
            const SizedBox(height: 12),
            SizedBox(
              height: 155,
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
                        getTitlesWidget: (v, _) => Text('${v.round()}', style: const TextStyle(fontSize: 10, color: AppColors.textMuted)),
                      ),
                    ),
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        interval: 1,
                        getTitlesWidget: (v, _) {
                          final idx = v.round();
                          if (idx < 0 || idx >= allLabels.length) return const SizedBox.shrink();
                          final raw = allLabels[idx];
                          final shortLbl = raw.length >= 10 ? raw.substring(5) : raw;
                          return Padding(
                            padding: const EdgeInsets.only(top: 5),
                            child: Text(shortLbl, style: const TextStyle(fontSize: 9, color: AppColors.textMuted)),
                          );
                        },
                      ),
                    ),
                  ),
                  lineBarsData: [
                    LineChartBarData(
                      spots: histSpots,
                      color: AppColors.cyan,
                      isCurved: true,
                      barWidth: 3,
                    ),
                    if (forecastSpots.length >= 2)
                      LineChartBarData(
                        spots: forecastSpots,
                        color: AppColors.amber,
                        dashArray: const [6, 4],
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
    );
  }
}
