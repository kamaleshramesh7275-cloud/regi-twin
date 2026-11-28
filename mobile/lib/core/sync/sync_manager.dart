import 'dart:async';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../network/dio_client.dart';
import '../storage/app_database.dart';

class SyncStatus {
  final bool isOnline;
  final int pendingCount;
  final bool isSyncing;
  final bool justSynced;

  const SyncStatus({
    required this.isOnline,
    required this.pendingCount,
    this.isSyncing = false,
    this.justSynced = false,
  });

  SyncStatus copyWith({
    bool? isOnline,
    int? pendingCount,
    bool? isSyncing,
    bool? justSynced,
  }) =>
      SyncStatus(
        isOnline: isOnline ?? this.isOnline,
        pendingCount: pendingCount ?? this.pendingCount,
        isSyncing: isSyncing ?? this.isSyncing,
        justSynced: justSynced ?? this.justSynced,
      );
}

/// Manages network state, offline mutation queuing, and replay against FastAPI.
class SyncManager extends StateNotifier<SyncStatus> {
  final PhysioApiClient _api;
  final AppDatabase _db;
  StreamSubscription<List<ConnectivityResult>>? _sub;

  SyncManager(this._api, this._db)
      : super(const SyncStatus(isOnline: true, pendingCount: 0)) {
    _init();
  }

  Future<void> _init() async {
    final results = await Connectivity().checkConnectivity();
    final online = _hasConnection(results);
    final pending = await _db.getPendingCount();
    state = state.copyWith(isOnline: online, pendingCount: pending);
    if (online && pending > 0) {
      unawaited(flushQueue());
    }

    _sub = Connectivity().onConnectivityChanged.listen((results) async {
      final nowOnline = _hasConnection(results);
      final count = await _db.getPendingCount();
      state = state.copyWith(isOnline: nowOnline, pendingCount: count);
      if (nowOnline && count > 0) {
        await flushQueue();
      }
    });
  }

  bool _hasConnection(List<ConnectivityResult> results) {
    return results.any((r) => r != ConnectivityResult.none);
  }

  Future<void> enqueue(String type, Map<String, dynamic> payload) async {
    await _db.enqueueMutation(type, payload);
    final count = await _db.getPendingCount();
    state = state.copyWith(pendingCount: count);
    if (state.isOnline) {
      unawaited(flushQueue());
    }
  }

  Future<void> refreshPendingCount() async {
    final count = await _db.getPendingCount();
    state = state.copyWith(pendingCount: count);
  }

  Future<void> flushQueue() async {
    if (!state.isOnline || state.isSyncing) return;
    final mutations = await _db.getPendingMutations();
    if (mutations.isEmpty) return;

    state = state.copyWith(isSyncing: true);
    int synced = 0;

    for (final m in mutations) {
      try {
        final uid = m.payload['userId']?.toString() ?? 'test-user';
        switch (m.type) {
          case 'meal':
            await _api.logNutrition(uid, Map<String, dynamic>.from(m.payload['data'] as Map));
            break;
          case 'water':
            await _api.logWater(uid, (m.payload['amount_ml'] as num?)?.toInt() ?? 250);
            break;
          case 'pain':
            await _api.logPain(uid, m.payload['zone'].toString(), (m.payload['score'] as num).toInt());
            break;
          case 'survey':
            await _api.submitReadinessSurvey(uid, Map<String, dynamic>.from(m.payload['data'] as Map));
            break;
          case 'vitals':
            await _api.syncWearableData(uid, Map<String, dynamic>.from(m.payload['data'] as Map));
            break;
          case 'vision':
            await _api.submitVisionSession(Map<String, dynamic>.from(m.payload['data'] as Map));
            final histKey = 'sessions_history_$uid';
            final existing = await _db.getCache<List<dynamic>>(histKey);
            if (existing != null) {
              final cleaned = existing.where((e) => e is Map && e['id']?.toString().startsWith('local_') != true).toList();
              await _db.setCache(histKey, cleaned);
            }
            await _api.getDashboard(uid).catchError((_) => <String, dynamic>{});
            await _api.getSessionHistory(uid).catchError((_) => <dynamic>[]);
            break;
          case 'weight':
            await _api.logWeight(uid, (m.payload['weight_kg'] as num).toDouble());
            break;
          case 'medication_toggle':
            await _api.toggleMedication(m.payload['medId'].toString());
            break;
          case 'soreness':
            final rawZones = Map<String, dynamic>.from(m.payload['zone_scores'] as Map? ?? {});
            await _api.saveMuscleSoreness(
              uid,
              zoneScores: rawZones.map((k, v) => MapEntry(k, (v as num).toInt())),
              sessionRpe: (m.payload['session_rpe'] as num?)?.toInt() ?? 6,
              notes: m.payload['notes']?.toString(),
            );
            break;
          case 'program_task':
            await _api.saveProgramProgress(uid, Map<String, dynamic>.from(m.payload['data'] as Map));
            break;
          case 'workout':
            final workoutData = Map<String, dynamic>.from(m.payload['data'] as Map);
            final created = await _api.createWorkout(uid, {'name': workoutData['name'] ?? 'Workout'});
            final wid = created['id'].toString();
            final exList = (workoutData['exercises'] as List?) ?? const [];
            for (var i = 0; i < exList.length; i++) {
              final ex = Map<String, dynamic>.from(exList[i] as Map);
              final addedEx = await _api.addWorkoutExercise(wid, {
                'exercise_id': ex['exercise_id'],
                'order_index': i,
              });
              final weId = addedEx['id'].toString();
              final sets = (ex['sets'] as List?) ?? const [];
              for (var s = 0; s < sets.length; s++) {
                final setMap = Map<String, dynamic>.from(sets[s] as Map);
                await _api.logSet(wid, weId, {
                  'set_number': s + 1,
                  'weight_kg': (setMap['weight_kg'] as num?)?.toDouble() ?? 0.0,
                  'reps': (setMap['reps'] as num?)?.toInt() ?? 0,
                  'set_type': setMap['set_type']?.toString() ?? 'normal',
                  'rpe': (setMap['rpe'] as num?)?.toDouble(),
                  'is_completed': setMap['is_completed'] == true,
                });
              }
            }
            await _api.finishWorkout(wid, {
              'name': workoutData['name'],
              'duration_seconds': workoutData['duration_seconds'] ?? 0,
              'notes': workoutData['notes'],
            });
            break;
        }
        if (m.id != null) await _db.deleteMutation(m.id!);
        synced++;
      } catch (_) {
        if (m.id != null) await _db.incrementRetry(m.id!);
      }
    }

    final remaining = await _db.getPendingCount();
    state = state.copyWith(
      isSyncing: false,
      pendingCount: remaining,
      justSynced: synced > 0,
    );
    if (synced > 0) {
      Future.delayed(const Duration(seconds: 4), () {
        if (mounted) state = state.copyWith(justSynced: false);
      });
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}

final syncManagerProvider = StateNotifierProvider<SyncManager, SyncStatus>((ref) {
  final api = ref.watch(apiClientProvider);
  return SyncManager(api, AppDatabase.instance);
});
