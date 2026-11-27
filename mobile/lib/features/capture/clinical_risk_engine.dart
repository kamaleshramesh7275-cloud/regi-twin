import 'package:google_mlkit_pose_detection/google_mlkit_pose_detection.dart';
import 'pose_filters.dart';

class RiskAlert {
  final String type; // CRITICAL_ACL_RISK | HIGH_LUMBAR_SHEAR_RISK | COMPENSATORY_LOAD_RISK
  final String message;
  final String severity; // high | medium | low
  final int timestampMs;

  const RiskAlert({
    required this.type,
    required this.message,
    required this.severity,
    required this.timestampMs,
  });
}

/// Pure-Dart 3D biomechanical angle & clinical risk engine with likelihood gating.
class ClinicalRiskEngine {
  static double calculateAngle(PoseLandmark a, PoseLandmark b, PoseLandmark c) {
    return PoseMath.calculateAngle3D(a, b, c);
  }

  static List<RiskAlert> evaluatePose(Pose pose) {
    final lm = pose.landmarks;
    final lHip = lm[PoseLandmarkType.leftHip];
    final rHip = lm[PoseLandmarkType.rightHip];
    final lKnee = lm[PoseLandmarkType.leftKnee];
    final rKnee = lm[PoseLandmarkType.rightKnee];
    final lAnkle = lm[PoseLandmarkType.leftAnkle];
    final rAnkle = lm[PoseLandmarkType.rightAnkle];
    final rShoulder = lm[PoseLandmarkType.rightShoulder];

    if (!PoseMath.isReliable(lHip) || !PoseMath.isReliable(rHip)) return const [];

    final alerts = <RiskAlert>[];
    final now = DateTime.now().millisecondsSinceEpoch;

    // 1. Dynamic Knee Valgus (ACL Risk) with confidence gating
    if (PoseMath.isReliable(lKnee) && PoseMath.isReliable(lAnkle)) {
      final leftValgus = calculateAngle(lHip!, lKnee!, lAnkle!);
      final isLeftMedial = lKnee.x > lAnkle.x && lKnee.x > lHip.x;
      if (leftValgus < 165 && isLeftMedial) {
        alerts.add(RiskAlert(
          type: 'CRITICAL_ACL_RISK',
          message: 'Dynamic Left Knee Valgus detected (>15° collapse). Elevated ACL load.',
          severity: 'high',
          timestampMs: now,
        ));
      }
    }

    if (PoseMath.isReliable(rKnee) && PoseMath.isReliable(rAnkle)) {
      final rightValgus = calculateAngle(rHip!, rKnee!, rAnkle!);
      final isRightMedial = rKnee.x < rAnkle.x && rKnee.x < rHip.x;
      if (rightValgus < 165 && isRightMedial) {
        alerts.add(RiskAlert(
          type: 'CRITICAL_ACL_RISK',
          message: 'Dynamic Right Knee Valgus detected (>15° collapse). Elevated ACL load.',
          severity: 'high',
          timestampMs: now,
        ));
      }
    }

    // 2. Lumbar Flexion & Spinal Shear
    if (PoseMath.isReliable(rShoulder) && PoseMath.isReliable(rKnee) && PoseMath.isReliable(rAnkle)) {
      final hipHinge = calculateAngle(rShoulder!, rHip!, rKnee!);
      final kneeFlex = calculateAngle(rHip, rKnee, rAnkle!);
      if (kneeFlex > 140 && hipHinge < 70) {
        alerts.add(RiskAlert(
          type: 'HIGH_LUMBAR_SHEAR_RISK',
          message: 'Severe Lumbar Flexion with straight legs. Loss of neutral spine under load.',
          severity: 'high',
          timestampMs: now,
        ));
      }
    }

    // 3. Bilateral Asymmetry (>15% COM shift)
    if (PoseMath.isReliable(lAnkle) && PoseMath.isReliable(rAnkle)) {
      final comX = (lHip!.x + rHip!.x) / 2.0;
      final baseMidX = (lAnkle!.x + rAnkle!.x) / 2.0;
      final baseWidth = (lAnkle.x - rAnkle.x).abs();
      if (baseWidth > 1.0) {
        final shiftPct = (comX - baseMidX).abs() / baseWidth;
        if (shiftPct > 0.15) {
          final side = comX < baseMidX ? 'Right' : 'Left';
          alerts.add(RiskAlert(
            type: 'COMPENSATORY_LOAD_RISK',
            message: 'Bilateral Asymmetry: weight shifted >15% toward $side side.',
            severity: 'medium',
            timestampMs: now,
          ));
        }
      }
    }

    return alerts;
  }
}
