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

  const AvatarState({
    this.userHeightCm = 178,
    this.userWeightKg = 75,
    this.userSex = 'Male',
    this.highlightMode,
  });

  AvatarState copyWith({
    double? userHeightCm,
    double? userWeightKg,
    String? userSex,
    String? highlightMode,
  }) =>
      AvatarState(
        userHeightCm: userHeightCm ?? this.userHeightCm,
        userWeightKg: userWeightKg ?? this.userWeightKg,
        userSex: userSex ?? this.userSex,
        highlightMode: highlightMode ?? this.highlightMode,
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
}

final avatarProvider = StateNotifierProvider<AvatarNotifier, AvatarState>((ref) => AvatarNotifier());
