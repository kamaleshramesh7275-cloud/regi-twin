import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../core/widgets/app_shell.dart';
import '../features/analytics/analytics_screens.dart';
import '../features/auth/auth_repository.dart';
import '../features/auth/login_screen.dart';
import '../features/capture/captures_screen.dart';
import '../features/capture/pose_capture_screen.dart';
import '../features/clinic/clinic_roster_screen.dart';
import '../features/clinic/clinic_screen.dart';
import '../features/community/community_screens.dart';
import '../features/dashboard/dashboard_screen.dart';
import '../features/digital_twin/twin_screen.dart';
import '../features/exercises/exercise_library_screen.dart';
import '../features/medications/medications_screen.dart';
import '../features/nutrition/nutrition_screen.dart';
import '../features/onboarding/onboarding_screen.dart';
import '../features/programs/programs_screen.dart';
import '../features/readiness/readiness_screen.dart';
import '../features/settings/settings_screen.dart';
import '../features/strain/workout_strain_screen.dart';
import '../features/vitals/vitals_screen.dart';
import '../features/workouts/workout_logger_screen.dart';

class _RouterRefreshNotifier extends ChangeNotifier {
  void refresh() => notifyListeners();
}

final routerProvider = Provider<GoRouter>((ref) {
  final refresher = _RouterRefreshNotifier();
  ref.listen<AuthState>(authProvider, (_, _) => refresher.refresh());
  ref.onDispose(refresher.dispose);

  return GoRouter(
    initialLocation: '/dashboard',
    refreshListenable: refresher,
    redirect: (context, state) {
      final auth = ref.read(authProvider);
      if (auth.loading) return null;
      final loc = state.matchedLocation;
      final isPublic = loc == '/login' || loc == '/register' || loc == '/demo' || loc == '/onboarding' || loc == '/settings';
      if (auth.user == null && !isPublic) {
        return '/login';
      }
      if (auth.user != null && (loc == '/login' || loc == '/register')) {
        return auth.needsOnboarding ? '/onboarding' : '/dashboard';
      }
      return null;
    },
    routes: [
      GoRoute(path: '/login', builder: (_, _) => const LoginScreen()),
      GoRoute(path: '/register', builder: (_, _) => const LoginScreen(initialRegister: true)),
      GoRoute(path: '/onboarding', builder: (_, _) => const OnboardingScreen()),
      GoRoute(path: '/demo', builder: (_, _) => const AppShell(currentLocation: '/demo', child: DashboardScreen(demoMode: true))),
      ShellRoute(
        builder: (context, state, child) => AppShell(
          currentLocation: state.matchedLocation,
          child: child,
        ),
        routes: [
          GoRoute(path: '/dashboard', builder: (_, _) => const DashboardScreen()),
          GoRoute(path: '/twin', builder: (_, _) => const TwinScreen()),
          GoRoute(path: '/projection', builder: (_, _) => const TwinScreen()),
          GoRoute(path: '/capture', builder: (_, _) => const PoseCaptureScreen()),
          GoRoute(path: '/captures', builder: (_, _) => const CapturesScreen()),
          GoRoute(path: '/vitals', builder: (_, _) => const VitalsScreen()),
          GoRoute(path: '/nutrition-recovery', builder: (_, _) => const NutritionScreen()),
          GoRoute(path: '/muscular-strain', builder: (_, _) => const WorkoutStrainScreen()),
          GoRoute(path: '/workout-logger', builder: (_, _) => const WorkoutLoggerScreen()),
          GoRoute(path: '/exercises', builder: (_, _) => const ExerciseLibraryScreen()),
          GoRoute(path: '/meds', builder: (_, _) => const MedicationsScreen()),
          GoRoute(path: '/readiness', builder: (_, _) => const MentalReadinessScreen()),
          GoRoute(path: '/analytics', builder: (_, _) => const AnalyticsScreen()),
          GoRoute(path: '/timeline', builder: (_, _) => const TimelineScreen()),
          GoRoute(path: '/history', builder: (_, _) => const TimelineScreen()),
          GoRoute(path: '/insights', builder: (_, _) => const InsightsScreen()),
          GoRoute(path: '/programs', builder: (_, _) => const ProgramsScreen()),
          GoRoute(path: '/clinic', builder: (_, _) => const ClinicScreen()),
          GoRoute(path: '/clinic/roster', builder: (_, _) => const ClinicRosterScreen()),
          GoRoute(path: '/leaderboard', builder: (_, _) => const LeaderboardScreen()),
          GoRoute(path: '/community', builder: (_, _) => const CommunityScreen()),
          GoRoute(path: '/achievements', builder: (_, _) => const AchievementsScreen()),
          GoRoute(path: '/wiki', builder: (_, _) => const WikiScreen()),
          GoRoute(path: '/settings', builder: (_, _) => const SettingsScreen()),
        ],
      ),
    ],
  );
});
