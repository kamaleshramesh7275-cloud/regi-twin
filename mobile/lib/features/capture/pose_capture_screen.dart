import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:go_router/go_router.dart';
import 'package:google_mlkit_pose_detection/google_mlkit_pose_detection.dart';
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';
import '../../app/theme.dart';
import '../../core/network/dio_client.dart';
import '../../core/services/local_twin_engine.dart';
import '../../core/storage/app_database.dart';
import '../../core/sync/sync_manager.dart';
import '../auth/auth_repository.dart';
import '../digital_twin/avatar_provider.dart';
import 'clinical_risk_engine.dart';
import 'pose_filters.dart';

enum CaptureMode { sitToStand, standingPosture, squatAnalysis, bicepsCurls, gaitAnalysis, staticImage }

enum CaptureStage { hub, modeSelect, setup, countdown, recording, processing, staticUpload }

class PoseCaptureScreen extends ConsumerStatefulWidget {
  const PoseCaptureScreen({super.key});

  @override
  ConsumerState<PoseCaptureScreen> createState() => _PoseCaptureScreenState();
}

class _PoseCaptureScreenState extends ConsumerState<PoseCaptureScreen> {
  CaptureStage _stage = CaptureStage.hub;
  CaptureMode _mode = CaptureMode.sitToStand;
  bool _audioCoaching = true;
  int _countdown = 3;

  // Camera & ML Kit Pose
  CameraController? _cameraController;
  PoseDetector? _poseDetector;
  bool _isProcessingFrame = false;
  Pose? _latestPose;
  Size _imageSize = const Size(480, 640);
  InputImageRotation _rotation = InputImageRotation.rotation90deg;
  CameraLensDirection _lensDirection = CameraLensDirection.front;

  // TTS
  final FlutterTts _tts = FlutterTts();
  String _lastSpoken = '';
  DateTime _lastSpokenAt = DateTime.fromMillisecondsSinceEpoch(0);

  // Live metrics
  Timer? _timer;
  int _elapsedSec = 0;
  int _reps = 0;
  double _liveRom = 0;
  int _liveSymmetry = 100;
  int _postureScore = 95;
  double _liveHipDrop = 0;
  List<RiskAlert> _activeAlerts = [];
  bool _prevStanding = false;
  bool _repLatch = false;

  double _minKneeAngle = 180;
  double _maxKneeAngle = 0;
  double _minElbowAngle = 180;
  double _maxElbowAngle = 0;
  double _symmetrySum = 0;
  int _lowerFrames = 0;
  int _upperFrames = 0;
  int _armFrames = 0;
  double _shoulderTiltSum = 0;
  double _hipTiltSum = 0;
  double _headFwdSum = 0;
  double _trunkLeanSum = 0;
  double _kneeValgusSum = 0;
  int _confidencePct = 0;
  String _framingGuidance = 'Align full body in camera view';
  final PoseSmoother _smoother = PoseSmoother();
  final List<Map<String, dynamic>> _kinematicsBuffer = [];
  final List<List<double>> _smoothedKeyframes = [];
  int _recordingStartMs = 0;

  // Static gallery image
  File? _staticImageFile;
  List<Pose> _staticPoses = [];
  Size _staticImgSize = Size.zero;

  // Processing state
  List<(String, String)> _processSteps = [
    ('Extracting 33 skeletal landmarks', 'pending'),
    ('Computing joint angles & ROM', 'pending'),
    ('Evaluating Clinical Risk Engine', 'pending'),
    ('Syncing Capability Profile & 3D Twin', 'pending'),
  ];

  @override
  void initState() {
    super.initState();
    _initTts();
    _poseDetector = PoseDetector(
      options: PoseDetectorOptions(mode: PoseDetectionMode.stream, model: PoseDetectionModel.accurate),
    );
  }

  Future<void> _initTts() async {
    await _tts.setLanguage('en-US');
    await _tts.setSpeechRate(0.55);
  }

  Future<void> _speak(String text, {int cooldownMs = 2200}) async {
    if (!_audioCoaching) return;
    final now = DateTime.now();
    if (_lastSpoken == text && now.difference(_lastSpokenAt).inMilliseconds < cooldownMs) return;
    _lastSpoken = text;
    _lastSpokenAt = now;
    await _tts.stop();
    await _tts.speak(text);
  }

  Future<void> _startCountdown() async {
    final perm = await Permission.camera.request();
    if (!perm.isGranted) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Camera permission is required for live motion capture.')),
        );
      }
      return;
    }

    setState(() {
      _stage = CaptureStage.countdown;
      _countdown = 3;
    });

    Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_countdown <= 1) {
        t.cancel();
        _beginLiveCapture();
      } else {
        setState(() => _countdown--);
      }
    });
  }

  Future<void> _beginLiveCapture({CameraLensDirection? overrideDirection}) async {
    _resetMetrics();
    final cameras = await availableCameras();
    if (cameras.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No device camera found.')));
        setState(() => _stage = CaptureStage.setup);
      }
      return;
    }

    final targetDir = overrideDirection ?? _lensDirection;
    final chosenCam = cameras.firstWhere(
      (c) => c.lensDirection == targetDir,
      orElse: () => cameras.first,
    );
    _lensDirection = chosenCam.lensDirection;

    await _cameraController?.stopImageStream().catchError((_) {});
    await _cameraController?.dispose();

    final ctrl = CameraController(
      chosenCam,
      ResolutionPreset.medium,
      enableAudio: false,
      imageFormatGroup: Platform.isAndroid ? ImageFormatGroup.nv21 : ImageFormatGroup.bgra8888,
    );

    await ctrl.initialize();
    if (!mounted) return;
    _cameraController = ctrl;
    _recordingStartMs = DateTime.now().millisecondsSinceEpoch;

    setState(() => _stage = CaptureStage.recording);

    await ctrl.startImageStream(_onCameraFrame);

    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() => _elapsedSec++);
      if (_mode == CaptureMode.standingPosture && _elapsedSec >= 10) {
        _stopAndProcess();
      } else if (_mode == CaptureMode.gaitAnalysis && _elapsedSec >= 15) {
        _stopAndProcess();
      }
    });
  }

  Future<void> _flipCamera() async {
    if (_stage != CaptureStage.recording) return;
    final nextDir = _lensDirection == CameraLensDirection.front
        ? CameraLensDirection.back
        : CameraLensDirection.front;
    _timer?.cancel();
    await _beginLiveCapture(overrideDirection: nextDir);
  }

  void _resetMetrics() {
    _elapsedSec = 0;
    _reps = 0;
    _liveRom = 0;
    _liveSymmetry = 100;
    _postureScore = 100;
    _liveHipDrop = 0;
    _activeAlerts = [];
    _prevStanding = false;
    _repLatch = false;
    _minKneeAngle = 180;
    _maxKneeAngle = 0;
    _minElbowAngle = 180;
    _maxElbowAngle = 0;
    _symmetrySum = 0;
    _lowerFrames = 0;
    _upperFrames = 0;
    _armFrames = 0;
    _shoulderTiltSum = 0;
    _hipTiltSum = 0;
    _headFwdSum = 0;
    _trunkLeanSum = 0;
    _kneeValgusSum = 0;
    _confidencePct = 0;
    _framingGuidance = 'Step back until full body is visible';
    _smoother.reset();
    _kinematicsBuffer.clear();
    _smoothedKeyframes.clear();
  }

  Future<void> _onCameraFrame(CameraImage image) async {
    if (_isProcessingFrame || _poseDetector == null || _stage != CaptureStage.recording) return;
    _isProcessingFrame = true;

    try {
      final inputImage = _toInputImage(image);
      if (inputImage == null) return;

      final poses = await _poseDetector!.processImage(inputImage);
      if (poses.isNotEmpty && mounted) {
        final smoothedPose = _smoother.smooth(poses.first, DateTime.now().millisecondsSinceEpoch);
        _imageSize = Size(image.width.toDouble(), image.height.toDouble());
        _analyzePoseFrame(smoothedPose);
        setState(() => _latestPose = smoothedPose);
      }
    } catch (_) {
    } finally {
      _isProcessingFrame = false;
    }
  }

  InputImage? _toInputImage(CameraImage image) {
    final ctrl = _cameraController;
    if (ctrl == null) return null;
    final sensorOrientation = ctrl.description.sensorOrientation;
    final rotation = InputImageRotationValue.fromRawValue(sensorOrientation) ?? InputImageRotation.rotation90deg;
    _rotation = rotation;

    final format = InputImageFormatValue.fromRawValue(image.format.raw) ?? InputImageFormat.nv21;
    final allBytes = WriteBuffer();
    for (final plane in image.planes) {
      allBytes.putUint8List(plane.bytes);
    }
    final bytes = allBytes.done().buffer.asUint8List();

    return InputImage.fromBytes(
      bytes: bytes,
      metadata: InputImageMetadata(
        size: Size(image.width.toDouble(), image.height.toDouble()),
        rotation: rotation,
        format: format,
        bytesPerRow: image.planes.first.bytesPerRow,
      ),
    );
  }

  static const _replayLandmarkOrder = [
    PoseLandmarkType.nose,
    PoseLandmarkType.leftShoulder,
    PoseLandmarkType.rightShoulder,
    PoseLandmarkType.leftElbow,
    PoseLandmarkType.rightElbow,
    PoseLandmarkType.leftHip,
    PoseLandmarkType.rightHip,
    PoseLandmarkType.leftKnee,
    PoseLandmarkType.rightKnee,
    PoseLandmarkType.leftAnkle,
    PoseLandmarkType.rightAnkle,
  ];

  void _recordKeyframe(Pose pose) {
    if (_smoothedKeyframes.length >= 45) return;
    final rotated = _rotation == InputImageRotation.rotation90deg || _rotation == InputImageRotation.rotation270deg;
    final srcW = (rotated ? _imageSize.height : _imageSize.width).clamp(1.0, 10000.0);
    final srcH = (rotated ? _imageSize.width : _imageSize.height).clamp(1.0, 10000.0);
    final pts = <double>[];
    for (final t in _replayLandmarkOrder) {
      final lm = pose.landmarks[t];
      if (lm != null) {
        var nx = (lm.x / srcW).clamp(0.0, 1.0);
        if (_lensDirection == CameraLensDirection.front) nx = 1.0 - nx;
        final ny = (lm.y / srcH).clamp(0.0, 1.0);
        pts..add(double.parse(nx.toStringAsFixed(3)))..add(double.parse(ny.toStringAsFixed(3)));
      } else {
        pts..add(-1.0)..add(-1.0);
      }
    }
    _smoothedKeyframes.add(pts);
  }

  void _analyzePoseFrame(Pose pose) {
    final framing = PoseMath.assessFraming(pose);
    _confidencePct = framing.confidencePct;
    _framingGuidance = framing.guidance;

    final lm = pose.landmarks;
    final alerts = ClinicalRiskEngine.evaluatePose(pose);
    _activeAlerts = alerts;
    if (alerts.any((a) => a.type == 'CRITICAL_ACL_RISK')) {
      _speak('Push your knees out', cooldownMs: 3200);
    }

    final lHip = lm[PoseLandmarkType.leftHip];
    final rHip = lm[PoseLandmarkType.rightHip];
    final lKnee = lm[PoseLandmarkType.leftKnee];
    final rKnee = lm[PoseLandmarkType.rightKnee];
    final lAnkle = lm[PoseLandmarkType.leftAnkle];
    final rAnkle = lm[PoseLandmarkType.rightAnkle];
    final lShoulder = lm[PoseLandmarkType.leftShoulder];
    final rShoulder = lm[PoseLandmarkType.rightShoulder];
    final lElbow = lm[PoseLandmarkType.leftElbow];
    final rElbow = lm[PoseLandmarkType.rightElbow];
    final lWrist = lm[PoseLandmarkType.leftWrist];
    final rWrist = lm[PoseLandmarkType.rightWrist];
    final nose = lm[PoseLandmarkType.nose];

    double? curLKnee;
    double? curRKnee;
    double curValgus = 0.0;
    double? curLElbow;
    double? curRElbow;

    // Upper-limb biceps curl tracking
    if (_mode == CaptureMode.bicepsCurls &&
        PoseMath.isReliable(lShoulder) &&
        PoseMath.isReliable(lElbow) &&
        PoseMath.isReliable(lWrist) &&
        PoseMath.isReliable(rShoulder) &&
        PoseMath.isReliable(rElbow) &&
        PoseMath.isReliable(rWrist)) {
      final le = PoseMath.calculateAngle3D(lShoulder!, lElbow!, lWrist!);
      final re = PoseMath.calculateAngle3D(rShoulder!, rElbow!, rWrist!);
      curLElbow = le;
      curRElbow = re;
      final avgElbow = (le + re) / 2.0;

      if (avgElbow < _minElbowAngle) _minElbowAngle = avgElbow;
      if (avgElbow > _maxElbowAngle) _maxElbowAngle = avgElbow;
      final sym = (1.0 - (le - re).abs() / 180.0).clamp(0.0, 1.0);
      _symmetrySum += sym;
      _armFrames++;
      _liveRom = (_maxElbowAngle - _minElbowAngle).clamp(0, 180).roundToDouble();
      _liveSymmetry = ((_symmetrySum / _armFrames) * 100).round();

      final flexed = avgElbow < 75;
      final extended = avgElbow > 135;
      if (flexed && !_repLatch) {
        _repLatch = true;
      } else if (extended && _repLatch) {
        _reps++;
        _repLatch = false;
        _speak('Rep $_reps');
      }
    }

    // Lower-body tracking
    if (PoseMath.isReliable(lHip) &&
        PoseMath.isReliable(rHip) &&
        PoseMath.isReliable(lKnee) &&
        PoseMath.isReliable(rKnee) &&
        PoseMath.isReliable(lAnkle) &&
        PoseMath.isReliable(rAnkle)) {
      final la = ClinicalRiskEngine.calculateAngle(lHip!, lKnee!, lAnkle!);
      final ra = ClinicalRiskEngine.calculateAngle(rHip!, rKnee!, rAnkle!);
      curLKnee = la;
      curRKnee = ra;
      final avg = (la + ra) / 2.0;

      if (avg < _minKneeAngle) _minKneeAngle = avg;
      if (avg > _maxKneeAngle) _maxKneeAngle = avg;

      curValgus = PoseMath.kneeValgusCollapseDegrees(lHip, rHip, lKnee, rKnee, lAnkle, rAnkle);
      _kneeValgusSum += curValgus;
      final sym = (1.0 - (la - ra).abs() / 180.0).clamp(0.0, 1.0);
      if (_mode != CaptureMode.bicepsCurls) {
        _symmetrySum += sym;
        _lowerFrames++;
        _liveRom = _mode == CaptureMode.standingPosture || _mode == CaptureMode.staticImage
            ? avg.clamp(0, 180).roundToDouble()
            : (_maxKneeAngle - _minKneeAngle).clamp(0, 180).roundToDouble();
        _liveSymmetry = ((_symmetrySum / _lowerFrames) * 100).round();
      } else {
        _lowerFrames++;
      }

      if (_mode == CaptureMode.sitToStand) {
        final standing = avg > 150;
        if (standing && !_prevStanding && !_repLatch) {
          _reps++;
          _repLatch = true;
          _speak('Rep $_reps');
        } else if (!standing && avg < 120) {
          _repLatch = false;
        }
        _prevStanding = standing;
      } else if (_mode == CaptureMode.squatAnalysis) {
        final standing = avg > 160;
        final deep = avg < 95;
        if (deep && !_repLatch) {
          _speak('Good depth');
          _repLatch = true;
        } else if (standing && _repLatch) {
          _reps++;
          _repLatch = false;
          _speak('$_reps');
        }
      } else if (_mode == CaptureMode.gaitAnalysis) {
        final strideRatio = PoseMath.normalizedStrideRatio(lAnkle, rAnkle, lHip, rHip);
        if (strideRatio > 0.95 && !_repLatch) {
          _reps++;
          _repLatch = true;
        } else if (strideRatio <= 0.55) {
          _repLatch = false;
        }
        _liveHipDrop = PoseMath.tiltDegrees(lHip, rHip);
        if (_liveHipDrop > 6) _speak('Stabilize your hips', cooldownMs: 4000);
      }
    }

    // Upper-body / axial spine tracking (independent counter so averages are exact!)
    double curShoulderTilt = 0.0;
    double curHipTilt = 0.0;
    double curHeadFwd = 0.0;
    double curTrunkLean = 0.0;
    if (PoseMath.isReliable(lShoulder) &&
        PoseMath.isReliable(rShoulder) &&
        PoseMath.isReliable(lHip) &&
        PoseMath.isReliable(rHip) &&
        PoseMath.isReliable(nose)) {
      curShoulderTilt = PoseMath.tiltDegrees(lShoulder!, rShoulder!);
      curHipTilt = PoseMath.tiltDegrees(lHip!, rHip!);
      curHeadFwd = PoseMath.forwardHeadDegrees(nose!, lShoulder, rShoulder, lHip, rHip);
      curTrunkLean = PoseMath.trunkLeanDegrees(lShoulder, rShoulder, lHip, rHip);

      _shoulderTiltSum += curShoulderTilt;
      _hipTiltSum += curHipTilt;
      _headFwdSum += curHeadFwd;
      _trunkLeanSum += curTrunkLean;
      _upperFrames++;
      _postureScore = (100 - (curShoulderTilt * 2.1 + curHipTilt * 2.2 + curHeadFwd * 1.3 + curTrunkLean * 0.9))
          .round()
          .clamp(35, 100);

      // If lower legs aren't in view during Standing/Static posture, update live posture symmetry from shoulder+hip levelness
      if (_lowerFrames == 0 && _armFrames == 0) {
        final axialSym = (1.0 - (curShoulderTilt + curHipTilt) / 45.0).clamp(0.45, 1.0);
        _symmetrySum += axialSym;
        _liveSymmetry = ((_symmetrySum / _upperFrames) * 100).round();
        if (_liveRom == 0) _liveRom = (180.0 - curTrunkLean).clamp(110.0, 180.0).roundToDouble();
      }
    }

    // Always append real-time kinematics + stress frame whenever any segment is tracked
    if (curLKnee != null || curLElbow != null || _upperFrames > 0) {
      if (_kinematicsBuffer.length < 240) {
        final lkVal = curLKnee ?? 172.0;
        final rkVal = curRKnee ?? 172.0;
        _kinematicsBuffer.add({
          'timestamp_ms': _recordingStartMs > 0
              ? math.max(0, DateTime.now().millisecondsSinceEpoch - _recordingStartMs)
              : _kinematicsBuffer.length * 100,
          'angles': {
            'Left Knee': double.parse(lkVal.toStringAsFixed(1)),
            'Right Knee': double.parse(rkVal.toStringAsFixed(1)),
            'Knee Valgus': double.parse(curValgus.toStringAsFixed(1)),
            'Hip Drop': double.parse((_liveHipDrop > 0 ? _liveHipDrop : curHipTilt).toStringAsFixed(1)),
            'Shoulder Tilt': double.parse(curShoulderTilt.toStringAsFixed(1)),
            'Trunk Lean': double.parse(curTrunkLean.toStringAsFixed(1)),
            if (curLElbow != null) 'Left Elbow': double.parse(curLElbow.toStringAsFixed(1)),
            if (curRElbow != null) 'Right Elbow': double.parse(curRElbow.toStringAsFixed(1)),
          },
          'stress': {
            'left_knee': ((180 - lkVal) / 1.5 + curValgus * 2.5).clamp(0, 100).round(),
            'right_knee': ((180 - rkVal) / 1.5 + curValgus * 2.0).clamp(0, 100).round(),
            'lumbar': (curTrunkLean * 3.0 + curHipTilt * 3.5).clamp(0, 100).round(),
            'neck': (curHeadFwd * 4.0).clamp(0, 100).round(),
            if (curLElbow != null) 'left_arm': ((180 - curLElbow) * 0.6).clamp(0, 100).round(),
            if (curRElbow != null) 'right_arm': ((180 - curRElbow) * 0.6).clamp(0, 100).round(),
          },
        });
      }
      if (_smoothedKeyframes.isEmpty || _kinematicsBuffer.length % 3 == 1) {
        _recordKeyframe(pose);
      }
    }
  }

  void _setStepStatus(int idx, String status) {
    if (!mounted) return;
    setState(() {
      final updated = List<(String, String)>.from(_processSteps);
      updated[idx] = (updated[idx].$1, status);
      _processSteps = updated;
    });
  }

  Future<void> _stopAndProcess() async {
    _timer?.cancel();
    _timer = null;
    await _cameraController?.stopImageStream().catchError((_) {});
    await _cameraController?.dispose();
    _cameraController = null;

    setState(() {
      _processSteps = [
        ('Extracting 33 skeletal landmarks', 'done'),
        ('Computing joint angles & ROM', 'running'),
        ('Evaluating Clinical Risk Engine', 'pending'),
        ('Syncing Capability Profile & 3D Twin', 'pending'),
      ];
      _stage = CaptureStage.processing;
    });

    final uid = ref.read(authProvider).user?.uid ?? 'test-user';
    final upperN = _upperFrames > 0 ? _upperFrames : 1;
    final lowerN = _lowerFrames > 0 ? _lowerFrames : 1;
    final symCount = _mode == CaptureMode.bicepsCurls
        ? (_armFrames > 0 ? _armFrames : upperN)
        : (_lowerFrames > 0 ? _lowerFrames : upperN);

    final avgSym = symCount > 0 ? (_symmetrySum / symCount).clamp(0.45, 1.0) : 0.94;
    final shoulderAvg = _upperFrames > 0 ? double.parse((_shoulderTiltSum / upperN).toStringAsFixed(2)) : 0.0;
    final hipAvg = _upperFrames > 0 ? double.parse((_hipTiltSum / upperN).toStringAsFixed(2)) : 0.0;
    final headAvg = _upperFrames > 0 ? double.parse((_headFwdSum / upperN).toStringAsFixed(2)) : 0.0;
    final trunkAvg = _upperFrames > 0 ? double.parse((_trunkLeanSum / upperN).toStringAsFixed(2)) : 0.0;
    final valgusAvg = _lowerFrames > 0
        ? double.parse((_kneeValgusSum / lowerN).toStringAsFixed(2))
        : 0.0;
    final romValue = _liveRom > 0
        ? _liveRom
        : ((_mode == CaptureMode.standingPosture || _mode == CaptureMode.staticImage) ? 172.0 : 88.0);

    final taskLabel = switch (_mode) {
      CaptureMode.sitToStand => 'Sit-to-Stand',
      CaptureMode.standingPosture => 'Standing-Posture',
      CaptureMode.squatAnalysis => 'Squat-Analysis',
      CaptureMode.bicepsCurls => 'Bicep Curls',
      CaptureMode.gaitAnalysis => 'Gait-Analysis',
      CaptureMode.staticImage => 'Static-Image-Posture',
    };

    final angles = <String, dynamic>{
      'Shoulder Tilt': shoulderAvg,
      'Hip Tilt': hipAvg,
      'Head Forward': headAvg,
      'Knee Valgus': valgusAvg,
      'Trunk Lean': trunkAvg,
      'shoulderTilt': shoulderAvg,
      'hipTilt': hipAvg,
      'headForward': headAvg,
      'kneeValgus': valgusAvg,
      'trunkLean': trunkAvg,
      'ROM': romValue,
      'Symmetry': double.parse(avgSym.toStringAsFixed(3)),
      if (_mode == CaptureMode.bicepsCurls) 'Elbow Angle': romValue,
    };

    final qualityTag = _confidencePct >= 80
        ? 'High'
        : (_confidencePct >= 60 ? 'Moderate' : 'Fair');

    final payload = {
      'user_id': uid,
      'task_type': taskLabel,
      'pose_landmarks_json': jsonEncode({'frames': _smoothedKeyframes}),
      'joint_angles_json': jsonEncode(angles),
      'rom': romValue,
      'movement_speed': _elapsedSec > 0 ? double.parse((_reps / (_elapsedSec / 60.0)).toStringAsFixed(1)) : 0.0,
      'symmetry': double.parse(avgSym.toStringAsFixed(3)),
      'stability': double.parse((_postureScore / 100.0).toStringAsFixed(3)),
      'camera_quality': qualityTag,
      'kinematics': _kinematicsBuffer,
    };

    _setStepStatus(1, 'done');
    _setStepStatus(2, 'running');
    final avatarState = ref.read(avatarProvider);
    final weightKg = avatarState.userWeightKg ?? 72.0;

    Map<String, dynamic>? serverRes;
    String? serverId;
    try {
      final api = ref.read(apiClientProvider);
      serverRes = await api.submitVisionSession(payload);
      serverId = serverRes['session_id']?.toString();
      await api.getDeepInsightsFull(uid).catchError((_) => <String, dynamic>{});
      await api.getDashboard(uid).catchError((_) => <String, dynamic>{});
      await api.getAnalyticsSummary(uid).catchError((_) => <String, dynamic>{});
    } catch (_) {
      await ref.read(syncManagerProvider.notifier).enqueue('vision', {'userId': uid, 'data': payload});
    }

    _setStepStatus(2, 'done');
    _setStepStatus(3, 'running');

    await LocalTwinEngine.persistScanToLocalCaches(
      AppDatabase.instance,
      uid,
      payload,
      serverSessionId: serverId,
      serverResponse: serverRes,
      userWeightKg: weightKg,
    );

    final deepSnap = LocalTwinEngine.buildDeepInsightsFromPayload(payload, userWeightKg: weightKg);
    ref.read(avatarProvider.notifier).setLatestScan(
      taskType: taskLabel,
      timestamp: DateTime.now().toIso8601String(),
      angles: {
        'Shoulder Tilt': shoulderAvg,
        'Hip Tilt': hipAvg,
        'Head Forward': headAvg,
        'Knee Valgus': valgusAvg,
        'Trunk Lean': trunkAvg,
        'ROM': romValue,
        'Symmetry': avgSym * 100.0,
      },
      metrics: Map<String, dynamic>.from(deepSnap['metrics'] as Map),
    );
    ref.read(scanRevisionProvider.notifier).state++;
    _setStepStatus(3, 'done');

    await Future.delayed(const Duration(milliseconds: 350));
    if (mounted) {
      context.go('/twin');
    }
  }

  Future<void> _pickAndAnalyzeGalleryImage() async {
    final picked = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 88);
    if (picked == null) return;
    _resetMetrics();
    final file = File(picked.path);
    final bytes = await file.readAsBytes();
    final decoded = await decodeImageFromList(bytes);
    final imgDetector = PoseDetector(
      options: PoseDetectorOptions(mode: PoseDetectionMode.single, model: PoseDetectionModel.accurate),
    );
    final poses = await imgDetector.processImage(InputImage.fromFilePath(file.path));
    await imgDetector.close();

    setState(() {
      _staticImageFile = file;
      _staticPoses = poses;
      _staticImgSize = Size(decoded.width.toDouble(), decoded.height.toDouble());
      _mode = CaptureMode.staticImage;
      _lensDirection = CameraLensDirection.back;
      _rotation = InputImageRotation.rotation0deg;
      _stage = CaptureStage.staticUpload;
    });

    if (poses.isNotEmpty) {
      _imageSize = _staticImgSize;
      _analyzePoseFrame(poses.first);
      if (mounted) setState(() {});
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _cameraController?.dispose();
    _poseDetector?.close();
    _tts.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    switch (_stage) {
      case CaptureStage.hub:
        return _buildHub();
      case CaptureStage.modeSelect:
        return _buildModeSelect();
      case CaptureStage.setup:
        return _buildSetup();
      case CaptureStage.countdown:
        return _buildCountdown();
      case CaptureStage.recording:
        return _buildRecording();
      case CaptureStage.staticUpload:
        return _buildStaticPreview();
      case CaptureStage.processing:
        return _buildProcessing();
    }
  }

  Widget _buildHub() {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const Text('Update Your Digital Twin', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w900)),
        const SizedBox(height: 6),
        const Text(
          'On-device ML Kit 33-landmark pose tracking. Zero video frames leave your device.',
          style: TextStyle(color: AppColors.textMuted, fontSize: 13),
        ),
        const SizedBox(height: 20),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 28,
                  backgroundColor: AppColors.primary,
                  child: Icon(Icons.radar_rounded, color: Colors.white, size: 28),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('3D One-Euro Pose Engine Ready', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                      const SizedBox(height: 4),
                      const Text('Confidence-gated (≥65%) skeletal capture, gait stride analysis, or gallery posture scan.', style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
                      const SizedBox(height: 10),
                      ElevatedButton.icon(
                        onPressed: () => setState(() => _stage = CaptureStage.modeSelect),
                        icon: const Icon(Icons.videocam_rounded, size: 18),
                        label: const Text('Start Live Camera Screen'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          crossAxisSpacing: 10,
          mainAxisSpacing: 10,
          childAspectRatio: 1.25,
          children: [
            _HubActionCard(
              icon: Icons.camera_alt_rounded,
              color: AppColors.cyan,
              title: 'Live Capture',
              desc: 'Sit-to-Stand, Squat, Gait & Posture',
              onTap: () => setState(() => _stage = CaptureStage.modeSelect),
            ),
            _HubActionCard(
              icon: Icons.image_search_rounded,
              color: AppColors.emerald,
              title: 'Gallery Photo',
              desc: 'Static standing alignment scan',
              onTap: _pickAndAnalyzeGalleryImage,
            ),
            _HubActionCard(
              icon: Icons.document_scanner_rounded,
              color: AppColors.purple,
              title: 'Medical Report',
              desc: 'OCR Lab Panel & X-Ray notes',
              onTap: () => context.go('/clinic'),
            ),
            _HubActionCard(
              icon: Icons.replay_rounded,
              color: AppColors.amber,
              title: 'Session Replay',
              desc: 'Playback recorded kinematics',
              onTap: () => context.go('/captures'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildModeSelect() {
    const modes = [
      (CaptureMode.sitToStand, 'Sit-to-Stand Test', 'Dynamic ROM, rep speed & symmetry', Icons.chair_alt_rounded, AppColors.cyan),
      (CaptureMode.standingPosture, 'Standing Posture Scan', '10s static shoulder, hip & head tilt', Icons.accessibility_new_rounded, AppColors.purple),
      (CaptureMode.squatAnalysis, 'Squat Mechanics', 'Depth, knee valgus collapse & TTS cues', Icons.fitness_center_rounded, AppColors.orange),
      (CaptureMode.bicepsCurls, 'Biceps Curls (Upper Limb)', 'Elbow flexion ROM & arm symmetry', Icons.sports_martial_arts_rounded, AppColors.amber),
      (CaptureMode.gaitAnalysis, 'Gait & Balance Walk', '15s cadence, stride & lateral hip drop', Icons.directions_walk_rounded, AppColors.emerald),
    ];

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        TextButton.icon(
          onPressed: () => setState(() => _stage = CaptureStage.hub),
          icon: const Icon(Icons.arrow_back),
          label: const Text('Back to Capture Hub'),
        ),
        const SizedBox(height: 8),
        const Text('Choose Assessment Mode', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900)),
        const SizedBox(height: 16),
        for (final (m, title, desc, icon, color) in modes)
          Card(
            margin: const EdgeInsets.only(bottom: 12),
            child: ListTile(
              contentPadding: const EdgeInsets.all(14),
              leading: CircleAvatar(backgroundColor: color.withValues(alpha: 0.2), child: Icon(icon, color: color)),
              title: Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
              subtitle: Text(desc, style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => setState(() {
                _mode = m;
                _stage = CaptureStage.setup;
              }),
            ),
          ),
      ],
    );
  }

  Widget _buildSetup() {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        TextButton.icon(
          onPressed: () => setState(() => _stage = CaptureStage.modeSelect),
          icon: const Icon(Icons.arrow_back),
          label: const Text('Change Mode'),
        ),
        const SizedBox(height: 12),
        const Text('Camera Setup Guide', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900)),
        const SizedBox(height: 12),
        const Card(
          child: Padding(
            padding: EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('1. Place phone ~2 metres away at chest height.', style: TextStyle(fontWeight: FontWeight.w700)),
                SizedBox(height: 8),
                Text('2. Ensure full head-to-ankle body visibility.', style: TextStyle(fontWeight: FontWeight.w700)),
                SizedBox(height: 8),
                Text('3. Listen for real-time audio form cues.', style: TextStyle(fontWeight: FontWeight.w700)),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        SwitchListTile(
          title: const Text('Audio Form Coaching (TTS)'),
          value: _audioCoaching,
          onChanged: (v) => setState(() => _audioCoaching = v),
        ),
        const SizedBox(height: 20),
        ElevatedButton.icon(
          onPressed: _startCountdown,
          icon: const Icon(Icons.play_arrow_rounded),
          label: const Text("I'm Ready — Start Capture"),
        ),
      ],
    );
  }

  Widget _buildCountdown() {
    return Container(
      color: Colors.black,
      alignment: Alignment.center,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Text('GET INTO POSITION', style: TextStyle(color: Colors.white54, letterSpacing: 2, fontWeight: FontWeight.w800)),
          const SizedBox(height: 20),
          Text('$_countdown', style: const TextStyle(fontSize: 120, fontWeight: FontWeight.w900, color: AppColors.cyan)),
        ],
      ),
    );
  }

  Widget _buildRecording() {
    final ctrl = _cameraController;
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          color: AppColors.surface,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Container(width: 10, height: 10, decoration: const BoxDecoration(color: AppColors.red, shape: BoxShape.circle)),
                  const SizedBox(width: 8),
                  Text(_mode.name.toUpperCase(), style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.red)),
                ],
              ),
              Row(
                children: [
                  IconButton(
                    tooltip: 'Switch Camera',
                    onPressed: _flipCamera,
                    icon: const Icon(Icons.flip_camera_android_rounded, color: AppColors.cyan, size: 20),
                  ),
                  Text('${_elapsedSec}s', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 18, color: AppColors.cyan)),
                ],
              ),
            ],
          ),
        ),
        Expanded(
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (ctrl != null && ctrl.value.isInitialized) CameraPreview(ctrl),
              if (_latestPose != null)
                CustomPaint(
                  painter: _PoseOverlayPainter(
                    poses: [_latestPose!],
                    imageSize: _imageSize,
                    rotation: _rotation,
                    lensDirection: _lensDirection,
                    hasAlert: _activeAlerts.isNotEmpty,
                  ),
                ),
              if (_activeAlerts.isNotEmpty)
                Positioned(
                  top: 12,
                  left: 12,
                  right: 12,
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppColors.red.withValues(alpha: 0.88),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(_activeAlerts.first.message, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700)),
                  ),
                ),
              Positioned(
                bottom: 12,
                left: 12,
                right: 12,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.72),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: (_confidencePct >= 75 ? AppColors.emerald : AppColors.amber).withValues(alpha: 0.6),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        _confidencePct >= 75 ? Icons.verified_rounded : Icons.center_focus_weak_rounded,
                        color: _confidencePct >= 75 ? AppColors.emerald : AppColors.amber,
                        size: 16,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _framingGuidance,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w700),
                        ),
                      ),
                      Text(
                        '$_confidencePct%',
                        style: TextStyle(
                          color: _confidencePct >= 75 ? AppColors.emerald : AppColors.amber,
                          fontWeight: FontWeight.w900,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        Container(
          padding: const EdgeInsets.all(16),
          color: AppColors.surface,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _HudStat(label: 'REPS / STEPS', value: '$_reps'),
              _HudStat(label: 'ROM', value: '${_liveRom.round()}°'),
              _HudStat(label: 'SYMMETRY', value: '$_liveSymmetry%'),
              ElevatedButton(
                onPressed: _stopAndProcess,
                style: ElevatedButton.styleFrom(backgroundColor: AppColors.red),
                child: const Text('Stop'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildStaticPreview() {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const Text('Static Gallery Posture Scan', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
        const SizedBox(height: 12),
        if (_staticImageFile != null)
          AspectRatio(
            aspectRatio: _staticImgSize.width > 0 ? _staticImgSize.width / _staticImgSize.height : 3 / 4,
            child: Stack(
              fit: StackFit.expand,
              children: [
                ClipRRect(borderRadius: BorderRadius.circular(16), child: Image.file(_staticImageFile!, fit: BoxFit.contain)),
                if (_staticPoses.isNotEmpty)
                  CustomPaint(
                    painter: _PoseOverlayPainter(
                      poses: _staticPoses,
                      imageSize: _staticImgSize,
                      rotation: InputImageRotation.rotation0deg,
                      lensDirection: CameraLensDirection.back,
                      hasAlert: _activeAlerts.isNotEmpty,
                    ),
                  ),
              ],
            ),
          ),
        const SizedBox(height: 16),
        Card(
          child: ListTile(
            title: Text('Posture Alignment Score: $_postureScore / 100', style: const TextStyle(fontWeight: FontWeight.w800)),
            subtitle: Text('Symmetry: $_liveSymmetry% · Landmarks detected: ${_staticPoses.isNotEmpty ? 33 : 0}'),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () => setState(() => _stage = CaptureStage.hub),
                child: const Text('Cancel'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: ElevatedButton(
                onPressed: _stopAndProcess,
                child: const Text('Sync to Digital Twin'),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildProcessing() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const CircularProgressIndicator(),
                const SizedBox(height: 16),
                const Text('Processing Biomechanical Session', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                const SizedBox(height: 12),
                for (final (label, status) in _processSteps)
                  ListTile(
                    dense: true,
                    leading: status == 'done'
                        ? const Icon(Icons.check_circle, color: AppColors.emerald, size: 18)
                        : status == 'running'
                            ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.radio_button_unchecked, color: AppColors.textMuted, size: 18),
                    title: Text(label, style: const TextStyle(fontSize: 13)),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _HubActionCard extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String desc;
  final VoidCallback onTap;

  const _HubActionCard({required this.icon, required this.color, required this.title, required this.desc, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Icon(icon, color: color, size: 28),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
                  Text(desc, style: const TextStyle(fontSize: 11, color: AppColors.textMuted)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HudStat extends StatelessWidget {
  final String label;
  final String value;
  const _HudStat({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: const TextStyle(fontSize: 10, color: AppColors.textMuted, fontWeight: FontWeight.w700)),
        Text(value, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: AppColors.cyan)),
      ],
    );
  }
}

class _PoseOverlayPainter extends CustomPainter {
  final List<Pose> poses;
  final Size imageSize;
  final InputImageRotation rotation;
  final CameraLensDirection lensDirection;
  final bool hasAlert;

  _PoseOverlayPainter({
    required this.poses,
    required this.imageSize,
    required this.rotation,
    required this.lensDirection,
    required this.hasAlert,
  });

  static const _connections = [
    (PoseLandmarkType.leftShoulder, PoseLandmarkType.rightShoulder),
    (PoseLandmarkType.leftShoulder, PoseLandmarkType.leftElbow),
    (PoseLandmarkType.leftElbow, PoseLandmarkType.leftWrist),
    (PoseLandmarkType.rightShoulder, PoseLandmarkType.rightElbow),
    (PoseLandmarkType.rightElbow, PoseLandmarkType.rightWrist),
    (PoseLandmarkType.leftShoulder, PoseLandmarkType.leftHip),
    (PoseLandmarkType.rightShoulder, PoseLandmarkType.rightHip),
    (PoseLandmarkType.leftHip, PoseLandmarkType.rightHip),
    (PoseLandmarkType.leftHip, PoseLandmarkType.leftKnee),
    (PoseLandmarkType.leftKnee, PoseLandmarkType.leftAnkle),
    (PoseLandmarkType.rightHip, PoseLandmarkType.rightKnee),
    (PoseLandmarkType.rightKnee, PoseLandmarkType.rightAnkle),
  ];

  Offset _translate(PoseLandmark lm, Size canvasSize) {
    final rotated = rotation == InputImageRotation.rotation90deg || rotation == InputImageRotation.rotation270deg;
    final srcW = rotated ? imageSize.height : imageSize.width;
    final srcH = rotated ? imageSize.width : imageSize.height;
    var x = lm.x * canvasSize.width / (srcW > 0 ? srcW : 1);
    final y = lm.y * canvasSize.height / (srcH > 0 ? srcH : 1);
    if (lensDirection == CameraLensDirection.front) {
      x = canvasSize.width - x;
    }
    return Offset(x, y);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final linePaint = Paint()
      ..color = hasAlert ? AppColors.red : AppColors.cyan
      ..strokeWidth = 3.2
      ..style = PaintingStyle.stroke;

    final dotPaint = Paint()
      ..color = AppColors.purple
      ..style = PaintingStyle.fill;

    for (final pose in poses) {
      for (final (aType, bType) in _connections) {
        final a = pose.landmarks[aType];
        final b = pose.landmarks[bType];
        if (PoseMath.isReliable(a) && PoseMath.isReliable(b)) {
          canvas.drawLine(_translate(a!, size), _translate(b!, size), linePaint);
        }
      }
      for (final lm in pose.landmarks.values) {
        if (lm.likelihood >= kMinLandmarkLikelihood) {
          canvas.drawCircle(_translate(lm, size), 4.0, dotPaint);
        }
      }
    }
  }

  @override
  bool shouldRepaint(_PoseOverlayPainter oldDelegate) => true;
}
