import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../app/theme.dart';
import '../../core/network/dio_client.dart';
import '../../core/sync/sync_manager.dart';
import '../auth/auth_repository.dart';
import '../exercises/exercise_library_screen.dart';

class _SetEntry {
  int setNumber;
  String setType = 'normal'; // normal | warmup | dropset
  double weightKg = 40;
  int reps = 10;
  double rpe = 7;
  bool completed = false;

  _SetEntry({required this.setNumber});

  double get est1Rm => reps <= 1 ? weightKg : weightKg * (1 + reps / 30.0);
}

class _LoggedExercise {
  final ExerciseItem exercise;
  final List<_SetEntry> sets;
  String? backendWorkoutExerciseId;

  _LoggedExercise({required this.exercise, required this.sets});
}

class WorkoutLoggerScreen extends ConsumerStatefulWidget {
  const WorkoutLoggerScreen({super.key});

  @override
  ConsumerState<WorkoutLoggerScreen> createState() => _WorkoutLoggerScreenState();
}

class _WorkoutLoggerScreenState extends ConsumerState<WorkoutLoggerScreen> {
  final _nameCtrl = TextEditingController(text: 'Evening Strength Session');
  final List<_LoggedExercise> _items = [];
  List<dynamic> _pastWorkouts = [];
  List<dynamic> _templates = [];
  List<ExerciseItem> _catalog = [];
  int _elapsedSec = 0;
  int? _restSecLeft;
  Timer? _sessionTimer;
  Timer? _restTimer;
  String? _activeWorkoutId;
  bool _saving = false;
  int _tabIndex = 0;
  bool _autoRestEnabled = true;
  bool _hapticsEnabled = true;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final prefs = await SharedPreferences.getInstance();
    List<ExerciseItem> catalog = [];
    try {
      catalog = await loadBundledExercises();
    } catch (_) {}

    final uid = ref.read(authProvider).user?.uid ?? 'test-user';
    final api = ref.read(apiClientProvider);
    final results = await Future.wait([
      api.getWorkouts(uid).catchError((_) => <dynamic>[]),
      api.getWorkoutTemplates(uid).catchError((_) => <dynamic>[]),
    ]);
    if (mounted) {
      setState(() {
        _autoRestEnabled = prefs.getBool('setting_auto_rest') ?? true;
        _hapticsEnabled = prefs.getBool('setting_haptics') ?? true;
        _catalog = catalog;
        _pastWorkouts = results[0];
        _templates = results[1];
      });
    }
  }

  void _startTimer() {
    if (_sessionTimer != null) return;
    _sessionTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _elapsedSec++);
    });
  }

  void _startRestTimer([int seconds = 90]) {
    if (!_autoRestEnabled) return;
    _restTimer?.cancel();
    setState(() => _restSecLeft = seconds);
    _restTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if ((_restSecLeft ?? 0) <= 1) {
        t.cancel();
        if (_hapticsEnabled) HapticFeedback.mediumImpact();
        setState(() => _restSecLeft = null);
      } else {
        setState(() => _restSecLeft = _restSecLeft! - 1);
      }
    });
  }

  Future<void> _openTemplatesSheet() async {
    await showModalBottomSheet(
      context: context,
      backgroundColor: AppColors.surface,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('Workout Templates', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                if (_items.isNotEmpty)
                  TextButton.icon(
                    onPressed: () async {
                      final uid = ref.read(authProvider).user?.uid ?? 'test-user';
                      final exJson = jsonEncode(_items.map((e) => {'exercise_id': e.exercise.id, 'sets': e.sets.length}).toList());
                      try {
                        await ref.read(apiClientProvider).createWorkoutTemplate(uid, {
                          'name': _nameCtrl.text.trim().isEmpty ? 'Custom Routine' : _nameCtrl.text.trim(),
                          'exercises_json': exJson,
                        });
                        if (ctx.mounted) Navigator.pop(ctx);
                        await _init();
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Routine saved as reusable template!')));
                        }
                      } catch (_) {}
                    },
                    icon: const Icon(Icons.bookmark_add_rounded, size: 17),
                    label: const Text('Save Current'),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            if (_templates.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 20),
                child: Text('No saved templates yet. Build a session and tap "Save Current".', style: TextStyle(color: AppColors.textMuted)),
              )
            else
              for (final t in _templates)
                ListTile(
                  leading: const Icon(Icons.bolt_rounded, color: AppColors.cyan),
                  title: Text((t as Map)['name']?.toString() ?? 'Template', style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text(t['description']?.toString() ?? 'Tap to load routine'),
                  onTap: () {
                    _startTimer();
                    try {
                      final parsed = jsonDecode(t['exercises_json']?.toString() ?? '[]') as List;
                      setState(() {
                        _nameCtrl.text = t['name']?.toString() ?? _nameCtrl.text;
                        for (final entry in parsed) {
                          final exId = (entry as Map)['exercise_id']?.toString();
                          final match = _catalog.where((c) => c.id == exId).firstOrNull;
                          if (match != null) {
                            final setCount = ((entry['sets'] as num?)?.toInt() ?? 3).clamp(1, 8);
                            _items.add(_LoggedExercise(
                              exercise: match,
                              sets: List.generate(setCount, (idx) => _SetEntry(setNumber: idx + 1)),
                            ));
                          }
                        }
                      });
                    } catch (_) {}
                    Navigator.pop(ctx);
                  },
                ),
          ],
        ),
      ),
    );
  }

  Future<void> _addExercisePicker() async {
    String q = '';
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setM) {
          final matches = _catalog
              .where((e) => q.isEmpty || e.name.toLowerCase().contains(q.toLowerCase()))
              .take(40)
              .toList();
          return SizedBox(
            height: MediaQuery.sizeOf(ctx).height * 0.75,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: TextField(
                    onChanged: (v) => setM(() => q = v),
                    decoration: const InputDecoration(hintText: 'Search exercise to add...', prefixIcon: Icon(Icons.search)),
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    itemCount: matches.length,
                    itemBuilder: (_, i) {
                      final ex = matches[i];
                      return ListTile(
                        title: Text(ex.name),
                        subtitle: Text('${ex.target} · ${ex.equipment}', style: const TextStyle(fontSize: 12)),
                        onTap: () {
                          _startTimer();
                          setState(() {
                            _items.add(_LoggedExercise(exercise: ex, sets: [_SetEntry(setNumber: 1)]));
                          });
                          Navigator.pop(ctx);
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _finishWorkout() async {
    if (_items.isEmpty) return;
    setState(() => _saving = true);
    final uid = ref.read(authProvider).user?.uid ?? 'test-user';
    final api = ref.read(apiClientProvider);

    try {
      final created = await api.createWorkout(uid, {'name': _nameCtrl.text.trim()});
      final workoutId = created['id'].toString();
      _activeWorkoutId = workoutId;

      for (var i = 0; i < _items.length; i++) {
        final item = _items[i];
        final wEx = await api.addWorkoutExercise(workoutId, {
          'exercise_id': item.exercise.id,
          'order_index': i,
        });
        final weId = wEx['id'].toString();
        for (final s in item.sets) {
          await api.logSet(workoutId, weId, {
            'set_number': s.setNumber,
            'set_type': s.setType,
            'weight_kg': s.weightKg,
            'reps': s.reps,
            'rpe': s.rpe,
            'is_completed': s.completed,
          });
        }
      }
      await api.finishWorkout(workoutId, {
        'name': _nameCtrl.text.trim(),
        'duration_seconds': _elapsedSec,
      });
      _sessionTimer?.cancel();
      _sessionTimer = null;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Workout saved & synced to strain model!')));
        setState(() {
          _items.clear();
          _elapsedSec = 0;
        });
        await _init();
      }
    } catch (e) {
      await ref.read(syncManagerProvider.notifier).enqueue('workout', {
        'userId': uid,
        'data': {
          'name': _nameCtrl.text.trim(),
          'duration_seconds': _elapsedSec,
          'exercises': _items
              .map((it) => {
                    'exercise_id': it.exercise.id,
                    'sets': it.sets
                        .map((s) => {
                              'set_number': s.setNumber,
                              'set_type': s.setType,
                              'weight_kg': s.weightKg,
                              'reps': s.reps,
                              'rpe': s.rpe,
                              'is_completed': s.completed,
                            })
                        .toList(),
                  })
              .toList(),
        },
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Offline: Workout queued locally and will auto-sync!')),
        );
        setState(() {
          _items.clear();
          _elapsedSec = 0;
        });
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _attachPhoto() async {
    if (_activeWorkoutId == null) return;
    final img = await ImagePicker().pickImage(source: ImageSource.camera, imageQuality: 80);
    if (img == null) return;
    try {
      await ref.read(apiClientProvider).uploadWorkoutImage(_activeWorkoutId!, File(img.path));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Workout cover photo uploaded!')));
      }
    } catch (_) {}
  }

  String _fmt(int s) => '${(s ~/ 60).toString().padLeft(2, '0')}:${(s % 60).toString().padLeft(2, '0')}';

  @override
  void dispose() {
    _sessionTimer?.cancel();
    _restTimer?.cancel();
    _nameCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
          child: Row(
            children: [
              const Expanded(child: Text('Workout Logger', style: TextStyle(fontSize: 25, fontWeight: FontWeight.w900))),
              IconButton(
                tooltip: 'Workout Templates',
                onPressed: _openTemplatesSheet,
                icon: const Icon(Icons.bookmarks_outlined, color: AppColors.cyan),
              ),
              SegmentedButton<int>(
                segments: const [
                  ButtonSegment(value: 0, label: Text('Active')),
                  ButtonSegment(value: 1, label: Text('History')),
                ],
                selected: {_tabIndex},
                onSelectionChanged: (v) => setState(() => _tabIndex = v.first),
              ),
            ],
          ),
        ),
        if (_restSecLeft != null)
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: AppColors.cyan.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.cyan.withValues(alpha: 0.4)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Rest Timer: ${_fmt(_restSecLeft!)}', style: const TextStyle(color: AppColors.cyan, fontWeight: FontWeight.w800)),
                TextButton(onPressed: () { _restTimer?.cancel(); setState(() => _restSecLeft = null); }, child: const Text('Skip')),
              ],
            ),
          ),
        Expanded(
          child: _tabIndex == 0
              ? ListView(
                  padding: const EdgeInsets.all(20),
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: TextField(controller: _nameCtrl, decoration: const InputDecoration(labelText: 'Session Name')),
                        ),
                        const SizedBox(width: 12),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                          decoration: BoxDecoration(color: AppColors.card, borderRadius: BorderRadius.circular(12), border: Border.all(color: AppColors.border)),
                          child: Text(_fmt(_elapsedSec), style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16, color: AppColors.cyan)),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    for (final item in _items)
                      Card(
                        margin: const EdgeInsets.only(bottom: 12),
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(item.exercise.name, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                              const SizedBox(height: 8),
                              for (final s in item.sets)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 8),
                                  child: Row(
                                    children: [
                                      GestureDetector(
                                        onTap: () {
                                          const types = ['normal', 'warmup', 'dropset'];
                                          setState(() => s.setType = types[(types.indexOf(s.setType) + 1) % types.length]);
                                        },
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                                          decoration: BoxDecoration(
                                            color: s.setType == 'warmup'
                                                ? AppColors.amber.withValues(alpha: 0.2)
                                                : s.setType == 'dropset'
                                                    ? AppColors.purple.withValues(alpha: 0.2)
                                                    : AppColors.surface,
                                            borderRadius: BorderRadius.circular(6),
                                          ),
                                          child: Text(
                                            s.setType == 'warmup' ? 'W${s.setNumber}' : s.setType == 'dropset' ? 'D${s.setNumber}' : '#${s.setNumber}',
                                            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: AppColors.cyan),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Expanded(
                                        child: TextFormField(
                                          initialValue: s.weightKg.toString(),
                                          keyboardType: TextInputType.number,
                                          decoration: const InputDecoration(labelText: 'kg', isDense: true),
                                          onChanged: (v) => setState(() => s.weightKg = double.tryParse(v) ?? s.weightKg),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Expanded(
                                        child: TextFormField(
                                          initialValue: s.reps.toString(),
                                          keyboardType: TextInputType.number,
                                          decoration: const InputDecoration(labelText: 'Reps', isDense: true),
                                          onChanged: (v) => setState(() => s.reps = int.tryParse(v) ?? s.reps),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      GestureDetector(
                                        onTap: () => setState(() => s.rpe = s.rpe >= 10 ? 6 : s.rpe + 1),
                                        child: Text(
                                          'RPE ${s.rpe.round()}\n1RM ${s.est1Rm.toStringAsFixed(0)}',
                                          textAlign: TextAlign.right,
                                          style: const TextStyle(fontSize: 10, color: AppColors.emerald, fontWeight: FontWeight.w700),
                                        ),
                                      ),
                                      Checkbox(
                                        value: s.completed,
                                        onChanged: (v) {
                                          if (_hapticsEnabled) HapticFeedback.selectionClick();
                                          setState(() => s.completed = v ?? false);
                                          if (v == true) _startRestTimer(90);
                                        },
                                      ),
                                    ],
                                  ),
                                ),
                              TextButton.icon(
                                onPressed: () => setState(() => item.sets.add(_SetEntry(setNumber: item.sets.length + 1))),
                                icon: const Icon(Icons.add, size: 16),
                                label: const Text('Add Set'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    OutlinedButton.icon(
                      onPressed: _addExercisePicker,
                      icon: const Icon(Icons.add_circle_outline),
                      label: const Text('Add Exercise from Catalog'),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: ElevatedButton.icon(
                            onPressed: _saving || _items.isEmpty ? null : _finishWorkout,
                            icon: const Icon(Icons.check_rounded),
                            label: Text(_saving ? 'Saving...' : 'Finish & Save Workout'),
                          ),
                        ),
                        if (_activeWorkoutId != null) ...[
                          const SizedBox(width: 10),
                          IconButton.filledTonal(onPressed: _attachPhoto, icon: const Icon(Icons.camera_alt_rounded)),
                        ],
                      ],
                    ),
                  ],
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(20),
                  itemCount: _pastWorkouts.length,
                  itemBuilder: (_, i) {
                    final w = _pastWorkouts[i] as Map;
                    return Card(
                      margin: const EdgeInsets.only(bottom: 10),
                      child: ListTile(
                        title: Text(w['name']?.toString() ?? 'Workout', style: const TextStyle(fontWeight: FontWeight.w700)),
                        subtitle: Text('Volume: ${w['total_volume_kg'] ?? 0} kg · ${_fmt((w['duration_seconds'] as num?)?.toInt() ?? 0)}'),
                        trailing: IconButton(
                          icon: const Icon(Icons.delete_outline_rounded, color: AppColors.red, size: 20),
                          onPressed: () async {
                            try {
                              await ref.read(apiClientProvider).deleteWorkout(w['id'].toString());
                              await _init();
                            } catch (_) {}
                          },
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
