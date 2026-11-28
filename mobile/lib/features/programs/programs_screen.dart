import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../app/theme.dart';
import '../../core/network/dio_client.dart';
import '../../core/sync/sync_manager.dart';
import '../auth/auth_repository.dart';

class ProgramsScreen extends ConsumerStatefulWidget {
  const ProgramsScreen({super.key});

  @override
  ConsumerState<ProgramsScreen> createState() => _ProgramsScreenState();
}

class _ProgramsScreenState extends ConsumerState<ProgramsScreen> {
  Map<String, dynamic>? _program;
  int _weekIdx = 0;
  final Set<String> _completed = {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load(forceRegenerate: false);
  }

  Future<void> _load({bool forceRegenerate = false}) async {
    final uid = ref.read(authProvider).user?.uid ?? 'test-user';
    final api = ref.read(apiClientProvider);
    if (forceRegenerate) api.resetReachability();
    final prefs = await SharedPreferences.getInstance();

    Map<String, dynamic>? loadedProg;
    final doneKeys = <String>{};

    // Hydrate local SharedPreferences / SQLite cache immediately so offline users never hang.
    final rawLocal = prefs.getString('rehab_prog_$uid');
    if (rawLocal != null) {
      try {
        loadedProg = Map<String, dynamic>.from(jsonDecode(rawLocal) as Map);
        doneKeys.addAll(prefs.getStringList('rehab_done_$uid') ?? const []);
      } catch (_) {}
    }
    if (loadedProg == null) {
      final cachedProg = await api.readLocalCache<Map<String, dynamic>>('program_progress_$uid');
      if (cachedProg != null && cachedProg['program_json'] is Map && (cachedProg['program_json'] as Map).isNotEmpty) {
        loadedProg = Map<String, dynamic>.from(cachedProg['program_json'] as Map);
      }
    }

    if (mounted && loadedProg != null && !forceRegenerate) {
      setState(() {
        _program = loadedProg;
        _completed
          ..clear()
          ..addAll(doneKeys);
        _loading = false;
      });
    } else if (_program == null && mounted) {
      setState(() => _loading = true);
    }

    try {
      if (!forceRegenerate) {
        try {
          final saved = await api.getProgramProgress(uid);
          if (saved['program_json'] is Map && (saved['program_json'] as Map).isNotEmpty) {
            loadedProg = Map<String, dynamic>.from(saved['program_json'] as Map);
            doneKeys.clear();
            final ct = (saved['completed_tasks'] as Map?) ?? {};
            ct.forEach((k, v) {
              if (v == true) doneKeys.add(k.toString());
            });
          }
        } catch (_) {}
      }

      if (loadedProg == null || forceRegenerate) {
        final generated = await api.generateProgram(uid).catchError((_) => <String, dynamic>{});
        if (generated.isNotEmpty) {
          loadedProg = generated;
          doneKeys.clear();
          await prefs.setString('rehab_prog_$uid', jsonEncode(generated));
          await prefs.setStringList('rehab_done_$uid', const []);
          try {
            await api.saveProgramProgress(uid, {
              'program_title': generated['title'],
              'program_json': generated,
              'completed_tasks': {},
            });
          } catch (_) {}
        }
      }

      if (mounted) {
        setState(() {
          _program = loadedProg;
          _completed
            ..clear()
            ..addAll(doneKeys);
          _loading = false;
        });
      }
    } finally {
      if (mounted && _loading) setState(() => _loading = false);
    }
  }

  Future<void> _toggleTask(String key, bool checked) async {
    setState(() {
      if (checked) {
        _completed.add(key);
      } else {
        _completed.remove(key);
      }
    });
    final uid = ref.read(authProvider).user?.uid ?? 'test-user';
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('rehab_done_$uid', _completed.toList());

    final payload = {
      'program_title': _program?['title']?.toString(),
      'program_json': _program,
      'completed_tasks': {for (final k in _completed) k: true},
    };
    try {
      await ref.read(apiClientProvider).saveProgramProgress(uid, payload);
    } catch (_) {
      await ref.read(syncManagerProvider.notifier).enqueue('program_task', {'userId': uid, 'data': payload});
    }
  }

  @override
  Widget build(BuildContext context) {
    final weeks = (_program?['weeks'] as List?) ?? [];
    final activeWeek = weeks.isNotEmpty ? weeks[_weekIdx.clamp(0, weeks.length - 1)] as Map : null;
    final tasks = (activeWeek?['tasks'] as List?) ?? [];
    int totalTasks = 0;
    for (final w in weeks) {
      totalTasks += ((w as Map)['tasks'] as List?)?.length ?? 0;
    }
    final adherence = totalTasks > 0 ? (_completed.length / totalTasks).clamp(0.0, 1.0) : 0.0;

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Expanded(child: Text('Dynamic Rehab Programs', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900))),
            OutlinedButton.icon(
              onPressed: () => _load(forceRegenerate: true),
              icon: const Icon(Icons.refresh_rounded, size: 17),
              label: const Text('Regenerate'),
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (_loading)
          const Center(child: Padding(padding: EdgeInsets.all(32), child: CircularProgressIndicator()))
        else if (_program == null)
          const Card(child: Padding(padding: EdgeInsets.all(20), child: Text('Complete a session or connect to FastAPI to generate your rehab protocol.')))
        else ...[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_program!['title']?.toString() ?? 'Stabilization Protocol', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 4),
                  Text(_program!['focus']?.toString() ?? '', style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Protocol Adherence', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                      Text('${_completed.length}/$totalTasks (${(adherence * 100).round()}%)', style: const TextStyle(fontSize: 12, color: AppColors.emerald, fontWeight: FontWeight.w800)),
                    ],
                  ),
                  const SizedBox(height: 6),
                  LinearProgressIndicator(value: adherence, minHeight: 7, borderRadius: BorderRadius.circular(99), color: AppColors.emerald),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (var i = 0; i < weeks.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text('Week ${i + 1}'),
                      selected: _weekIdx == i,
                      onSelected: (_) => setState(() => _weekIdx = i),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          for (var i = 0; i < tasks.length; i++)
            Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: CheckboxListTile(
                value: _completed.contains('w${_weekIdx}_t$i'),
                onChanged: (v) => _toggleTask('w${_weekIdx}_t$i', v ?? false),
                title: Text((tasks[i] as Map)['title']?.toString() ?? 'Task', style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text('${tasks[i]['sets_reps'] ?? ''}\n${tasks[i]['rationale'] ?? ''}', style: const TextStyle(fontSize: 12)),
              ),
            ),
        ],
      ],
    );
  }
}
