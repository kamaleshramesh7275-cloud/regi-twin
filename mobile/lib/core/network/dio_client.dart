import 'dart:io';
import 'package:dio/dio.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../config/app_config.dart';
import '../storage/app_database.dart';

/// Unified REST client wrapping all FastAPI endpoints with SQLite cache fallbacks
/// and a fast-fail reachability circuit breaker when the backend host is offline.
class PhysioApiClient {
  final Dio _dio;
  final AppDatabase _db;

  static DateTime? _unreachableUntil;

  PhysioApiClient(this._dio, this._db);

  String get baseUrl => _dio.options.baseUrl;

  /// Clears the offline circuit breaker so the next request probes the server live.
  static void resetReachabilityState() {
    _unreachableUntil = null;
  }

  void resetReachability() => resetReachabilityState();

  static bool get isTemporarilyUnreachable =>
      _unreachableUntil != null && DateTime.now().isBefore(_unreachableUntil!);

  static void markUnreachable() {
    _unreachableUntil = DateTime.now().add(const Duration(seconds: 15));
  }

  Future<T?> readLocalCache<T>(String key) => _db.getCache<T>(key);

  Future<Map<String, dynamic>> _getCachedMap(
    String path,
    String cacheKey, {
    Map<String, dynamic>? queryParameters,
    Map<String, dynamic>? fallback,
  }) async {
    try {
      final res = await _dio.get(path, queryParameters: queryParameters);
      final data = Map<String, dynamic>.from(res.data as Map);
      await _db.setCache(cacheKey, data);
      return data;
    } catch (_) {
      final cached = await _db.getCache<Map<String, dynamic>>(cacheKey);
      if (cached != null) return cached;
      if (fallback != null) return fallback;
      rethrow;
    }
  }

  Future<List<dynamic>> _getCachedList(
    String path,
    String cacheKey, {
    Map<String, dynamic>? queryParameters,
    bool returnEmptyOnMiss = true,
  }) async {
    try {
      final res = await _dio.get(path, queryParameters: queryParameters);
      final data = List<dynamic>.from(res.data as List);
      await _db.setCache(cacheKey, data);
      return data;
    } catch (_) {
      final cached = await _db.getCache<List<dynamic>>(cacheKey);
      if (cached != null) return cached;
      if (returnEmptyOnMiss) return <dynamic>[];
      rethrow;
    }
  }

  Future<bool> checkHealth() async {
    resetReachabilityState();
    try {
      final res = await _dio.get(
        '/api/health',
        options: Options(extra: const {'bypassCircuitBreaker': true}),
      );
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  // ── Users & Onboarding ─────────────────────────────────────────────────────

  Future<Map<String, dynamic>> createUser(Map<String, dynamic> payload) async {
    final res = await _dio.post('/users/', data: payload);
    return Map<String, dynamic>.from(res.data as Map);
  }

  Future<Map<String, dynamic>?> getUser(String userId) async {
    try {
      final res = await _dio.get('/users/$userId');
      return Map<String, dynamic>.from(res.data as Map);
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>> patchUser(String userId, Map<String, dynamic> payload) async {
    final res = await _dio.patch('/users/$userId', data: payload);
    return Map<String, dynamic>.from(res.data as Map);
  }

  Future<Map<String, dynamic>> submitTriage(String userId, int score, String answersJson) async {
    final res = await _dio.post('/users/triage/$userId', data: {
      'score': score,
      'answers_json': answersJson,
    });
    return Map<String, dynamic>.from(res.data as Map);
  }

  // ── Dashboard & Analytics ──────────────────────────────────────────────────

  Future<Map<String, dynamic>> getDashboard(String userId) async {
    final cacheKey = 'dashboard_$userId';
    try {
      final res = await _dio.get('/analytics/dashboard/$userId', queryParameters: {
        'min_hours_ago': 1,
        'max_hours_ago': 10,
      });
      final data = Map<String, dynamic>.from(res.data as Map);
      await _db.setCache(cacheKey, data);
      return data;
    } catch (_) {
      final cached = await _db.getCache<Map<String, dynamic>>(cacheKey);
      if (cached != null) return cached;
      rethrow;
    }
  }

  Future<Map<String, dynamic>> getAnalyticsSummary(String userId) async {
    final cacheKey = 'analytics_summary_$userId';
    try {
      final res = await _dio.get('/analytics/summary/$userId', queryParameters: {
        'min_hours_ago': 1,
        'max_hours_ago': 10,
      });
      final data = Map<String, dynamic>.from(res.data as Map);
      await _db.setCache(cacheKey, data);
      return data;
    } catch (_) {
      final cached = await _db.getCache<Map<String, dynamic>>(cacheKey);
      if (cached != null) return cached;
      rethrow;
    }
  }

  Future<Map<String, dynamic>> getInjuryRisk(String userId) async {
    final cacheKey = 'injury_risk_$userId';
    try {
      final res = await _dio.get('/analytics/injury-risk/$userId');
      final data = Map<String, dynamic>.from(res.data as Map);
      await _db.setCache(cacheKey, data);
      return data;
    } catch (_) {
      final cached = await _db.getCache<Map<String, dynamic>>(cacheKey);
      if (cached != null) return cached;
      rethrow;
    }
  }

  Future<List<dynamic>> getDynamicProjections(String userId) async {
    final cacheKey = 'projections_$userId';
    try {
      final res = await _dio.get('/analytics/projections/$userId');
      final list = List<dynamic>.from(res.data as List);
      await _db.setCache(cacheKey, list);
      return list;
    } catch (_) {
      final cached = await _db.getCache<List<dynamic>>(cacheKey);
      if (cached != null) return cached;
      rethrow;
    }
  }

  Future<String> getWeeklyLetter(String userId) async {
    final cacheKey = 'weekly_letter_$userId';
    try {
      final res = await _dio.post(
        '/analytics/weekly-letter/$userId',
        options: Options(extra: const {'respectCircuitBreaker': true}),
      );
      final letter = (res.data as Map)['letter']?.toString() ?? '';
      if (letter.isNotEmpty) await _db.setCache(cacheKey, letter);
      return letter;
    } catch (_) {
      final cached = await _db.getCache<String>(cacheKey);
      if (cached != null && cached.isNotEmpty) return cached;
      rethrow;
    }
  }

  Future<String> getDeepInsights(String userId) async {
    final res = await getDeepInsightsFull(userId);
    return res['insights']?.toString() ?? '';
  }

  Future<Map<String, dynamic>> getDeepInsightsFull(String userId) async {
    final cacheKey = 'deep_insights_$userId';
    try {
      final res = await _dio.post(
        '/analytics/deep-insights/$userId',
        options: Options(
          receiveTimeout: const Duration(seconds: 20),
          extra: const {'respectCircuitBreaker': true},
        ),
      );
      final map = Map<String, dynamic>.from(res.data as Map);
      final text = map['insights']?.toString() ?? '';
      if (text.isNotEmpty) await _db.setCache(cacheKey, text);
      if (map['metrics'] is Map) {
        await _db.setCache('latest_deep_metrics_$userId', map['metrics']);
      }
      return map;
    } catch (_) {
      final cached = await _db.getCache<String>(cacheKey);
      final cachedMetrics = await _db.getCache<Map<String, dynamic>>('latest_deep_metrics_$userId');
      if (cached != null && cached.isNotEmpty) {
        return {
          'insights': cached,
          if (cachedMetrics != null) 'metrics': cachedMetrics,
        };
      }
      rethrow;
    }
  }

  Future<String> chatWithTwin(String userId, List<Map<String, String>> messages) async {
    final res = await _dio.post(
      '/analytics/chat/$userId',
      data: {'messages': messages},
      options: Options(receiveTimeout: const Duration(seconds: 25)),
    );
    return (res.data as Map)['response']?.toString() ?? '';
  }

  Future<List<Map<String, dynamic>>> getChatHistory(String userId) async {
    final raw = await _getCachedList('/analytics/chat/history/$userId', 'chat_history_$userId');
    return List<Map<String, dynamic>>.from(
      raw.map((e) => Map<String, dynamic>.from(e as Map)),
    );
  }

  Future<void> clearChatHistory(String userId) async {
    await _dio.delete('/analytics/chat/history/$userId');
  }

  Future<Map<String, dynamic>> simulateActivity(
    String userId, {
    required String activityType,
    required int durationMins,
    required String intensity,
  }) async {
    final res = await _dio.post('/analytics/simulate/$userId', data: {
      'activity_type': activityType,
      'duration_mins': durationMins,
      'intensity': intensity,
    });
    return Map<String, dynamic>.from(res.data as Map);
  }

  Future<List<dynamic>> getLeaderboard({String? userId}) =>
      _getCachedList(
        '/analytics/leaderboard',
        'leaderboard_${userId ?? 'all'}',
        queryParameters: {if (userId != null) 'user_id': userId},
      );

  Future<List<dynamic>> getAchievements(String userId) =>
      _getCachedList('/analytics/achievements/$userId', 'achievements_$userId');

  Future<List<dynamic>> getExternalApps(String userId) =>
      _getCachedList(
        '/analytics/external-apps/$userId',
        'external_apps_$userId',
        queryParameters: const {'min_hours_ago': 1, 'max_hours_ago': 10},
      );

  Future<Map<String, dynamic>> calculateDynamicRisk(
    Map<String, dynamic> baseRisk,
    Map<String, dynamic> fitData,
  ) async {
    final res = await _dio.post(
      '/analytics/dynamic-risk',
      data: {
        'base_risk': baseRisk,
        'fit_data': fitData,
      },
      options: Options(extra: const {'respectCircuitBreaker': true}),
    );
    return Map<String, dynamic>.from(res.data as Map);
  }

  Future<List<int>> downloadClinicalReportPdf(String userId) async {
    final res = await _dio.get<List<int>>(
      '/analytics/report/pdf/$userId',
      options: Options(responseType: ResponseType.bytes, receiveTimeout: const Duration(seconds: 30)),
    );
    return res.data ?? [];
  }

  // ── Vision Sessions & Replay ───────────────────────────────────────────────

  Future<Map<String, dynamic>> submitVisionSession(Map<String, dynamic> payload) async {
    final res = await _dio.post('/sessions/vision', data: payload);
    return Map<String, dynamic>.from(res.data as Map);
  }

  Future<List<dynamic>> getSessionHistory(String userId) async {
    final cacheKey = 'sessions_history_$userId';
    try {
      final res = await _dio.get('/sessions/history/$userId', queryParameters: {
        'min_hours_ago': 1,
        'max_hours_ago': 10,
      });
      final serverList = List<dynamic>.from(res.data as List);
      final existingCached = await _db.getCache<List<dynamic>>(cacheKey) ?? <dynamic>[];
      final localUnsynced = existingCached
          .where((e) => e is Map && e['id']?.toString().startsWith('local_') == true)
          .toList();
      final merged = [...localUnsynced, ...serverList];
      await _db.setCache(cacheKey, merged);
      return merged;
    } catch (_) {
      final cached = await _db.getCache<List<dynamic>>(cacheKey);
      if (cached != null) return cached;
      return [];
    }
  }

  Future<Map<String, dynamic>> getCaptureReplay(String sessionId) async {
    final cacheKey = 'capture_replay_$sessionId';
    try {
      final res = await _dio.get('/captures/$sessionId/replay');
      final data = Map<String, dynamic>.from(res.data as Map);
      await _db.setCache(cacheKey, data);
      return data;
    } catch (_) {
      final cached = await _db.getCache<Map<String, dynamic>>(cacheKey);
      if (cached != null) return cached;
      rethrow;
    }
  }

  // ── Wearables & Health Connect ─────────────────────────────────────────────

  Future<Map<String, dynamic>> syncWearableData(String userId, Map<String, dynamic> payload) async {
    final res = await _dio.post('/wearables/sync/$userId', data: payload);
    return Map<String, dynamic>.from(res.data as Map);
  }

  Future<Map<String, dynamic>> getLatestWearable(String userId) async {
    final cacheKey = 'wearable_latest_$userId';
    try {
      final res = await _dio.get('/wearables/latest/$userId');
      final data = Map<String, dynamic>.from(res.data as Map);
      await _db.setCache(cacheKey, data);
      return data;
    } catch (_) {
      final cached = await _db.getCache<Map<String, dynamic>>(cacheKey);
      return cached ?? {'source': 'not_synced'};
    }
  }

  Future<List<dynamic>> getWearableHistory(String userId, {int limit = 7}) =>
      _getCachedList(
        '/wearables/history/$userId',
        'wearable_history_${userId}_$limit',
        queryParameters: {'limit': limit},
      );

  Future<Map<String, dynamic>> syncHealthConnect(
    String userId,
    List<dynamic> workouts,
    dynamic nutrition,
  ) async {
    final res = await _dio.post('/health-connect/sync/$userId', data: {
      'workouts': workouts,
      'nutrition': nutrition,
    });
    return Map<String, dynamic>.from(res.data as Map);
  }

  Future<Map<String, dynamic>> importWearableCsv(String userId, File file) async {
    final form = FormData.fromMap({
      'file': await MultipartFile.fromFile(file.path, filename: file.uri.pathSegments.last),
    });
    final res = await _dio.post('/wearable/import-csv/$userId', data: form);
    return Map<String, dynamic>.from(res.data as Map);
  }

  // ── Exercises & Workouts ───────────────────────────────────────────────────

  Future<List<dynamic>> getExercises({String? category, String? equipment, String? search}) async {
    final query = <String, dynamic>{};
    if (category != null && category.isNotEmpty) query['category'] = category;
    if (equipment != null && equipment.isNotEmpty) query['equipment'] = equipment;
    if (search != null && search.isNotEmpty) query['search'] = search;
    final cacheKey = 'exercises_${category ?? ''}_${equipment ?? ''}_${search ?? ''}';

    try {
      final res = await _dio.get('/exercises', queryParameters: query);
      final data = List<dynamic>.from(res.data as List);
      await _db.setCache(cacheKey, data);
      return data;
    } catch (_) {
      final cached = await _db.getCache<List<dynamic>>(cacheKey);
      if (cached != null) return cached;
      rethrow;
    }
  }

  Future<List<dynamic>> getWorkouts(String userId, {int limit = 50}) async {
    final cacheKey = 'workouts_$userId';
    try {
      final res = await _dio.get('/workouts/$userId', queryParameters: {'limit': limit});
      final data = List<dynamic>.from(res.data as List);
      await _db.setCache(cacheKey, data);
      return data;
    } catch (_) {
      final cached = await _db.getCache<List<dynamic>>(cacheKey);
      if (cached != null) return cached;
      return [];
    }
  }

  Future<Map<String, dynamic>> createWorkout(String userId, Map<String, dynamic> data) async {
    final res = await _dio.post('/workouts/$userId', data: data);
    return Map<String, dynamic>.from(res.data as Map);
  }

  Future<Map<String, dynamic>> addWorkoutExercise(String workoutId, Map<String, dynamic> data) async {
    final res = await _dio.post('/workouts/$workoutId/exercises', data: data);
    return Map<String, dynamic>.from(res.data as Map);
  }

  Future<Map<String, dynamic>> logSet(
    String workoutId,
    String workoutExerciseId,
    Map<String, dynamic> data,
  ) async {
    final res = await _dio.post('/workouts/$workoutId/exercises/$workoutExerciseId/sets', data: data);
    return Map<String, dynamic>.from(res.data as Map);
  }

  Future<Map<String, dynamic>> finishWorkout(String workoutId, Map<String, dynamic> data) async {
    final res = await _dio.patch('/workouts/$workoutId', data: data);
    return Map<String, dynamic>.from(res.data as Map);
  }

  Future<void> deleteWorkout(String workoutId) async {
    await _dio.delete('/workouts/$workoutId');
  }

  Future<Map<String, dynamic>> uploadWorkoutImage(String workoutId, File file) async {
    final form = FormData.fromMap({
      'file': await MultipartFile.fromFile(file.path, filename: file.uri.pathSegments.last),
    });
    final res = await _dio.post('/workouts/$workoutId/image', data: form);
    return Map<String, dynamic>.from(res.data as Map);
  }

  Future<List<dynamic>> getWorkoutTemplates(String userId) =>
      _getCachedList('/workouts/$userId/templates', 'workout_templates_$userId');

  Future<Map<String, dynamic>> createWorkoutTemplate(String userId, Map<String, dynamic> data) async {
    final res = await _dio.post('/workouts/$userId/templates', data: data);
    return Map<String, dynamic>.from(res.data as Map);
  }

  Future<Map<String, dynamic>> getWorkoutStats(String userId) =>
      _getCachedMap('/workouts/$userId/stats', 'workout_stats_$userId', fallback: {});

  Future<void> seedWorkoutWeek(String userId) async {
    await _dio.post('/workouts/seed-week/$userId');
  }

  // ── Nutrition, Water & Weight ──────────────────────────────────────────────

  Future<List<dynamic>> searchFoods(String query, {String? category}) async {
    final res = await _dio.get('/foods/search', queryParameters: {
      'q': query,
      if (category != null) 'category': category,
    });
    return List<dynamic>.from(res.data as List);
  }

  Future<Map<String, dynamic>> logNutrition(String userId, Map<String, dynamic> data) async {
    final res = await _dio.post('/nutrition/log/$userId', data: data);
    return Map<String, dynamic>.from(res.data as Map);
  }

  Future<Map<String, dynamic>> uploadMealImage(String logId, File file) async {
    final form = FormData.fromMap({
      'file': await MultipartFile.fromFile(file.path, filename: file.uri.pathSegments.last),
    });
    final res = await _dio.post('/nutrition/log/$logId/image', data: form);
    return Map<String, dynamic>.from(res.data as Map);
  }

  Future<void> deleteNutritionLog(String logId) async {
    await _dio.delete('/nutrition/$logId');
  }

  Future<Map<String, dynamic>> getDailyNutrition(String userId, {String? date}) async {
    final cacheKey = 'nutrition_daily_${userId}_${date ?? 'today'}';
    try {
      final res = await _dio.get('/nutrition/daily/$userId', queryParameters: {
        if (date != null) 'date': date,
      });
      final data = Map<String, dynamic>.from(res.data as Map);
      await _db.setCache(cacheKey, data);
      return data;
    } catch (_) {
      final cached = await _db.getCache<Map<String, dynamic>>(cacheKey);
      if (cached != null) return cached;
      rethrow;
    }
  }

  Future<Map<String, dynamic>> getWeeklyNutrition(String userId) =>
      _getCachedMap(
        '/nutrition/week/$userId',
        'nutrition_weekly_$userId',
        fallback: const {'nutrition': <dynamic>[]},
      );

  Future<void> logWater(String userId, int amountMl, {String? date}) async {
    await _dio.post('/nutrition/water/$userId', data: {
      'amount_ml': amountMl,
      if (date != null) 'date': date,
    });
  }

  Future<void> logWeight(String userId, double weightKg, {String? date}) async {
    await _dio.post('/nutrition/weight/$userId', data: {
      'weight_kg': weightKg,
      if (date != null) 'date': date,
    });
  }

  Future<List<dynamic>> getWeightHistory(String userId, {int limit = 30}) =>
      _getCachedList(
        '/nutrition/weight/$userId',
        'weight_history_${userId}_$limit',
        queryParameters: {'limit': limit},
      );

  Future<void> seedNutritionWeek(String userId) async {
    await _dio.post('/nutrition/seed-week/$userId');
  }

  // ── Pain, Programs, Medications, Readiness & Community ─────────────────────

  Future<void> logPain(String userId, String zone, int score) async {
    await _dio.post('/pain/log/$userId', data: {'zone': zone, 'score': score});
  }

  Future<List<dynamic>> getPainHistory(String userId) =>
      _getCachedList(
        '/pain/history/$userId',
        'pain_history_$userId',
        queryParameters: const {'min_hours_ago': 1, 'max_hours_ago': 10},
      );

  Future<Map<String, dynamic>> generateProgram(String userId) async {
    final res = await _dio.post(
      '/programs/generate/$userId',
      options: Options(extra: const {'respectCircuitBreaker': true}),
    );
    return Map<String, dynamic>.from(res.data as Map);
  }

  Future<List<dynamic>> getMedications(String userId) =>
      _getCachedList('/medications/$userId', 'medications_$userId');

  Future<Map<String, dynamic>> addMedication(String userId, Map<String, dynamic> data) async {
    final res = await _dio.post('/medications/$userId', data: data);
    return Map<String, dynamic>.from(res.data as Map);
  }

  Future<Map<String, dynamic>> toggleMedication(String medId) async {
    final res = await _dio.patch('/medications/$medId/toggle');
    return Map<String, dynamic>.from(res.data as Map);
  }

  Future<void> deleteMedication(String medId) async {
    await _dio.delete('/medications/$medId');
  }

  Future<Map<String, dynamic>> getReadinessSurvey(String userId) =>
      _getCachedMap('/analytics/readiness/$userId', 'readiness_$userId', fallback: {});

  Future<void> submitReadinessSurvey(String userId, Map<String, dynamic> data) async {
    await _dio.post('/analytics/readiness/survey/$userId', data: data);
  }

  Future<List<dynamic>> getCommunityPosts({int limit = 30}) =>
      _getCachedList('/community/posts', 'community_posts_$limit', queryParameters: {'limit': limit});

  Future<Map<String, dynamic>> createCommunityPost(String userId, Map<String, dynamic> data) async {
    final res = await _dio.post('/community/posts/$userId', data: data);
    return Map<String, dynamic>.from(res.data as Map);
  }

  Future<Map<String, dynamic>> likeCommunityPost(String postId) async {
    final res = await _dio.post('/community/posts/$postId/like');
    return Map<String, dynamic>.from(res.data as Map);
  }

  // ── Clinic OCR Portal & Therapist Roster ───────────────────────────────────

  Future<Map<String, dynamic>> uploadClinicReport(
    String userId,
    File file, {
    String? labName,
    String? reportType,
    String? reportDate,
  }) async {
    final form = FormData.fromMap({
      'file': await MultipartFile.fromFile(file.path, filename: file.uri.pathSegments.last),
      'user_id': userId,
      if (labName != null && labName.isNotEmpty) 'lab_name': labName,
      if (reportType != null) 'report_type': reportType,
      if (reportDate != null) 'report_date': reportDate,
    });
    final res = await _dio.post(
      '/api/clinic/reports/upload',
      data: form,
      options: Options(receiveTimeout: const Duration(seconds: 60)),
    );
    return Map<String, dynamic>.from(res.data as Map);
  }

  Future<List<dynamic>> getClinicReports(String userId) =>
      _getCachedList('/api/clinic/reports/$userId', 'clinic_reports_$userId');

  Future<Map<String, dynamic>> confirmClinicReport(String reportId, Map<String, dynamic> payload) async {
    final res = await _dio.post('/api/clinic/reports/$reportId/confirm', data: payload);
    return Map<String, dynamic>.from(res.data as Map);
  }

  Future<void> deleteClinicReport(String reportId) async {
    await _dio.delete('/api/clinic/reports/$reportId');
  }

  Future<Map<String, dynamic>> getClinicMetricTrends(String userId) =>
      _getCachedMap('/api/clinic/metrics/trends/$userId', 'clinic_trends_$userId', fallback: const {'metrics': <dynamic>[]});

  Future<List<dynamic>> getClinicNotifications(String userId) =>
      _getCachedList('/api/clinic/notifications/$userId', 'clinic_alerts_$userId');

  Future<void> markClinicNotificationRead(dynamic alertId) async {
    await _dio.patch('/api/clinic/notifications/$alertId/read');
  }

  Future<void> seedClinicDemo(String userId) async {
    await _dio.post('/api/clinic/seed-demo/$userId');
  }

  Future<List<dynamic>> getCaseNotes(String userId) =>
      _getCachedList('/clinic/casenotes/$userId', 'clinic_notes_$userId');

  Future<Map<String, dynamic>> createCaseNote(String userId, String note) async {
    final res = await _dio.post('/clinic/casenotes/$userId', data: {'note': note});
    return Map<String, dynamic>.from(res.data as Map);
  }

  Future<List<dynamic>> getClinicRoster({String adminKey = 'physiotwin-admin-2026'}) =>
      _getCachedList('/clinic/roster', 'clinic_roster', queryParameters: {'admin_key': adminKey});

  Future<Map<String, dynamic>> getPatientSummary(
    String userId, {
    String adminKey = 'physiotwin-admin-2026',
  }) async {
    final res = await _dio.get('/clinic/patient/$userId', queryParameters: {'admin_key': adminKey});
    return Map<String, dynamic>.from(res.data as Map);
  }

  // ── Strain Soreness & Rehab Program Progress ──────────────────────────────

  Future<Map<String, dynamic>> getMuscleSoreness(String userId) =>
      _getCachedMap('/strain/soreness/$userId', 'soreness_$userId', fallback: {});

  Future<Map<String, dynamic>> saveMuscleSoreness(
    String userId, {
    required Map<String, int> zoneScores,
    required int sessionRpe,
    String? notes,
  }) async {
    final res = await _dio.post('/strain/soreness/$userId', data: {
      'zone_scores': zoneScores,
      'session_rpe': sessionRpe,
      if (notes != null) 'notes': notes,
    });
    return Map<String, dynamic>.from(res.data as Map);
  }

  Future<Map<String, dynamic>> getProgramProgress(String userId) =>
      _getCachedMap('/programs/progress/$userId', 'program_progress_$userId', fallback: {});

  Future<Map<String, dynamic>> saveProgramProgress(
    String userId,
    Map<String, dynamic> payload,
  ) async {
    final res = await _dio.post('/programs/progress/$userId', data: payload);
    return Map<String, dynamic>.from(res.data as Map);
  }
}

final dioProvider = Provider<Dio>((ref) {
  final baseUrl = ref.watch(apiBaseUrlProvider);
  PhysioApiClient.resetReachabilityState();
  final dio = Dio(
    BaseOptions(
      baseUrl: baseUrl,
      connectTimeout: const Duration(seconds: 3),
      receiveTimeout: const Duration(seconds: 7),
      headers: const {'Content-Type': 'application/json'},
    ),
  );
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) async {
        final isReadCall =
            options.method.toUpperCase() == 'GET' || options.extra['respectCircuitBreaker'] == true;
        if (options.extra['bypassCircuitBreaker'] != true &&
            isReadCall &&
            PhysioApiClient.isTemporarilyUnreachable) {
          handler.reject(
            DioException.connectionError(
              requestOptions: options,
              reason: 'Backend host temporarily unreachable; using local SQLite cache.',
            ),
          );
          return;
        }
        try {
          if (Firebase.apps.isNotEmpty) {
            final fbUser = FirebaseAuth.instance.currentUser;
            if (fbUser != null) {
              final token = await fbUser
                  .getIdToken()
                  .timeout(const Duration(seconds: 2), onTimeout: () => null);
              if (token != null && token.isNotEmpty) {
                options.headers['Authorization'] = 'Bearer $token';
              }
            }
          }
        } catch (_) {
          // Safe fallback in offline / demo / test contexts.
        }
        handler.next(options);
      },
      onResponse: (response, handler) {
        PhysioApiClient.resetReachabilityState();
        handler.next(response);
      },
      onError: (e, handler) {
        if (e.type == DioExceptionType.connectionError ||
            e.type == DioExceptionType.connectionTimeout) {
          PhysioApiClient.markUnreachable();
        }
        handler.next(e);
      },
    ),
  );
  return dio;
});

final apiClientProvider = Provider<PhysioApiClient>((ref) {
  final dio = ref.watch(dioProvider);
  return PhysioApiClient(dio, AppDatabase.instance);
});
