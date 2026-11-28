import 'package:flutter_riverpod/flutter_riverpod.dart';

const List<String> kAllZoneIds = [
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

class AvatarState {
  final double? userHeightCm;
  final double? userWeightKg;
  final String? userSex;
  final String? highlightMode;
  final String? lastTaskType;
  final String? lastScanTimestamp;
  final Map<String, double> lastScanAngles;
  final Map<String, dynamic> lastScanMetrics;

  const AvatarState({
    this.userHeightCm = 178,
    this.userWeightKg = 75,
    this.userSex = 'Male',
    this.highlightMode,
    this.lastTaskType,
    this.lastScanTimestamp,
    this.lastScanAngles = const {},
    this.lastScanMetrics = const {},
  });

  AvatarState copyWith({
    double? userHeightCm,
    double? userWeightKg,
    String? userSex,
    String? highlightMode,
    String? lastTaskType,
    String? lastScanTimestamp,
    Map<String, double>? lastScanAngles,
    Map<String, dynamic>? lastScanMetrics,
  }) =>
      AvatarState(
        userHeightCm: userHeightCm ?? this.userHeightCm,
        userWeightKg: userWeightKg ?? this.userWeightKg,
        userSex: userSex ?? this.userSex,
        highlightMode: highlightMode ?? this.highlightMode,
        lastTaskType: lastTaskType ?? this.lastTaskType,
        lastScanTimestamp: lastScanTimestamp ?? this.lastScanTimestamp,
        lastScanAngles: lastScanAngles ?? this.lastScanAngles,
        lastScanMetrics: lastScanMetrics ?? this.lastScanMetrics,
      );
}

class AvatarNotifier extends StateNotifier<AvatarState> {
  AvatarNotifier() : super(const AvatarState());

  void setBodyMetrics({double? heightCm, double? weightKg, String? sex}) {
    state = state.copyWith(userHeightCm: heightCm, userWeightKg: weightKg, userSex: sex);
  }

  void setHighlightMode(String? mode) {
    state = state.copyWith(highlightMode: mode);
  }

  void setLatestScan({
    required String taskType,
    required String timestamp,
    required Map<String, double> angles,
    required Map<String, dynamic> metrics,
  }) {
    state = state.copyWith(
      lastTaskType: taskType,
      lastScanTimestamp: timestamp,
      lastScanAngles: angles,
      lastScanMetrics: metrics,
    );
  }
}

final avatarProvider = StateNotifierProvider<AvatarNotifier, AvatarState>((ref) => AvatarNotifier());

/// Incremented after every completed scan or data wipe so Dashboard, Twin, Analytics,
/// Captures, and Insights automatically refresh without showing stale cached state.
final scanRevisionProvider = StateProvider<int>((ref) => 0);
