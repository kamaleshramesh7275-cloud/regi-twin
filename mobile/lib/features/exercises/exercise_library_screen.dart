import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';
import '../../app/theme.dart';

class ExerciseItem {
  final String id;
  final String name;
  final String bodyPart;
  final String equipment;
  final String target;
  final List<String> secondaryMuscles;
  final List<String> instructions;

  const ExerciseItem({
    required this.id,
    required this.name,
    required this.bodyPart,
    required this.equipment,
    required this.target,
    required this.secondaryMuscles,
    required this.instructions,
  });

  factory ExerciseItem.fromJson(Map<String, dynamic> j) => ExerciseItem(
        id: j['id'].toString(),
        name: j['name']?.toString() ?? 'Exercise',
        bodyPart: j['bodyPart']?.toString() ?? j['category']?.toString() ?? 'full body',
        equipment: j['equipment']?.toString() ?? 'body weight',
        target: j['target']?.toString() ?? j['primary_muscle']?.toString() ?? 'general',
        secondaryMuscles: (j['secondaryMuscles'] as List?)?.map((e) => e.toString()).toList() ?? const [],
        instructions: (j['instructions'] as List?)?.map((e) => e.toString()).toList() ?? const [],
      );

  String get svgAssetSlug =>
      'assets/exercises/${name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-').replaceAll(RegExp(r'^-|-$'), '')}.svg';
}

Future<List<ExerciseItem>> loadBundledExercises() async {
  final raw = await rootBundle.loadString('assets/data/exercises_db.json');
  final list = jsonDecode(raw) as List<dynamic>;
  return list.map((e) => ExerciseItem.fromJson(Map<String, dynamic>.from(e as Map))).toList();
}

class ExerciseLibraryScreen extends StatefulWidget {
  const ExerciseLibraryScreen({super.key});

  @override
  State<ExerciseLibraryScreen> createState() => _ExerciseLibraryScreenState();
}

class _ExerciseLibraryScreenState extends State<ExerciseLibraryScreen> {
  List<ExerciseItem> _all = [];
  String _search = '';
  String _category = 'all';
  String _equipment = 'all';
  bool _loading = true;

  static const _categories = ['all', 'chest', 'back', 'shoulders', 'upper arms', 'upper legs', 'lower legs', 'waist', 'cardio'];
  static const _equipments = ['all', 'barbell', 'dumbbell', 'cable', 'leverage machine', 'body weight', 'band', 'kettlebell'];

  @override
  void initState() {
    super.initState();
    loadBundledExercises().then((items) {
      if (mounted) {
        setState(() {
          _all = items;
          _loading = false;
        });
      }
    }).catchError((_) {
      if (mounted) setState(() => _loading = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _all.where((e) {
      if (_category != 'all' && e.bodyPart.toLowerCase() != _category) return false;
      if (_equipment != 'all' && e.equipment.toLowerCase() != _equipment) return false;
      if (_search.isNotEmpty) {
        final q = _search.toLowerCase();
        return e.name.toLowerCase().contains(q) || e.target.toLowerCase().contains(q);
      }
      return true;
    }).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Exercise Library', style: TextStyle(fontSize: 25, fontWeight: FontWeight.w900)),
              Text('${_all.length} clinical & strength movements bundled offline', style: const TextStyle(color: AppColors.textMuted, fontSize: 12)),
              const SizedBox(height: 12),
              TextField(
                onChanged: (v) => setState(() => _search = v.trim()),
                decoration: const InputDecoration(
                  hintText: 'Search by movement or target muscle...',
                  prefixIcon: Icon(Icons.search_rounded),
                ),
              ),
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: _categories.map((c) {
                    final sel = _category == c;
                    return Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        label: Text(c.toUpperCase(), style: const TextStyle(fontSize: 11)),
                        selected: sel,
                        onSelected: (_) => setState(() => _category = c),
                      ),
                    );
                  }).toList(),
                ),
              ),
              const SizedBox(height: 6),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: _equipments.map((eq) {
                    final sel = _equipment == eq;
                    return Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: FilterChip(
                        label: Text(eq, style: const TextStyle(fontSize: 11)),
                        selected: sel,
                        onSelected: (_) => setState(() => _equipment = eq),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                  itemCount: filtered.length.clamp(0, 120),
                  itemBuilder: (ctx, idx) {
                    final ex = filtered[idx];
                    return Card(
                      margin: const EdgeInsets.only(bottom: 10),
                      child: ListTile(
                        leading: Container(
                          width: 48,
                          height: 48,
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            color: AppColors.surface,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: _ExerciseSvgThumb(path: ex.svgAssetSlug),
                        ),
                        title: Text(ex.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                        subtitle: Text('${ex.target} · ${ex.equipment}', style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () => _showDetail(ex),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  void _showDetail(ExerciseItem ex) {
    showModalBottomSheet(
      context: context,
      backgroundColor: AppColors.surface,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.65,
        builder: (_, ctrl) => ListView(
          controller: ctrl,
          padding: const EdgeInsets.all(20),
          children: [
            Text(ex.name, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                Chip(label: Text('Primary: ${ex.target}'), backgroundColor: AppColors.cyan.withValues(alpha: 0.16)),
                Chip(label: Text('Part: ${ex.bodyPart}')),
                Chip(label: Text('Equipment: ${ex.equipment}')),
              ],
            ),
            if (ex.secondaryMuscles.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text('Secondary: ${ex.secondaryMuscles.join(', ')}', style: const TextStyle(fontSize: 12, color: AppColors.amber, fontWeight: FontWeight.w600)),
            ],
            const SizedBox(height: 12),
            ElevatedButton.icon(
              onPressed: () {
                Navigator.pop(context);
                context.go('/workout-logger');
              },
              icon: const Icon(Icons.playlist_add_rounded, size: 18),
              label: const Text('Log in Workout Logger'),
            ),
            const SizedBox(height: 14),
            const Text('Execution Protocol', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            for (var i = 0; i < ex.instructions.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text('${i + 1}. ${ex.instructions[i]}', style: const TextStyle(color: AppColors.textSecondary, height: 1.45)),
              ),
          ],
        ),
      ),
    );
  }
}

class _ExerciseSvgThumb extends StatelessWidget {
  final String path;
  const _ExerciseSvgThumb({required this.path});

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<ByteData>(
      future: rootBundle.load(path),
      builder: (_, snap) {
        if (snap.hasData) {
          return SvgPicture.memory(snap.data!.buffer.asUint8List());
        }
        return SvgPicture.asset('assets/images/placeholder-exercise.svg');
      },
    );
  }
}
