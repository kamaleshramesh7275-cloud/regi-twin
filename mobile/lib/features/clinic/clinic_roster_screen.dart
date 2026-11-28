import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../app/theme.dart';
import '../../core/network/dio_client.dart';

class ClinicRosterScreen extends ConsumerStatefulWidget {
  const ClinicRosterScreen({super.key});

  @override
  ConsumerState<ClinicRosterScreen> createState() => _ClinicRosterScreenState();
}

class _ClinicRosterScreenState extends ConsumerState<ClinicRosterScreen> {
  List<dynamic> _roster = [];
  Map<String, dynamic>? _selectedDetail;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool forceRefresh = false}) async {
    final api = ref.read(apiClientProvider);
    if (forceRefresh) api.resetReachability();
    final cached = await api.readLocalCache<List<dynamic>>('clinic_roster');
    if (mounted && cached != null) {
      setState(() {
        _roster = cached;
        _loading = false;
      });
    } else if (_roster.isEmpty && mounted) {
      setState(() => _loading = true);
    }
    try {
      final res = await api.getClinicRoster().catchError((_) => cached ?? <dynamic>[]);
      if (mounted) setState(() { _roster = res; _loading = false; });
    } finally {
      if (mounted && _loading) setState(() => _loading = false);
    }
  }

  Future<void> _openPatient(String userId) async {
    final detail = await ref.read(apiClientProvider).getPatientSummary(userId).catchError((_) => <String, dynamic>{});
    if (mounted) setState(() => _selectedDetail = detail);
  }

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: () => _load(forceRefresh: true),
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text('Therapist Clinic Roster', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900)),
          const SizedBox(height: 12),
          if (_loading)
            const Center(child: CircularProgressIndicator())
          else if (_roster.isEmpty)
            const Card(child: Padding(padding: EdgeInsets.all(20), child: Text('No patients found in clinic roster.')))
          else
            for (final p in _roster)
              Card(
                margin: const EdgeInsets.only(bottom: 10),
                child: ListTile(
                  leading: const CircleAvatar(backgroundColor: AppColors.cardMuted, child: Icon(Icons.person, color: AppColors.cyan)),
                  title: Text((p as Map)['email']?.toString() ?? p['user_id'].toString(), style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text('Mode: ${p['mode'] ?? 'General'} · Risk: ${p['risk_level'] ?? 'Low'}'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _openPatient(p['user_id'].toString()),
                ),
              ),
          if (_selectedDetail != null && _selectedDetail!.isNotEmpty) ...[
            const SizedBox(height: 16),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Patient Dossier: ${(_selectedDetail!['user'] as Map?)?['email'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                    const SizedBox(height: 6),
                    Text(
                      'Mode: ${(_selectedDetail!['user'] as Map?)?['mode'] ?? '—'} · Age: ${(_selectedDetail!['user'] as Map?)?['age'] ?? '—'}',
                      style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                    ),
                    const SizedBox(height: 10),
                    Builder(
                      builder: (_) {
                        final risk = (_selectedDetail!['injury_risk'] as Map?) ?? {};
                        final capHist = (_selectedDetail!['capability_history'] as List?) ?? [];
                        final latestCap = capHist.isNotEmpty ? (capHist.first as Map) : null;
                        final painLogs = (_selectedDetail!['pain_logs'] as List?) ?? [];
                        final notes = (_selectedDetail!['case_notes'] as List?) ?? [];
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                Chip(
                                  label: Text('Risk: ${risk['risk_score'] ?? 0}% (${risk['risk_level'] ?? 'Low'})'),
                                  backgroundColor: AppColors.riskColor((risk['risk_score'] as num?)?.toDouble() ?? 0).withValues(alpha: 0.2),
                                ),
                                if (latestCap != null)
                                  Chip(label: Text('Mobility ${(latestCap['mobility'] as num?)?.round() ?? 0}% · Stability ${(latestCap['stability'] as num?)?.round() ?? 0}%')),
                              ],
                            ),
                            if (painLogs.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              const Text('Recent Pain Reports', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                              for (final pl in painLogs.take(4))
                                Text('• ${(pl as Map)['zone']} (${pl['score']}/10)', style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
                            ],
                            if (notes.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              const Text('Clinical Case Notes', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                              for (final n in notes.take(4))
                                Text('• ${(n as Map)['note']}', style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
                            ],
                          ],
                        );
                      },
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
