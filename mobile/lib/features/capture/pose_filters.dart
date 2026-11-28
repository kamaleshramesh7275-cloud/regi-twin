import 'dart:math' as math;
import 'package:google_mlkit_pose_detection/google_mlkit_pose_detection.dart';

/// Minimum ML Kit landmark confidence threshold before counting angles or drawing.
const double kMinLandmarkLikelihood = 0.65;

/// Scalar One-Euro low-pass filter (Casiez et al., CHI 2012) that suppresses
/// high-frequency landmark jitter while preserving rapid athletic motion.
class OneEuroFilter1D {
  final double minCutoff;
  final double beta;
  final double dCutoff;

  double? _prevX;
  double _prevDx = 0.0;
  int? _prevTimeMs;

  OneEuroFilter1D({
    this.minCutoff = 1.2,
    this.beta = 0.03,
    this.dCutoff = 1.0,
  });

  double _alpha(double cutoff, double dtSec) {
    final tau = 1.0 / (2.0 * math.pi * cutoff);
    return 1.0 / (1.0 + tau / math.max(dtSec, 1e-4));
  }

  double filter(double x, int timestampMs) {
    if (_prevX == null || _prevTimeMs == null) {
      _prevX = x;
      _prevDx = 0.0;
      _prevTimeMs = timestampMs;
      return x;
    }

    final dtSec = ((timestampMs - _prevTimeMs!) / 1000.0).clamp(0.004, 0.25);
    final rawDx = (x - _prevX!) / dtSec;
    final aD = _alpha(dCutoff, dtSec);
    final smoothDx = aD * rawDx + (1.0 - aD) * _prevDx;

    final cutoff = minCutoff + beta * smoothDx.abs();
    final aX = _alpha(cutoff, dtSec);
    final filtered = aX * x + (1.0 - aX) * _prevX!;

    _prevX = filtered;
    _prevDx = smoothDx;
    _prevTimeMs = timestampMs;
    return filtered;
  }

  void reset() {
    _prevX = null;
    _prevDx = 0.0;
    _prevTimeMs = null;
  }
}

/// Applies independent 3D One-Euro filtering per skeletal landmark.
class PoseSmoother {
  final Map<PoseLandmarkType, (OneEuroFilter1D, OneEuroFilter1D, OneEuroFilter1D)> _filters = {};

  Pose smooth(Pose rawPose, int timestampMs) {
    final out = <PoseLandmarkType, PoseLandmark>{};
    for (final entry in rawPose.landmarks.entries) {
      final lm = entry.value;
      if (lm.likelihood < kMinLandmarkLikelihood) {
        out[entry.key] = lm;
        continue;
      }
      final tuple = _filters.putIfAbsent(
        entry.key,
        () => (OneEuroFilter1D(), OneEuroFilter1D(), OneEuroFilter1D()),
      );
      out[entry.key] = PoseLandmark(
        type: lm.type,
        x: tuple.$1.filter(lm.x, timestampMs),
        y: tuple.$2.filter(lm.y, timestampMs),
        z: tuple.$3.filter(lm.z, timestampMs),
        likelihood: lm.likelihood,
      );
    }
    return Pose(landmarks: out);
  }

  void reset() {
    for (final f in _filters.values) {
      f.$1.reset();
      f.$2.reset();
      f.$3.reset();
    }
    _filters.clear();
  }
}

class FramingAssessment {
  final int confidencePct;
  final bool fullBodyVisible;
  final String guidance;

  const FramingAssessment({
    required this.confidencePct,
    required this.fullBodyVisible,
    required this.guidance,
  });
}

/// Scale-invariant and 3D vector kinematics utilities.
class PoseMath {
  static bool isReliable(PoseLandmark? lm) =>
      lm != null && lm.likelihood >= kMinLandmarkLikelihood;

  /// True 3D joint interior angle (in degrees) formed at vertex `b` by `a-b-c`.
  static double calculateAngle3D(PoseLandmark a, PoseLandmark b, PoseLandmark c) {
    final bax = a.x - b.x;
    final bay = a.y - b.y;
    final baz = a.z - b.z;
    final bcx = c.x - b.x;
    final bcy = c.y - b.y;
    final bcz = c.z - b.z;

    final magA = math.sqrt(bax * bax + bay * bay + baz * baz);
    final magC = math.sqrt(bcx * bcx + bcy * bcy + bcz * bcz);
    if (magA < 1e-5 || magC < 1e-5) return 0.0;

    final dot = (bax * bcx + bay * bcy + baz * bcz) / (magA * magC);
    return math.acos(dot.clamp(-1.0, 1.0)) * 180.0 / math.pi;
  }

  /// Anatomical tilt angle (degrees from horizontal) for paired bilateral landmarks.
  static double tiltDegrees(PoseLandmark left, PoseLandmark right) {
    final dx = (left.x - right.x).abs();
    final dy = (left.y - right.y).abs();
    if (dx < 1.0 && dy < 1.0) return 0.0;
    final deg = math.atan2(dy, math.max(dx, 1.0)) * 180.0 / math.pi;
    return deg.clamp(0.0, 45.0);
  }

  /// Trunk lean relative to vertical plumb line in degrees.
  static double trunkLeanDegrees(
    PoseLandmark lShoulder,
    PoseLandmark rShoulder,
    PoseLandmark lHip,
    PoseLandmark rHip,
  ) {
    final midSx = (lShoulder.x + rShoulder.x) / 2.0;
    final midSy = (lShoulder.y + rShoulder.y) / 2.0;
    final midHx = (lHip.x + rHip.x) / 2.0;
    final midHy = (lHip.y + rHip.y) / 2.0;
    final dx = (midSx - midHx).abs();
    final dy = (midHy - midSy).abs();
    if (dy < 1.0) return 0.0;
    return (math.atan2(dx, math.max(dy, 1.0)) * 180.0 / math.pi).clamp(0.0, 60.0);
  }

  /// Scale-invariant forward/lateral head offset relative to shoulder midpoint and torso height.
  static double forwardHeadDegrees(
    PoseLandmark nose,
    PoseLandmark lShoulder,
    PoseLandmark rShoulder,
    PoseLandmark lHip,
    PoseLandmark rHip,
  ) {
    final midSx = (lShoulder.x + rShoulder.x) / 2.0;
    final midSy = (lShoulder.y + rShoulder.y) / 2.0;
    final midHy = (lHip.y + rHip.y) / 2.0;
    final torsoH = (midHy - midSy).abs().clamp(20.0, 2000.0);
    final neckOffset = (nose.x - midSx).abs();
    return (math.atan2(neckOffset, torsoH * 0.45) * 180.0 / math.pi).clamp(0.0, 45.0);
  }

  /// Pelvis-normalized ankle separation ratio (>0.95 approximates an active gait stride).
  static double normalizedStrideRatio(
    PoseLandmark lAnkle,
    PoseLandmark rAnkle,
    PoseLandmark lHip,
    PoseLandmark rHip,
  ) {
    final pelvisWidth = (lHip.x - rHip.x).abs().clamp(12.0, 2000.0);
    return (lAnkle.x - rAnkle.x).abs() / pelvisWidth;
  }

  /// Estimates frontal-plane medial knee valgus collapse in degrees using the peak inward
  /// deviation of the knee relative to the hip-ankle mechanical axis.
  static double kneeValgusCollapseDegrees(
    PoseLandmark lHip,
    PoseLandmark rHip,
    PoseLandmark lKnee,
    PoseLandmark rKnee,
    PoseLandmark lAnkle,
    PoseLandmark rAnkle,
  ) {
    final pelvisWidth = (lHip.x - rHip.x).abs().clamp(16.0, 2000.0);
    final leftExpectedX = (lHip.x + lAnkle.x) * 0.5;
    final rightExpectedX = (rHip.x + rAnkle.x) * 0.5;

    // Medially collapsed knee shifts toward the opposite side
    final leftCenterSign = rHip.x >= lHip.x ? 1.0 : -1.0;
    final rightCenterSign = -leftCenterSign;
    final lMedialShift = ((lKnee.x - leftExpectedX) * leftCenterSign).clamp(0.0, pelvisWidth);
    final rMedialShift = ((rKnee.x - rightExpectedX) * rightCenterSign).clamp(0.0, pelvisWidth);
    final maxRatio = math.max(lMedialShift, rMedialShift) / pelvisWidth;
    final frontalDeg = (math.atan(maxRatio * 0.85) * 180.0 / math.pi).clamp(0.0, 35.0);
    final asymDeg = ((calculateAngle3D(lHip, lKnee, lAnkle) - calculateAngle3D(rHip, rKnee, rAnkle)).abs() * 0.25).clamp(0.0, 20.0);
    return math.max(frontalDeg, asymDeg);
  }

  /// Summarizes tracking confidence and provides real-time camera framing guidance.
  static FramingAssessment assessFraming(Pose? pose) {
    if (pose == null || pose.landmarks.isEmpty) {
      return const FramingAssessment(
        confidencePct: 0,
        fullBodyVisible: false,
        guidance: 'Step into frame facing the camera',
      );
    }

    const core = [
      PoseLandmarkType.nose,
      PoseLandmarkType.leftShoulder,
      PoseLandmarkType.rightShoulder,
      PoseLandmarkType.leftHip,
      PoseLandmarkType.rightHip,
      PoseLandmarkType.leftKnee,
      PoseLandmarkType.rightKnee,
      PoseLandmarkType.leftAnkle,
      PoseLandmarkType.rightAnkle,
    ];

    int reliableCount = 0;
    double likelihoodSum = 0;
    for (final t in core) {
      final lm = pose.landmarks[t];
      if (lm != null) {
        likelihoodSum += lm.likelihood.clamp(0.0, 1.0);
        if (lm.likelihood >= kMinLandmarkLikelihood) reliableCount++;
      }
    }

    final confPct = ((likelihoodSum / core.length) * 100).round().clamp(0, 100);
    final hasFeet = isReliable(pose.landmarks[PoseLandmarkType.leftAnkle]) &&
        isReliable(pose.landmarks[PoseLandmarkType.rightAnkle]);
    final hasHead = isReliable(pose.landmarks[PoseLandmarkType.nose]);

    if (!hasHead) {
      return FramingAssessment(
        confidencePct: confPct,
        fullBodyVisible: false,
        guidance: 'Adjust camera angle — head/shoulders clipped',
      );
    }
    if (!hasFeet) {
      return FramingAssessment(
        confidencePct: confPct,
        fullBodyVisible: false,
        guidance: 'Step back 1–2 steps so feet & ankles are visible',
      );
    }
    if (reliableCount < 7) {
      return FramingAssessment(
        confidencePct: confPct,
        fullBodyVisible: false,
        guidance: 'Improve front lighting for cleaner joint lock',
      );
    }
    return FramingAssessment(
      confidencePct: confPct,
      fullBodyVisible: true,
      guidance: 'Full-body tracking locked ($confPct% confidence)',
    );
  }
}
