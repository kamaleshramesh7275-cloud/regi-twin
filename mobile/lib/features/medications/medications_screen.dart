import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../app/theme.dart';
import '../../core/network/dio_client.dart';
import '../../core/sync/sync_manager.dart';
import '../auth/auth_repository.dart';

class MedicationsScreen extends ConsumerStatefulWidget {
  const MedicationsScreen({super.key});

  @override
  ConsumerState<MedicationsScreen> createState() => _MedicationsScreenState();
}

class _MedicationsScreenState extends ConsumerState<MedicationsScreen> {
  List<dynamic> _meds = [];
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
    final cached = await api.readLocalCache<List<dynamic>>('medications_$uid');
    if (mounted && cached != null) {
      setState(() {
        _meds = cached;
        _loading = false;
      });
    } else if (_meds.isEmpty && mounted) {
      setState(() => _loading = true);
    }
    try {
      final res = await api.getMedications(uid).catchError((_) => cached ?? <dynamic>[]);
      if (mounted) setState(() { _meds = res; _loading = false; });
    } finally {
      if (mounted && _loading) setState(() => _loading = false);
    }
  }

  Future<void> _showAddDialog() async {
    final nameCtrl = TextEditingController();
    final doseCtrl = TextEditingController();
    final timeCtrl = TextEditingController(text: 'Morning');
    String type = 'supplement';

    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add Medication / Supplement'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Name')),
            const SizedBox(height: 8),
            TextField(controller: doseCtrl, decoration: const InputDecoration(labelText: 'Dosage (e.g. 400mg)')),
            const SizedBox(height: 8),
            TextField(controller: timeCtrl, decoration: const InputDecoration(labelText: 'Time of Day')),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              initialValue: type,
              items: const [
                DropdownMenuItem(value: 'supplement', child: Text('Supplement')),
                DropdownMenuItem(value: 'medication', child: Text('Medication')),
              ],
              onChanged: (v) => type = v ?? 'supplement',
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              final uid = ref.read(authProvider).user?.uid ?? 'test-user';
              await ref.read(apiClientProvider).addMedication(uid, {
                'name': nameCtrl.text.trim(),
                'dosage': doseCtrl.text.trim(),
                'time_of_day': timeCtrl.text.trim(),
                'type': type,
              });
              if (ctx.mounted) Navigator.pop(ctx);
              await _load();
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('Medications & Supplements', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
            IconButton.filled(onPressed: _showAddDialog, icon: const Icon(Icons.add)),
          ],
        ),
        const SizedBox(height: 14),
        if (_loading)
          const Center(child: CircularProgressIndicator())
        else if (_meds.isEmpty)
          const Card(child: Padding(padding: EdgeInsets.all(20), child: Text('No medications or supplements tracked yet.')))
        else
          for (final m in _meds)
            Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: CheckboxListTile(
                value: (m as Map)['taken'] == true,
                onChanged: (_) async {
                  final medId = m['id'].toString();
                  final uid = ref.read(authProvider).user?.uid ?? 'test-user';
                  try {
                    await ref.read(apiClientProvider).toggleMedication(medId);
                    await _load();
                  } catch (_) {
                    setState(() => m['taken'] = m['taken'] != true);
                    await ref.read(syncManagerProvider.notifier).enqueue('medication_toggle', {
                      'userId': uid,
                      'medId': medId,
                    });
                  }
                },
                title: Text('${m['name']} (${m['dosage']})', style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text('${m['type']} · ${m['time_of_day']}', style: const TextStyle(color: AppColors.textMuted)),
                secondary: IconButton(
                  icon: const Icon(Icons.delete_outline, color: AppColors.red),
                  onPressed: () async {
                    await ref.read(apiClientProvider).deleteMedication(m['id'].toString());
                    await _load();
                  },
                ),
              ),
            ),
      ],
    );
  }
}
