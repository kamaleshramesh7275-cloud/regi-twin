import 'dart:convert';
import 'dart:math' as math;
import '../storage/app_database.dart';

/// Deterministic local Digital Twin & post-scan biomechanics computation engine.
/// Keeps Dashboard, 3D Twin, Analytics, Captures Replay, and Insights immediately
/// up-to-date right after every scan — both online and offline.
class LocalTwinEngine {
  static const List<String> allZoneIds = [
    'head', 'neck', 'chest', 'lumbar',
    'left_shoulder', 'right_shoulder',
    'left_arm', 'right_arm',
    'left_forearm', 'right_forearm',
    'left_hip', 'right_hip',
    'left_thigh', 'right_thigh',
    'left_knee', 'right_knee',
    'left_shin', 'right_shin',
    'left_ankle', 'right_ankle',
  ];

  static double taskRomRef(String? taskType) {
    final t = (taskType ?? '').toLowerCase();
    if (t.contains('posture') || t.contains('static')) return 180.0;
    if (t.contains('bicep') || t.contains('curl')) return 145.0;
    return 135.0;
  }

  static double _normUnit(num? val) {
    if (val == null) return 0.0;
    final f = val.toDouble();
    return f <= 1.0 ? f * 100.0 : f;
  }

  static double _toDouble(dynamic v, [double fallback = 0.0]) {
    if (v is num) return v.toDouble();
    if (v is String) return double.tryParse(v) ?? fallback;
    return fallback;
  }

  /// Computes 20 anatomical zone risk scores (0..100) directly from captured angles,
  /// symmetry, and per-frame kinematics stresses.
  static Map<String, double> computeZoneRisksFromScan({
    required String taskType,
    required Map<String, dynamic> angles,
    required double symmetryFrac,
    List<dynamic> kinematics = const [],
  }) {
    final shoulderTilt = _toDouble(angles['Shoulder Tilt'] ?? angles['shoulderTilt']).abs();
    final hipTilt = _toDouble(angles['Hip Tilt'] ?? angles['hipTilt'] ?? angles['Hip Drop']).abs();
    final headFwd = _toDouble(angles['Head Forward'] ?? angles['headForward']).abs();
    final kneeValgus = _toDouble(angles['Knee Valgus'] ?? angles['kneeValgus']).abs();
    final trunkLean = _toDouble(angles['Trunk Lean'] ?? angles['trunkLean']).abs();
    final elbowAng = _toDouble(angles['Elbow Angle'] ?? angles['elbowAngle'], 90.0).abs();

    final symFrac = symmetryFrac > 1.0 ? symmetryFrac / 100.0 : symmetryFrac;
    final asym = math.max(0.0, (1.0 - symFrac) * 100.0);

    final risks = <String, double>{for (final z in allZoneIds) z: 0.0};

    // Blend recorded kinematics frame stresses
    final stressAccum = <String, List<double>>{};
    for (final row in kinematics) {
      if (row is! Map) continue;
      final sMap = row['stress'];
      if (sMap is! Map) continue;
      sMap.forEach((k, v) {
        final zk = k.toString();
        if (risks.containsKey(zk) && v is num) {
          stressAccum.putIfAbsent(zk, () => []).add(v.toDouble());
        }
      });
    }
    stressAccum.forEach((zk, vals) {
      if (vals.isNotEmpty) {
        final avg = vals.reduce((a, b) => a + b) / vals.length;
        risks[zk] = math.min(100.0, (avg * 0.7).roundToDouble());
      }
    });

    void apply(String z, double v) {
      final rounded = v.clamp(0.0, 100.0).roundToDouble();
      risks[z] = math.max(risks[z] ?? 0.0, rounded);
    }

    final neckRisk = (headFwd * 4.5 + shoulderTilt * 1.4).clamp(0.0, 100.0);
    apply('neck', neckRisk);
    apply('head', neckRisk * 0.55);
    apply('chest', (headFwd * 1.8 + shoulderTilt * 2.2 + trunkLean * 1.4).clamp(0.0, 100.0));

    final lSh = (shoulderTilt * 5.8 + asym * 1.2).clamp(0.0, 100.0);
    final rSh = (shoulderTilt * 4.9 + asym * 0.9).clamp(0.0, 100.0);
    apply('left_shoulder', lSh);
    apply('right_shoulder', rSh);

    if (taskType.toLowerCase().contains('bicep') || angles.containsKey('Elbow Angle')) {
      final armStrain = ((135.0 - elbowAng).abs() * 0.5 + shoulderTilt * 3.0 + asym * 1.6).clamp(0.0, 100.0);
      apply('left_arm', armStrain);
      apply('right_arm', armStrain * 0.9);
      apply('left_forearm', armStrain * 0.75);
      apply('right_forearm', armStrain * 0.7);
    } else {
      apply('left_arm', lSh * 0.55);
      apply('right_arm', rSh * 0.55);
      apply('left_forearm', lSh * 0.35);
      apply('right_forearm', rSh * 0.35);
    }

    apply('lumbar', (hipTilt * 4.6 + shoulderTilt * 2.4 + trunkLean * 3.4 + asym * 1.5).clamp(0.0, 100.0));
    apply('left_hip', (hipTilt * 5.2 + asym * 1.3).clamp(0.0, 100.0));
    apply('right_hip', (hipTilt * 4.4 + asym * 0.9).clamp(0.0, 100.0));

    final lKnee = (kneeValgus * 4.4 + hipTilt * 3.2 + asym * 1.7).clamp(0.0, 100.0);
    final rKnee = (kneeValgus * 3.8 + hipTilt * 2.6 + asym * 1.2).clamp(0.0, 100.0);
    apply('left_knee', lKnee);
    apply('right_knee', rKnee);

    final thigh = (kneeValgus * 2.8 + trunkLean * 1.5 + asym * 1.4).clamp(0.0, 100.0);
    apply('left_thigh', thigh);
    apply('right_thigh', thigh * 0.92);
    apply('left_shin', lKnee * 0.55);
    apply('right_shin', rKnee * 0.55);

    final ankle = (hipTilt * 2.4 + kneeValgus * 1.6 + asym * 1.1).clamp(0.0, 100.0);
    apply('left_ankle', ankle);
    apply('right_ankle', ankle * 0.92);

    return risks;
  }

  /// Derives detailed scan metrics & offline deep-insight summary directly from the scan.
  static Map<String, dynamic> buildDeepInsightsFromPayload(
    Map<String, dynamic> payload, {
    double userWeightKg = 72.0,
  }) {
    final taskType = payload['task_type']?.toString() ?? 'Movement Scan';
    final anglesRaw = payload['joint_angles_json']?.toString();
    final angles = (anglesRaw != null && anglesRaw.isNotEmpty)
        ? Map<String, dynamic>.from(jsonDecode(anglesRaw) as Map)
        : <String, dynamic>{};

    final shoulderTilt = _toDouble(angles['Shoulder Tilt'] ?? angles['shoulderTilt']).abs();
    final hipTilt = _toDouble(angles['Hip Tilt'] ?? angles['hipTilt']).abs();
    final headFwd = _toDouble(angles['Head Forward'] ?? angles['headForward']).abs();
    final kneeValgus = _toDouble(angles['Knee Valgus'] ?? angles['kneeValgus']).abs();
    final trunkLean = _toDouble(angles['Trunk Lean'] ?? angles['trunkLean']).abs();

    final symFrac = _toDouble(payload['symmetry'], 0.94);
    final symPct = symFrac <= 1.0 ? symFrac * 100.0 : symFrac;
    final stabFrac = _toDouble(payload['stability'], 0.88);
    final stabPct = stabFrac <= 1.0 ? stabFrac * 100.0 : stabFrac;
    final rom = _toDouble(payload['rom'], 110.0);
    final speed = _toDouble(payload['movement_speed']);
    final speedRpm = (speed > 0 && speed < 5.0) ? speed * 16.0 : speed;

    final kinematics = (payload['kinematics'] as List?) ?? const [];
    final frameVels = <double>[];
    final frameSyms = <double>[];
    for (var i = 0; i < kinematics.length; i++) {
      final f = kinematics[i] as Map;
      final ka = (f['angles'] as Map?) ?? const {};
      final lk = ka['Left Knee'] ?? ka['leftKnee'];
      final rk = ka['Right Knee'] ?? ka['rightKnee'];
      if (lk is num && rk is num) {
        frameSyms.add(math.max(0.0, 100.0 - (lk - rk).abs()));
      }
      if (i > 0) {
        final prev = kinematics[i - 1] as Map;
        final prevKa = (prev['angles'] as Map?) ?? const {};
        final dt = math.max(0.03, ((_toDouble(f['timestamp_ms']) - _toDouble(prev['timestamp_ms'])) / 1000.0));
        final vNow = _toDouble(ka['Knee Valgus'] ?? ka['kneeValgus']);
        final vPrev = _toDouble(prevKa['Knee Valgus'] ?? prevKa['kneeValgus']);
        frameVels.add((vNow - vPrev).abs() / dt);
      }
    }

    final cadenceFactor = speedRpm > 0 ? speedRpm / 16.0 : 0.4;
    final peakAccY = (cadenceFactor * 2.8 + trunkLean * 0.25 + kneeValgus * 0.35).clamp(0.6, 25.0);
    final grfBw = 1.0 + peakAccY / 9.81;
    final grfN = (userWeightKg * (9.81 + peakAccY)).round();

    final spineLumbar = (14.0 + trunkLean * 1.1 + hipTilt * 1.35).clamp(8.0, 45.0);
    final spineThoraco = (20.0 + shoulderTilt * 1.8 + trunkLean * 0.9).clamp(18.0, 60.0);
    final valgusVel = frameVels.isNotEmpty
        ? frameVels.reduce(math.max)
        : (kneeValgus * 3.8 + (1.0 - (stabPct / 100.0)) * 35.0).clamp(4.0, 180.0);
    final angularAccel = (valgusVel / 0.25 * 0.65 + rom * 0.18).clamp(12.0, 450.0);

    double decayPct;
    if (frameSyms.length >= 4) {
      final mid = frameSyms.length ~/ 2;
      final early = frameSyms.sublist(0, mid).reduce((a, b) => a + b) / mid;
      final late = frameSyms.sublist(mid).reduce((a, b) => a + b) / (frameSyms.length - mid);
      decayPct = (early - late).clamp(0.0, 35.0);
    } else {
      decayPct = ((100.0 - symPct) * 0.65 + (1.0 - stabPct / 100.0) * 14.0).clamp(0.0, 28.0);
    }

    final metrics = {
      'bilateral_symmetry': '${symPct.toStringAsFixed(1)}%',
      'ground_reaction_force_bw': '${grfBw.toStringAsFixed(2)} BW',
      'ground_reaction_force_n': '$grfN N',
      'spine_lumbar_flexion': '${spineLumbar.toStringAsFixed(1)}° (L4-L5)',
      'spine_thoracolumbar': '${spineThoraco.toStringAsFixed(1)}°',
      'valgus_velocity': '${valgusVel.toStringAsFixed(1)} °/s',
      'angular_acceleration': '${angularAccel.toStringAsFixed(1)} °/s²',
      'reps_decay': '${decayPct.toStringAsFixed(1)}% Fatigue Drop',
      'shoulder_tilt_deg': double.parse(shoulderTilt.toStringAsFixed(1)),
      'hip_tilt_deg': double.parse(hipTilt.toStringAsFixed(1)),
      'head_forward_deg': double.parse(headFwd.toStringAsFixed(1)),
      'knee_valgus_deg': double.parse(kneeValgus.toStringAsFixed(1)),
      'trunk_lean_deg': double.parse(trunkLean.toStringAsFixed(1)),
      'rom_deg': double.parse(rom.toStringAsFixed(1)),
      'task_type': taskType,
    };

    final insightsText =
        'Biomechanical Summary ($taskType)\n'
        'ROM ${rom.toStringAsFixed(1)}°, Bilateral Symmetry ${symPct.toStringAsFixed(1)}%, Posture Stability ${stabPct.toStringAsFixed(1)}%.\n\n'
        'Measured Deviations\n'
        '• Shoulder Tilt: ${shoulderTilt.toStringAsFixed(1)}° · Hip Tilt: ${hipTilt.toStringAsFixed(1)}°\n'
        '• Head Forward: ${headFwd.toStringAsFixed(1)}° · Trunk Lean: ${trunkLean.toStringAsFixed(1)}°\n'
        '• Knee Valgus Collapse: ${kneeValgus.toStringAsFixed(1)}° (${valgusVel.toStringAsFixed(1)} °/s peak rate)\n'
        '• Peak Ground Reaction Force: ${grfBw.toStringAsFixed(2)} BW ($grfN N) · L4-L5 Flexion: ${spineLumbar.toStringAsFixed(1)}°\n'
        '• Intra-Session Form Decay: ${decayPct.toStringAsFixed(1)}%\n\n'
        'Targeted Focus\n'
        '${kneeValgus > 10 ? "• Prioritize banded hip abduction (clamshells) and slow eccentric step-downs to curb medial knee collapse." : shoulderTilt > 4 ? "• Prioritize scapular retraction wall slides and thoracic extension to level the shoulder girdle." : "• Maintain controlled eccentric tempo and steady core bracing across sets."}';

    return {'insights': insightsText, 'metrics': metrics};
  }

  /// Updates every SQLite screen cache immediately when a scan finishes so Dashboard,
  /// 3D Twin, Analytics, Captures Replay, and Insights never show stale/static numbers.
  static Future<String> persistScanToLocalCaches(
    AppDatabase db,
    String uid,
    Map<String, dynamic> payload, {
    String? serverSessionId,
    Map<String, dynamic>? serverResponse,
    double userWeightKg = 72.0,
  }) async {
    final nowIso = DateTime.now().toIso8601String();
    final sessionId = serverSessionId ?? 'local_${DateTime.now().millisecondsSinceEpoch}';
    final taskType = payload['task_type']?.toString() ?? 'Movement Scan';
    final rom = _toDouble(payload['rom'], 110.0);
    final symFrac = _toDouble(payload['symmetry'], 0.94);
    final stabFrac = _toDouble(payload['stability'], 0.88);
    final speed = _toDouble(payload['movement_speed']);
    final kinematics = (payload['kinematics'] as List?) ?? const [];

    final anglesRaw = payload['joint_angles_json']?.toString();
    final angles = (anglesRaw != null && anglesRaw.isNotEmpty)
        ? Map<String, dynamic>.from(jsonDecode(anglesRaw) as Map)
        : <String, dynamic>{};

    final landmarksRaw = payload['pose_landmarks_json']?.toString();
    final poseLandmarks = (landmarksRaw != null && landmarksRaw.isNotEmpty)
        ? Map<String, dynamic>.from(jsonDecode(landmarksRaw) as Map)
        : <String, dynamic>{'frames': <dynamic>[]};

    // 1. Prepend new session to cached history
    final histKey = 'sessions_history_$uid';
    final existingHist = await db.getCache<List<dynamic>>(histKey) ?? <dynamic>[];
    final sessionItem = {
      'id': sessionId,
      'session_id': sessionId,
      'timestamp': nowIso,
      'task_type': taskType,
      'rom': double.parse(rom.toStringAsFixed(1)),
      'movement_speed': double.parse(speed.toStringAsFixed(1)),
      'symmetry': symFrac,
      'stability': stabFrac,
      'badge': existingHist.isEmpty ? 'Baseline' : 'Latest Scan',
    };
    final updatedHist = [sessionItem, ...existingHist.where((e) => (e as Map)['id'] != sessionId)];
    await db.setCache(histKey, updatedHist);

    // 2. Store replay payload locally so CapturesScreen works offline too
    final anomalies = <Map<String, dynamic>>[];
    if (_toDouble(angles['Knee Valgus'] ?? angles['kneeValgus']).abs() > 12.0) {
      anomalies.add({
        'timestamp_ms': 0,
        'type': 'knee_valgus',
        'description': 'Knee valgus ${(_toDouble(angles['Knee Valgus'] ?? angles['kneeValgus'])).abs().toStringAsFixed(1)}° detected',
      });
    }
    if (_toDouble(angles['Hip Tilt'] ?? angles['hipTilt']).abs() > 7.5) {
      anomalies.add({
        'timestamp_ms': 0,
        'type': 'hip_drop',
        'description': 'Pelvic tilt ${(_toDouble(angles['Hip Tilt'] ?? angles['hipTilt'])).abs().toStringAsFixed(1)}° detected',
      });
    }
    await db.setCache('capture_replay_$sessionId', {
      'session_id': sessionId,
      'task_type': taskType,
      'timestamp': nowIso,
      'pose_landmarks': poseLandmarks,
      'kinematics': kinematics,
      'anomalies': anomalies,
    });

    // 3. Recompute / update zone risks & capability scores
    final computedZones = computeZoneRisksFromScan(
      taskType: taskType,
      angles: angles,
      symmetryFrac: symFrac,
      kinematics: kinematics,
    );
    final serverZonesRaw = serverResponse?['zone_risks'];
    final zoneRisks = <String, double>{...computedZones};
    if (serverZonesRaw is Map) {
      serverZonesRaw.forEach((k, v) {
        if (v is num) zoneRisks[k.toString()] = v.toDouble();
      });
    }

    final recentN = updatedHist.take(5).toList();
    final mobList = <double>[];
    final stabList = <double>[];
    final qualList = <double>[];
    for (final s in recentN) {
      final m = s as Map;
      final r = _toDouble(m['rom']);
      final ref = taskRomRef(m['task_type']?.toString());
      if (r > 0) mobList.add(((r / ref) * 100.0).clamp(5.0, 100.0));
      stabList.add(_normUnit(m['stability'] as num?).clamp(0.0, 100.0));
      qualList.add(_normUnit(m['symmetry'] as num?).clamp(0.0, 100.0));
    }

    final mobility = serverResponse?['mobility'] is num
        ? (serverResponse!['mobility'] as num).toDouble()
        : (mobList.isNotEmpty ? mobList.reduce((a, b) => a + b) / mobList.length : 75.0);
    final stability = serverResponse?['stability'] is num
        ? (serverResponse!['stability'] as num).toDouble()
        : (stabList.isNotEmpty ? stabList.reduce((a, b) => a + b) / stabList.length : 82.0);
    final quality = serverResponse?['quality'] is num
        ? (serverResponse!['quality'] as num).toDouble()
        : (qualList.isNotEmpty ? qualList.reduce((a, b) => a + b) / qualList.length : 90.0);
    final recovery = serverResponse?['recovery'] is num
        ? (serverResponse!['recovery'] as num).toDouble()
        : ((stability * 0.45 + quality * 0.55).clamp(35.0, 95.0));
    final reserve = serverResponse?['reserve'] is num
        ? (serverResponse!['reserve'] as num).toDouble()
        : ((mobility * 0.35 + recovery * 0.65 - math.min(18.0, anomalies.length * 2.5)).clamp(30.0, 92.0));
    final cardio = serverResponse?['cardio'] is num
        ? (serverResponse!['cardio'] as num).toDouble()
        : ((stability * 0.4 + quality * 0.45 + math.min(18.0, speed * 0.5) - 8.0).clamp(40.0, 94.0));

    final chrono = updatedHist.reversed.toList();
    final trendData = chrono.map((item) {
      final m = item as Map;
      final r = _toDouble(m['rom']);
      final ref = taskRomRef(m['task_type']?.toString());
      final ts = DateTime.tryParse(m['timestamp']?.toString() ?? '') ?? DateTime.now();
      return {
        'name': '${ts.month.toString().padLeft(2, '0')}-${ts.day.toString().padLeft(2, '0')} ${ts.hour.toString().padLeft(2, '0')}:${ts.minute.toString().padLeft(2, '0')}',
        'mobility': ((r / ref) * 100.0).clamp(0.0, 100.0).roundToDouble(),
        'stability': _normUnit(m['stability'] as num?).clamp(0.0, 100.0).roundToDouble(),
        'quality': _normUnit(m['symmetry'] as num?).clamp(0.0, 100.0).roundToDouble(),
      };
    }).toList();

    final capMark = ((mobility * 0.20 + stability * 0.25 + quality * 0.20 + cardio * 0.20 + recovery * 0.15) * 10).round();

    // Update dashboard cache
    await db.setCache('dashboard_$uid', {
      'mobility': double.parse(mobility.toStringAsFixed(1)),
      'stability': double.parse(stability.toStringAsFixed(1)),
      'quality': double.parse(quality.toStringAsFixed(1)),
      'cardio': double.parse(cardio.toStringAsFixed(1)),
      'recovery': double.parse(recovery.toStringAsFixed(1)),
      'reserve': double.parse(reserve.toStringAsFixed(1)),
      'confidence': updatedHist.length >= 3 ? 'High' : 'Medium',
      'change_point_alert': stability < 60
          ? 'Stability dipped below 60% (${stability.toStringAsFixed(1)}%). Prioritize controlled balance drills.'
          : (anomalies.isNotEmpty ? anomalies.first['description'] : null),
      'zone_risks': zoneRisks,
      'zone_confidence': {
        for (final z in allZoneIds)
          z: updatedHist.length >= 3 ? 'high' : 'medium',
      },
      'trend_data': trendData,
      'capability_mark': capMark,
      'acwr': 1.0,
      'acwr_risk': 'Sweet Spot',
      'recovery_score': recovery.round(),
    });

    // Update analytics_summary cache (all symmetry & stability in 0..100%)
    final romTrend = chrono.take(12).map((item) {
      final m = item as Map;
      final ts = DateTime.tryParse(m['timestamp']?.toString() ?? '') ?? DateTime.now();
      return {
        'date': '${ts.month}/${ts.day} ${ts.hour}:${ts.minute.toString().padLeft(2, '0')}',
        'rom': double.parse(_toDouble(m['rom']).toStringAsFixed(1)),
        'symmetry': double.parse(_normUnit(m['symmetry'] as num?).toStringAsFixed(1)),
        'stability': double.parse(_normUnit(m['stability'] as num?).toStringAsFixed(1)),
        'task': m['task_type'] ?? 'Scan',
      };
    }).toList();
    final existingSummary = await db.getCache<Map<String, dynamic>>('analytics_summary_$uid') ?? {};
    await db.setCache('analytics_summary_$uid', {
      'rom_trend': romTrend,
      'capability_trend': trendData,
      'pain_trend': existingSummary['pain_trend'] ?? <dynamic>[],
    });

    // Update dynamic projections cache (3m / 6m / 12m)
    List<Map<String, dynamic>> buildProj() {
      Map<String, double> calc(int months, bool treat) {
        final f = months * (1.0 + (100.0 - recovery) / 80.0) * (treat ? 0.35 : 0.7);
        return {
          for (final z in allZoneIds)
            z: (treat
                    ? math.max(5.0, (zoneRisks[z] ?? 0.0) - f * 2.2)
                    : math.min(100.0, (zoneRisks[z] ?? 0.0) + f * 3.0))
                .roundToDouble(),
        };
      }
      return [
        {'horizon': 'In 3 Months', 'months': 3, 'zones': calc(3, false), 'withTreatment': calc(3, true)},
        {'horizon': 'In 6 Months', 'months': 6, 'zones': calc(6, false), 'withTreatment': calc(6, true)},
        {'horizon': 'In 1 Year', 'months': 12, 'zones': calc(12, false), 'withTreatment': calc(12, true)},
      ];
    }
    await db.setCache('projections_$uid', buildProj());

    // Update injury risk cache
    final symPct = _normUnit(symFrac);
    final asymRisk = math.max(0.0, 100.0 - symPct);
    final maxZone = zoneRisks.values.isNotEmpty ? zoneRisks.values.reduce(math.max) : 0.0;
    final riskScore = ((asymRisk * 0.45) + (maxZone * 0.35) + (math.max(0.0, 100.0 - stability) * 0.20)).clamp(0.0, 100.0).round();
    await db.setCache('injury_risk_$uid', {
      'risk_score': riskScore,
      'risk_level': riskScore <= 30 ? 'Low' : (riskScore <= 60 ? 'Moderate' : 'High'),
      'recommendation': riskScore <= 30
          ? 'Measured alignment and symmetry (${symPct.toStringAsFixed(1)}%) support planned training progression.'
          : riskScore <= 60
              ? 'Moderate asymmetry/zone load detected (max ${maxZone.round()}%). Add targeted warm-up stabilization.'
              : 'Elevated strain (${maxZone.round()}% peak zone). Reduce heavy loading and focus on corrective rehab.',
      'acwr': 1.0,
    });

    // Update deep insights & weekly letter caches + latest scan snapshot
    final deep = buildDeepInsightsFromPayload(payload, userWeightKg: userWeightKg);
    await db.setCache('deep_insights_$uid', deep['insights']);
    await db.setCache('latest_scan_meta_$uid', {
      'session_id': sessionId,
      'timestamp': nowIso,
      'task_type': taskType,
      'rom': rom,
      'symmetry_pct': double.parse(symPct.toStringAsFixed(1)),
      'stability_pct': double.parse(_normUnit(stabFrac).toStringAsFixed(1)),
      'angles': angles,
      'metrics': deep['metrics'],
      'zone_risks': zoneRisks,
    });
    await db.setCache(
      'weekly_letter_$uid',
      'Latest $taskType Scan Briefing: Mobility ${mobility.toStringAsFixed(1)}%, Stability ${stability.toStringAsFixed(1)}%, '
      'Movement Quality ${quality.toStringAsFixed(1)}%, Recovery ${recovery.toStringAsFixed(1)}%, Reserve ${reserve.toStringAsFixed(1)}%.\n\n'
      'Measured Posture & Kinematics: Shoulder Tilt ${(_toDouble(angles['Shoulder Tilt'] ?? angles['shoulderTilt'])).toStringAsFixed(1)}°, '
      'Hip Tilt ${(_toDouble(angles['Hip Tilt'] ?? angles['hipTilt'])).toStringAsFixed(1)}°, '
      'Head Forward ${(_toDouble(angles['Head Forward'] ?? angles['headForward'])).toStringAsFixed(1)}°, '
      'Knee Valgus ${(_toDouble(angles['Knee Valgus'] ?? angles['kneeValgus'])).toStringAsFixed(1)}°.',
    );

    return sessionId;
  }
}
