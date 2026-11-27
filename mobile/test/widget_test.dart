import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_mlkit_pose_detection/google_mlkit_pose_detection.dart';
import 'package:physiotwin_app/app/theme.dart';
import 'package:physiotwin_app/features/capture/clinical_risk_engine.dart';
import 'package:physiotwin_app/features/capture/pose_filters.dart';
import 'package:physiotwin_app/features/exercises/exercise_library_screen.dart';
import 'package:physiotwin_app/features/nutrition/nutrition_screen.dart';

PoseLandmark _lm(PoseLandmarkType type, double x, double y, {double z = 0, double likelihood = 0.99}) =>
    PoseLandmark(type: type, x: x, y: y, z: z, likelihood: likelihood);

void main() {
  group('ClinicalRiskEngine', () {
    test('calculates 90 degree joint angle accurately', () {
      final a = _lm(PoseLandmarkType.leftHip, 0, 0);
      final b = _lm(PoseLandmarkType.leftKnee, 0, 100);
      final c = _lm(PoseLandmarkType.leftAnkle, 100, 100);
      expect(ClinicalRiskEngine.calculateAngle(a, b, c), closeTo(90.0, 0.01));
    });

    test('flags dynamic left knee valgus (>15 deg medial collapse)', () {
      final pose = Pose(landmarks: {
        PoseLandmarkType.leftHip: _lm(PoseLandmarkType.leftHip, 100, 100),
        PoseLandmarkType.leftKnee: _lm(PoseLandmarkType.leftKnee, 145, 200),
        PoseLandmarkType.leftAnkle: _lm(PoseLandmarkType.leftAnkle, 100, 300),
        PoseLandmarkType.rightHip: _lm(PoseLandmarkType.rightHip, 200, 100),
        PoseLandmarkType.rightKnee: _lm(PoseLandmarkType.rightKnee, 200, 200),
        PoseLandmarkType.rightAnkle: _lm(PoseLandmarkType.rightAnkle, 200, 300),
      });
      final alerts = ClinicalRiskEngine.evaluatePose(pose);
      expect(alerts.any((a) => a.type == 'CRITICAL_ACL_RISK'), isTrue);
    });

    test('flags severe lumbar flexion with straight legs', () {
      final pose = Pose(landmarks: {
        PoseLandmarkType.leftHip: _lm(PoseLandmarkType.leftHip, 100, 200),
        PoseLandmarkType.rightHip: _lm(PoseLandmarkType.rightHip, 200, 200),
        PoseLandmarkType.rightShoulder: _lm(PoseLandmarkType.rightShoulder, 270, 250),
        PoseLandmarkType.rightKnee: _lm(PoseLandmarkType.rightKnee, 200, 300),
        PoseLandmarkType.rightAnkle: _lm(PoseLandmarkType.rightAnkle, 200, 400),
      });
      final alerts = ClinicalRiskEngine.evaluatePose(pose);
      expect(alerts.any((a) => a.type == 'HIGH_LUMBAR_SHEAR_RISK'), isTrue);
    });

    test('flags bilateral asymmetry (>15% COM shift)', () {
      final pose = Pose(landmarks: {
        PoseLandmarkType.leftHip: _lm(PoseLandmarkType.leftHip, 80, 200),
        PoseLandmarkType.rightHip: _lm(PoseLandmarkType.rightHip, 140, 200),
        PoseLandmarkType.leftAnkle: _lm(PoseLandmarkType.leftAnkle, 100, 400),
        PoseLandmarkType.rightAnkle: _lm(PoseLandmarkType.rightAnkle, 200, 400),
      });
      final alerts = ClinicalRiskEngine.evaluatePose(pose);
      expect(alerts.any((a) => a.type == 'COMPENSATORY_LOAD_RISK'), isTrue);
    });
  });

  group('Theme & Bundled Offline Datasets', () {
    test('risk labels match severity thresholds', () {
      expect(AppColors.riskLabel(20), 'Healthy');
      expect(AppColors.riskLabel(45), 'Watch');
      expect(AppColors.riskLabel(62), 'Elevated');
      expect(AppColors.riskLabel(85), 'Critical');
    });

    test('bundled exercises and indian foods JSON datasets parse cleanly', () {
      final exJson = jsonDecode(File('assets/data/exercises_db.json').readAsStringSync()) as List;
      final foodJson = jsonDecode(File('assets/data/indian_foods.json').readAsStringSync()) as List;

      expect(exJson.length, greaterThanOrEqualTo(1000));
      expect(foodJson.length, greaterThanOrEqualTo(40));

      final firstEx = ExerciseItem.fromJson(Map<String, dynamic>.from(exJson.first as Map));
      final firstFood = IndianFoodItem.fromJson(Map<String, dynamic>.from(foodJson.first as Map));

      expect(firstEx.name, isNotEmpty);
      expect(firstEx.svgAssetSlug, startsWith('assets/exercises/'));
      expect(firstFood.calories, greaterThan(0));
    });
  });

  group('PoseFilters & 3D Biomechanics', () {
    test('rejects low-confidence (<0.65) landmarks in risk engine', () {
      final pose = Pose(landmarks: {
        PoseLandmarkType.leftHip: _lm(PoseLandmarkType.leftHip, 100, 100, likelihood: 0.95),
        PoseLandmarkType.rightHip: _lm(PoseLandmarkType.rightHip, 200, 100, likelihood: 0.95),
        PoseLandmarkType.leftKnee: _lm(PoseLandmarkType.leftKnee, 145, 200, likelihood: 0.30),
        PoseLandmarkType.leftAnkle: _lm(PoseLandmarkType.leftAnkle, 100, 300, likelihood: 0.95),
      });
      final alerts = ClinicalRiskEngine.evaluatePose(pose);
      expect(alerts.any((a) => a.type == 'CRITICAL_ACL_RISK'), isFalse);
    });

    test('OneEuroFilter1D damps noisy alternating landmark jitter', () {
      final filter = OneEuroFilter1D(minCutoff: 1.0, beta: 0.01);
      final outputs = <double>[];
      for (var i = 0; i < 10; i++) {
        final noisy = 100.0 + (i.isEven ? 8.0 : -8.0);
        outputs.add(filter.filter(noisy, i * 33));
      }
      final spread = (outputs.last - 100.0).abs();
      expect(spread, lessThan(8.0));
    });

    test('calculates 3D vector angles and pelvis-normalized stride accurately', () {
      final a = _lm(PoseLandmarkType.leftHip, 0, 0, z: 0);
      final b = _lm(PoseLandmarkType.leftKnee, 0, 100, z: 0);
      final c = _lm(PoseLandmarkType.leftAnkle, 0, 100, z: 100);
      expect(PoseMath.calculateAngle3D(a, b, c), closeTo(90.0, 0.01));

      final lH = _lm(PoseLandmarkType.leftHip, 100, 200);
      final rH = _lm(PoseLandmarkType.rightHip, 160, 200);
      final lA = _lm(PoseLandmarkType.leftAnkle, 100, 400);
      final rA = _lm(PoseLandmarkType.rightAnkle, 190, 400);
      expect(PoseMath.normalizedStrideRatio(lA, rA, lH, rH), closeTo(1.5, 0.01));
    });

    test('assessFraming prompts when ankles are missing', () {
      final partialPose = Pose(landmarks: {
        PoseLandmarkType.nose: _lm(PoseLandmarkType.nose, 240, 80),
        PoseLandmarkType.leftShoulder: _lm(PoseLandmarkType.leftShoulder, 200, 150),
        PoseLandmarkType.rightShoulder: _lm(PoseLandmarkType.rightShoulder, 280, 150),
        PoseLandmarkType.leftHip: _lm(PoseLandmarkType.leftHip, 210, 300),
        PoseLandmarkType.rightHip: _lm(PoseLandmarkType.rightHip, 270, 300),
      });
      final framing = PoseMath.assessFraming(partialPose);
      expect(framing.fullBodyVisible, isFalse);
      expect(framing.guidance, contains('ankles'));
    });
  });
}
