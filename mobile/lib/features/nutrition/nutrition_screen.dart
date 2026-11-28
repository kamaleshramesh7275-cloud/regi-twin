import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import '../../app/theme.dart';
import '../../core/network/dio_client.dart';
import '../../core/sync/sync_manager.dart';
import '../auth/auth_repository.dart';

class IndianFoodItem {
  final String id;
  final String name;
  final String category;
  final String servingSize;
  final double servingGrams;
  final double calories;
  final double proteinG;
  final double carbsG;
  final double fatG;
  final String emoji;

  const IndianFoodItem({
    required this.id,
    required this.name,
    required this.category,
    required this.servingSize,
    required this.servingGrams,
    required this.calories,
    required this.proteinG,
    required this.carbsG,
    required this.fatG,
    required this.emoji,
  });

  factory IndianFoodItem.fromJson(Map<String, dynamic> j) => IndianFoodItem(
        id: j['id'].toString(),
        name: j['name'].toString(),
        category: j['category'].toString(),
        servingSize: j['servingSize'].toString(),
        servingGrams: (j['servingGrams'] as num).toDouble(),
        calories: (j['calories'] as num).toDouble(),
        proteinG: (j['proteinG'] as num).toDouble(),
        carbsG: (j['carbsG'] as num).toDouble(),
        fatG: (j['fatG'] as num).toDouble(),
        emoji: j['emoji']?.toString() ?? '🍽️',
      );
}

class NutritionScreen extends ConsumerStatefulWidget {
  const NutritionScreen({super.key});

  @override
  ConsumerState<NutritionScreen> createState() => _NutritionScreenState();
}

class _NutritionScreenState extends ConsumerState<NutritionScreen> {
  List<IndianFoodItem> _foods = [];
  List<dynamic> _apiFoodResults = [];
  List<dynamic> _weightHistory = [];
  Map<String, dynamic>? _daily;
  Map<String, dynamic>? _weekly;
  String _cat = 'all';
  String _searchQuery = '';
  double _servingMultiplier = 1.0;
  bool _searchingApi = false;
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

    List<IndianFoodItem> parsed = _foods;
    if (parsed.isEmpty) {
      try {
        final raw = await rootBundle.loadString('assets/data/indian_foods.json');
        parsed = (jsonDecode(raw) as List)
            .map((e) => IndianFoodItem.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList();
      } catch (_) {
        parsed = const [];
      }
    }

    final cachedDaily = await api.readLocalCache<Map<String, dynamic>>('nutrition_daily_${uid}_today');
    final cachedWeekly = await api.readLocalCache<Map<String, dynamic>>('nutrition_weekly_$uid');
    final cachedWeights = await api.readLocalCache<List<dynamic>>('weight_history_${uid}_14');

    if (mounted) {
      setState(() {
        _foods = parsed;
        if (cachedDaily != null) _daily = cachedDaily;
        if (cachedWeekly != null) _weekly = cachedWeekly;
        if (cachedWeights != null) _weightHistory = cachedWeights;
        if (parsed.isNotEmpty || cachedDaily != null) {
          _loading = false;
        }
      });
    }

    try {
      final results = await Future.wait([
        api.getDailyNutrition(uid).catchError((_) => cachedDaily ?? <String, dynamic>{
              'totals': {'calories': 0, 'protein_g': 0, 'carbs_g': 0, 'fat_g': 0},
              'water_ml': 0,
              'meals': <dynamic>[],
            }),
        api.getWeeklyNutrition(uid).catchError((_) => cachedWeekly ?? <String, dynamic>{'nutrition': <dynamic>[]}),
        api.getWeightHistory(uid, limit: 14).catchError((_) => cachedWeights ?? <dynamic>[]),
      ]);
      if (mounted) {
        setState(() {
          _daily = results[0] as Map<String, dynamic>;
          _weekly = results[1] as Map<String, dynamic>;
          _weightHistory = results[2] as List<dynamic>;
          _loading = false;
        });
      }
    } finally {
      if (mounted && _loading) setState(() => _loading = false);
    }
  }

  Future<void> _runFoodSearch(String q) async {
    setState(() {
      _searchQuery = q;
      _searchingApi = q.length >= 2;
    });
    if (q.length < 2) {
      setState(() => _apiFoodResults = []);
      return;
    }
    try {
      final hits = await ref.read(apiClientProvider).searchFoods(q);
      if (mounted) setState(() => _apiFoodResults = hits);
    } catch (_) {
    } finally {
      if (mounted) setState(() => _searchingApi = false);
    }
  }

  Future<void> _logFoodItem({
    required String id,
    required String name,
    required String mealType,
    required double servingGrams,
    required double calories,
    required double protein,
    required double carbs,
    required double fat,
  }) async {
    final uid = ref.read(authProvider).user?.uid ?? 'test-user';
    final mult = _servingMultiplier;
    final payload = {
      'meal_type': mealType,
      'items': [
        {
          'food_id': id,
          'name': mult == 1.0 ? name : '$name (${mult}x)',
          'portion_g': double.parse((servingGrams * mult).toStringAsFixed(1)),
          'calories': double.parse((calories * mult).toStringAsFixed(1)),
          'protein_g': double.parse((protein * mult).toStringAsFixed(1)),
          'carbs_g': double.parse((carbs * mult).toStringAsFixed(1)),
          'fat_g': double.parse((fat * mult).toStringAsFixed(1)),
        }
      ],
    };

    try {
      await ref.read(apiClientProvider).logNutrition(uid, payload);
    } catch (_) {
      await ref.read(syncManagerProvider.notifier).enqueue('meal', {'userId': uid, 'data': payload});
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Logged $name (+${(calories * mult).round()} kcal)')),
      );
      await _load();
    }
  }

  Future<void> _quickLogFood(IndianFoodItem f) async {
    final mealType = f.category == 'breakfast' ? 'Breakfast' : f.category == 'dinner' ? 'Dinner' : 'Lunch';
    await _logFoodItem(
      id: f.id,
      name: f.name,
      mealType: mealType,
      servingGrams: f.servingGrams,
      calories: f.calories,
      protein: f.proteinG,
      carbs: f.carbsG,
      fat: f.fatG,
    );
  }

  Future<void> _openCustomMealDialog() async {
    final nameCtrl = TextEditingController();
    final calCtrl = TextEditingController(text: '450');
    final protCtrl = TextEditingController(text: '35');
    final carbCtrl = TextEditingController(text: '45');
    final fatCtrl = TextEditingController(text: '14');
    String mealType = 'Lunch';

    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Log Custom Meal'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Meal / Food Name')),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                initialValue: mealType,
                decoration: const InputDecoration(labelText: 'Meal Slot'),
                items: const ['Breakfast', 'Lunch', 'Snack', 'Dinner']
                    .map((m) => DropdownMenuItem(value: m, child: Text(m)))
                    .toList(),
                onChanged: (v) => mealType = v ?? 'Lunch',
              ),
              const SizedBox(height: 8),
              TextField(controller: calCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Calories (kcal)')),
              const SizedBox(height: 8),
              TextField(controller: protCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Protein (g)')),
              const SizedBox(height: 8),
              TextField(controller: carbCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Carbs (g)')),
              const SizedBox(height: 8),
              TextField(controller: fatCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Fat (g)')),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              if (nameCtrl.text.trim().isEmpty) return;
              if (ctx.mounted) Navigator.pop(ctx);
              await _logFoodItem(
                id: 'custom_${DateTime.now().millisecondsSinceEpoch}',
                name: nameCtrl.text.trim(),
                mealType: mealType,
                servingGrams: 100,
                calories: double.tryParse(calCtrl.text) ?? 400,
                protein: double.tryParse(protCtrl.text) ?? 30,
                carbs: double.tryParse(carbCtrl.text) ?? 40,
                fat: double.tryParse(fatCtrl.text) ?? 12,
              );
            },
            child: const Text('Save Meal'),
          ),
        ],
      ),
    );
  }

  Future<void> _openWeightDialog() async {
    final latestW = _weightHistory.isNotEmpty ? ((_weightHistory.last as Map)['weight_kg'] as num?)?.toDouble() : null;
    final ctrl = TextEditingController(text: (latestW ?? 72.0).toString());
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Log Body Weight'),
        content: TextField(
          controller: ctrl,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: 'Weight (kg)'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              final w = double.tryParse(ctrl.text.trim());
              if (w == null || w < 25 || w > 300) return;
              final uid = ref.read(authProvider).user?.uid ?? 'test-user';
              try {
                await ref.read(apiClientProvider).logWeight(uid, w);
              } catch (_) {
                await ref.read(syncManagerProvider.notifier).enqueue('weight', {'userId': uid, 'weight_kg': w});
              }
              if (ctx.mounted) Navigator.pop(ctx);
              await _load();
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  Future<void> _addWater(int ml) async {
    final uid = ref.read(authProvider).user?.uid ?? 'test-user';
    try {
      await ref.read(apiClientProvider).logWater(uid, ml);
    } catch (_) {
      await ref.read(syncManagerProvider.notifier).enqueue('water', {'userId': uid, 'amount_ml': ml});
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final totals = (_daily?['totals'] as Map?) ?? {};
    final cals = (totals['calories'] as num?)?.toDouble() ?? 0;
    final prot = (totals['protein_g'] as num?)?.toDouble() ?? 0;
    final carbs = (totals['carbs_g'] as num?)?.toDouble() ?? 0;
    final fat = (totals['fat_g'] as num?)?.toDouble() ?? 0;
    final water = ((_daily?['water_ml'] ?? totals['water_ml']) as num?)?.toDouble() ?? 0;
    final micros = (totals['micros'] as Map?) ?? {};
    final meals = (_daily?['meals'] as List?) ?? [];
    final weekDays = (_weekly?['nutrition'] as List?) ?? [];

    final filteredFoods = _foods.where((f) {
      final matchesCat = _cat == 'all' || f.category == _cat;
      final matchesQ = _searchQuery.isEmpty || f.name.toLowerCase().contains(_searchQuery.toLowerCase());
      return matchesCat && matchesQ;
    }).toList();

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Row(
            children: [
              const Expanded(child: Text('Nutrition & Tissue Recovery', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900))),
              IconButton.filledTonal(
                tooltip: 'Log Custom Meal',
                onPressed: _openCustomMealDialog,
                icon: const Icon(Icons.add_rounded),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (_loading)
            const Center(child: Padding(padding: EdgeInsets.all(32), child: CircularProgressIndicator()))
          else ...[
            GridView.count(
              crossAxisCount: 2,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              crossAxisSpacing: 10,
              mainAxisSpacing: 10,
              childAspectRatio: 1.05,
              children: [
                _MacroRingCard(label: 'Calories', current: cals, target: 2400, unit: 'kcal', color: AppColors.cyan),
                _MacroRingCard(label: 'Protein', current: prot, target: 150, unit: 'g', color: AppColors.emerald),
                _MacroRingCard(label: 'Carbs', current: carbs, target: 250, unit: 'g', color: AppColors.amber),
                _MacroRingCard(label: 'Fat', current: fat, target: 65, unit: 'g', color: AppColors.purple),
              ],
            ),
            const SizedBox(height: 14),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Hydration Balance', style: TextStyle(fontWeight: FontWeight.w800)),
                        Text('${water.round()} / 3000 ml', style: const TextStyle(color: AppColors.cyan, fontWeight: FontWeight.w700)),
                      ],
                    ),
                    Row(
                      children: [
                        OutlinedButton(onPressed: () => _addWater(250), child: const Text('+250ml')),
                        const SizedBox(width: 8),
                        ElevatedButton(onPressed: () => _addWater(500), child: const Text('+500ml')),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 18),
            const Text('Food Search & Indian Staples Quick Log', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            TextField(
              onChanged: _runFoodSearch,
              decoration: InputDecoration(
                hintText: 'Search 100+ foods (chicken, oats, paneer, dosa)...',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _searchingApi
                    ? const Padding(
                        padding: EdgeInsets.all(12),
                        child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                      )
                    : null,
              ),
            ),
            const SizedBox(height: 8),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  const Text('Portion: ', style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
                  for (final m in [0.5, 1.0, 1.5, 2.0])
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        label: Text('${m}x', style: const TextStyle(fontSize: 11)),
                        selected: _servingMultiplier == m,
                        onSelected: (_) => setState(() => _servingMultiplier = m),
                      ),
                    ),
                ],
              ),
            ),
            if (_apiFoodResults.isNotEmpty) ...[
              const SizedBox(height: 8),
              SizedBox(
                height: 118,
                child: ListView.builder(
                  scrollDirection: Axis.horizontal,
                  itemCount: _apiFoodResults.length,
                  itemBuilder: (_, i) {
                    final rf = _apiFoodResults[i] as Map;
                    final kcal = (rf['calories_per_100g'] as num?)?.toDouble() ?? 150;
                    final p = (rf['protein_g_100g'] as num?)?.toDouble() ?? 10;
                    final c = (rf['carbs_g_100g'] as num?)?.toDouble() ?? 15;
                    final fatG = (rf['fat_g_100g'] as num?)?.toDouble() ?? 5;
                    return Container(
                      width: 195,
                      margin: const EdgeInsets.only(right: 10),
                      child: Card(
                        color: AppColors.cardMuted,
                        child: Padding(
                          padding: const EdgeInsets.all(10),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(rf['name']?.toString() ?? 'Food', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                              Text('${(kcal * _servingMultiplier).round()} kcal · P ${(p * _servingMultiplier).toStringAsFixed(1)}g', style: const TextStyle(fontSize: 11, color: AppColors.cyan)),
                              SizedBox(
                                width: double.infinity,
                                child: OutlinedButton(
                                  onPressed: () => _logFoodItem(
                                    id: (rf['id'] ?? 'db_$i').toString(),
                                    name: rf['name']?.toString() ?? 'Food',
                                    mealType: 'Lunch',
                                    servingGrams: 100,
                                    calories: kcal,
                                    protein: p,
                                    carbs: c,
                                    fat: fatG,
                                  ),
                                  style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 2)),
                                  child: const Text('+ Add DB Food', style: TextStyle(fontSize: 11)),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
            const SizedBox(height: 8),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: ['all', 'breakfast', 'lunch', 'dinner', 'snack', 'beverage']
                    .map((c) => Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            label: Text(c.toUpperCase(), style: const TextStyle(fontSize: 11)),
                            selected: _cat == c,
                            onSelected: (_) => setState(() => _cat = c),
                          ),
                        ))
                    .toList(),
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              height: 148,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                itemCount: filteredFoods.length,
                itemBuilder: (_, i) {
                  final f = filteredFoods[i];
                  return Container(
                    width: 190,
                    margin: const EdgeInsets.only(right: 10),
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text('${f.emoji} ${f.name}', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                            Text('${f.calories.round()} kcal · P ${f.proteinG}g', style: const TextStyle(fontSize: 11, color: AppColors.textMuted)),
                            SizedBox(
                              width: double.infinity,
                              child: OutlinedButton(
                                onPressed: () => _quickLogFood(f),
                                style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 4)),
                                child: const Text('+ Log', style: TextStyle(fontSize: 12)),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            if (weekDays.isNotEmpty) ...[
              const SizedBox(height: 18),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('7-Day Caloric Consistency', style: TextStyle(fontWeight: FontWeight.w800)),
                      const SizedBox(height: 14),
                      SizedBox(
                        height: 180,
                        child: BarChart(
                          BarChartData(
                            borderData: FlBorderData(show: false),
                            gridData: const FlGridData(show: true, drawVerticalLine: false),
                            barTouchData: BarTouchData(
                              touchTooltipData: BarTouchTooltipData(
                                getTooltipColor: (_) => AppColors.surface,
                              ),
                            ),
                            titlesData: FlTitlesData(
                              topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                              rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                              leftTitles: AxisTitles(
                                sideTitles: SideTitles(
                                  showTitles: true,
                                  reservedSize: 38,
                                  interval: 800,
                                  getTitlesWidget: (v, _) => Text('${v.round()}', style: const TextStyle(fontSize: 10, color: AppColors.textMuted)),
                                ),
                              ),
                              bottomTitles: AxisTitles(
                                sideTitles: SideTitles(
                                  showTitles: true,
                                  getTitlesWidget: (v, _) {
                                    final idx = v.round();
                                    if (idx < 0 || idx >= weekDays.length) return const SizedBox.shrink();
                                    final lbl = weekDays[idx]['day']?.toString() ?? weekDays[idx]['day_name']?.toString() ?? 'D$idx';
                                    return Padding(
                                      padding: const EdgeInsets.only(top: 6),
                                      child: Text(lbl, style: const TextStyle(fontSize: 10, color: AppColors.textMuted)),
                                    );
                                  },
                                ),
                              ),
                            ),
                            barGroups: weekDays.asMap().entries.map((e) {
                              final c = (e.value['calories'] as num?)?.toDouble() ?? 0;
                              return BarChartGroupData(
                                x: e.key,
                                barRods: [BarChartRodData(toY: c, color: AppColors.emerald, width: 16, borderRadius: BorderRadius.circular(4))],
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
            if (micros.isNotEmpty) ...[
              const SizedBox(height: 14),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Micronutrient RDA Recovery Coverage', style: TextStyle(fontWeight: FontWeight.w800)),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          for (final entry in micros.entries)
                            Chip(
                              label: Text('${entry.key.replaceAll('_pct', '').replaceAll('_', ' ').toUpperCase()}: ${entry.value}%', style: const TextStyle(fontSize: 11)),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: 14),
            Card(
              child: ListTile(
                leading: const Icon(Icons.monitor_weight_rounded, color: AppColors.cyan),
                title: Text(
                  _weightHistory.isNotEmpty ? 'Latest Weight: ${(_weightHistory.last as Map)['weight_kg']} kg' : 'Body Weight Trend',
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                subtitle: Text('${_weightHistory.length} weigh-ins synced', style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
                trailing: OutlinedButton(onPressed: _openWeightDialog, child: const Text('+ Weigh-In')),
              ),
            ),
            const SizedBox(height: 16),
            Text('Today\'s Meals (${meals.length})', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            for (final m in meals)
              Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: ListTile(
                  title: Text((m as Map)['meal_name']?.toString() ?? m['meal_type']?.toString() ?? 'Meal'),
                  subtitle: Text('${m['calories'] ?? 0} kcal · Protein ${m['protein_g'] ?? 0}g'),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'Attach Meal Photo',
                        icon: const Icon(Icons.photo_camera_outlined, size: 19, color: AppColors.cyan),
                        onPressed: () async {
                          final img = await ImagePicker().pickImage(source: ImageSource.camera, imageQuality: 78);
                          if (img == null) return;
                          await ref.read(apiClientProvider).uploadMealImage(m['id'].toString(), File(img.path));
                          await _load();
                        },
                      ),
                      IconButton(
                        tooltip: 'Delete Meal',
                        icon: const Icon(Icons.delete_outline_rounded, size: 19, color: AppColors.red),
                        onPressed: () async {
                          await ref.read(apiClientProvider).deleteNutritionLog(m['id'].toString());
                          await _load();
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

class _MacroRingCard extends StatelessWidget {
  final String label;
  final double current;
  final double target;
  final String unit;
  final Color color;

  const _MacroRingCard({required this.label, required this.current, required this.target, required this.unit, required this.color});

  @override
  Widget build(BuildContext context) {
    final pct = (current / target).clamp(0.0, 1.0);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox(
              width: 62,
              height: 62,
              child: CustomPaint(
                painter: _RingPainter(progress: pct, color: color),
                child: Center(
                  child: Text('${current.round()}', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 14)),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
            Text('${(pct * 100).round()}% of ${target.round()}$unit', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 10, color: AppColors.textMuted)),
          ],
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  final double progress;
  final Color color;

  _RingPainter({required this.progress, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.width / 2 - 5;
    final bgPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.08)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6;
    final fgPaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6
      ..strokeCap = StrokeCap.round;

    canvas.drawCircle(center, radius, bgPaint);
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      2 * math.pi * progress,
      false,
      fgPaint,
    );
  }

  @override
  bool shouldRepaint(_RingPainter oldDelegate) => oldDelegate.progress != progress;
}
