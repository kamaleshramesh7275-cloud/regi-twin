import 'package:health/health.dart';
import '../../core/network/dio_client.dart';
import '../../core/storage/app_database.dart';

class VitalReadingModel {
  final String id;
  final String type; // heart_rate | hrv | spo2 | steps | sleep | readiness
  final double value;
  final String unit;
  final String timestamp;
  final String source;
  final String? note;

  const VitalReadingModel({
    required this.id,
    required this.type,
    required this.value,
    required this.unit,
    required this.timestamp,
    required this.source,
    this.note,
  });

  factory VitalReadingModel.fromDb(Map<String, dynamic> row) => VitalReadingModel(
        id: row['id'].toString(),
        type: row['type'].toString(),
        value: (row['value'] as num).toDouble(),
        unit: row['unit'].toString(),
        timestamp: row['timestamp'].toString(),
        source: row['source'].toString(),
        note: row['note']?.toString(),
      );
}

class HealthConnectAvailabilityResult {
  final bool available;
  final String status;
  final String message;

  const HealthConnectAvailabilityResult({
    required this.available,
    required this.status,
    required this.message,
  });
}

class HealthConnectSyncResult {
  final bool success;
  final int readingsCount;
  final Map<String, dynamic> snapshot;
  final String? error;

  const HealthConnectSyncResult({
    required this.success,
    required this.readingsCount,
    required this.snapshot,
    this.error,
  });
}

/// Native Android Health Connect service replacing @capgo/capacitor-health.
class HealthConnectService {
  final Health _health = Health();
  final PhysioApiClient _api;
  final AppDatabase _db;

  static const List<HealthDataType> _readTypes = [
    HealthDataType.HEART_RATE,
    HealthDataType.HEART_RATE_VARIABILITY_RMSSD,
    HealthDataType.BLOOD_OXYGEN,
    HealthDataType.SLEEP_SESSION,
    HealthDataType.STEPS,
    HealthDataType.WORKOUT,
    HealthDataType.NUTRITION,
  ];

  HealthConnectService(this._api, this._db);

  Future<HealthConnectAvailabilityResult> checkAvailability() async {
    try {
      await _health.configure();
      final available = await _health.isHealthConnectAvailable();
      if (available) {
        return const HealthConnectAvailabilityResult(
          available: true,
          status: 'available',
          message: 'Android Health Connect is active and ready.',
        );
      }
      return const HealthConnectAvailabilityResult(
        available: false,
        status: 'not_installed',
        message: 'Health Connect is not installed or needs update on this device.',
      );
    } catch (e) {
      return HealthConnectAvailabilityResult(
        available: false,
        status: 'not_supported',
        message: 'Health Connect check failed: $e',
      );
    }
  }

  Future<bool> requestPermissions() async {
    await _health.configure();
    final perms = List<HealthDataAccess>.filled(_readTypes.length, HealthDataAccess.READ);
    return _health.requestAuthorization(_readTypes, permissions: perms);
  }

  Future<void> installHealthConnect() async {
    await _health.installHealthConnect();
  }

  Future<HealthConnectSyncResult> syncVitals(String userId, {int lookbackDays = 7}) async {
    try {
      await _health.configure();
      final now = DateTime.now();
      final start = now.subtract(Duration(days: lookbackDays));
      final points = await _health.getHealthDataFromTypes(
        types: _readTypes,
        startTime: start,
        endTime: now,
      );

      final clean = _health.removeDuplicates(points);
      double? latestHr;
      double? latestHrv;
      double? latestSpo2;
      double totalSleepMins = 0;
      int totalSteps = 0;
      int savedCount = 0;
      final hcWorkouts = <Map<String, dynamic>>[];
      double hcCalories = 0;
      double hcProtein = 0;

      for (final p in clean) {
        final ts = p.dateTo.toIso8601String();
        final numVal = (p.value is NumericHealthValue)
            ? (p.value as NumericHealthValue).numericValue.toDouble()
            : 0.0;

        if (p.type == HealthDataType.HEART_RATE && numVal > 0) {
          latestHr = numVal.roundToDouble();
          await _db.saveLocalVital(
            id: 'hc-hr-$ts',
            userId: userId,
            type: 'heart_rate',
            value: latestHr,
            unit: 'bpm',
            timestamp: ts,
            source: 'healthConnect',
          );
          savedCount++;
        } else if (p.type == HealthDataType.HEART_RATE_VARIABILITY_RMSSD && numVal > 0) {
          latestHrv = double.parse(numVal.toStringAsFixed(1));
          await _db.saveLocalVital(
            id: 'hc-hrv-$ts',
            userId: userId,
            type: 'hrv',
            value: latestHrv,
            unit: 'ms',
            timestamp: ts,
            source: 'healthConnect',
          );
          savedCount++;
        } else if (p.type == HealthDataType.BLOOD_OXYGEN && numVal > 0) {
          final pct = numVal <= 1.0 ? (numVal * 100).roundToDouble() : numVal.roundToDouble();
          latestSpo2 = pct;
          await _db.saveLocalVital(
            id: 'hc-spo2-$ts',
            userId: userId,
            type: 'spo2',
            value: pct,
            unit: '%',
            timestamp: ts,
            source: 'healthConnect',
          );
          savedCount++;
        } else if (p.type == HealthDataType.SLEEP_SESSION) {
          final mins = p.dateTo.difference(p.dateFrom).inMinutes.toDouble();
          if (mins > 0) {
            totalSleepMins += mins;
            await _db.saveLocalVital(
              id: 'hc-sleep-$ts',
              userId: userId,
              type: 'sleep',
              value: double.parse((mins / 60.0).toStringAsFixed(1)),
              unit: 'hrs',
              timestamp: ts,
              source: 'healthConnect',
            );
            savedCount++;
          }
        } else if (p.type == HealthDataType.STEPS && numVal > 0) {
          totalSteps += numVal.round();
        } else if (p.type == HealthDataType.WORKOUT) {
          final durMins = p.dateTo.difference(p.dateFrom).inMinutes.clamp(1, 600);
          try {
            final j = (p.value as dynamic).toJson() as Map<String, dynamic>;
            final act = (j['workoutActivityType'] ?? 'Workout').toString();
            final kcal = (j['totalEnergyBurned'] as num?)?.toDouble() ?? durMins * 6.0;
            hcWorkouts.add({
              'name': act.replaceAll('_', ' '),
              'duration_min': durMins,
              'calories_burned': kcal.round(),
              'load': durMins >= 45 ? 'High' : 'Medium',
            });
          } catch (_) {
            hcWorkouts.add({'name': 'Health Connect Session', 'duration_min': durMins, 'load': 'Medium'});
          }
          savedCount++;
        } else if (p.type == HealthDataType.NUTRITION) {
          try {
            final j = (p.value as dynamic).toJson() as Map<String, dynamic>;
            hcCalories += (j['calories'] as num?)?.toDouble() ?? 0.0;
            hcProtein += (j['protein'] as num?)?.toDouble() ?? 0.0;
            savedCount++;
          } catch (_) {}
        }
      }

      if (totalSteps > 0) {
        await _db.saveLocalVital(
          id: 'hc-steps-${now.toIso8601String().split('T').first}',
          userId: userId,
          type: 'steps',
          value: totalSteps.toDouble(),
          unit: 'steps',
          timestamp: now.toIso8601String(),
          source: 'healthConnect',
        );
        savedCount++;
      }

      final sleepHours = totalSleepMins > 0
          ? double.parse((totalSleepMins / 60.0).toStringAsFixed(1))
          : null;
      final sleepScore = sleepHours != null
          ? ((sleepHours / 8.0) * 88).round().clamp(0, 100)
          : null;

      final snapshot = <String, dynamic>{
        'source': 'google_health_connect',
        if (latestHr != null) 'heart_rate': latestHr,
        if (latestHrv != null) 'hrv': latestHrv,
        if (latestSpo2 != null) 'spo2': latestSpo2,
        if (totalSteps > 0) 'steps': totalSteps,
        if (sleepHours != null) 'sleep_hours': sleepHours,
        if (sleepScore != null) 'sleep_score': sleepScore,
      };

      try {
        await _api.syncWearableData(userId, snapshot);
        if (hcWorkouts.isNotEmpty || hcCalories > 0) {
          await _api.syncHealthConnect(
            userId,
            hcWorkouts,
            hcCalories > 0
                ? {
                    'calories': hcCalories.round(),
                    'avg_protein': hcProtein.round(),
                    'protein': hcProtein >= 120 ? 'Optimal' : 'Moderate',
                  }
                : null,
          );
        }
      } catch (_) {}

      return HealthConnectSyncResult(
        success: true,
        readingsCount: savedCount,
        snapshot: snapshot,
      );
    } catch (e) {
      return HealthConnectSyncResult(
        success: false,
        readingsCount: 0,
        snapshot: const {},
        error: e.toString(),
      );
    }
  }
}
