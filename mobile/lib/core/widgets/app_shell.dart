import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../app/theme.dart';
import '../../features/auth/auth_repository.dart';
import 'offline_banner.dart';

class NavModuleItem {
  final String label;
  final String route;
  final IconData icon;
  final String section;

  const NavModuleItem({
    required this.label,
    required this.route,
    required this.icon,
    required this.section,
  });
}

const List<NavModuleItem> kAllAppModules = [
  NavModuleItem(label: 'Dashboard', route: '/dashboard', icon: Icons.dashboard_rounded, section: 'Core'),
  NavModuleItem(label: '3D Twin', route: '/twin', icon: Icons.accessibility_new_rounded, section: 'Core'),
  NavModuleItem(label: 'Pose Capture', route: '/capture', icon: Icons.camera_alt_rounded, section: 'Core'),
  NavModuleItem(label: 'Past Captures', route: '/captures', icon: Icons.video_library_rounded, section: 'Core'),
  NavModuleItem(label: 'Vitals & Sync', route: '/vitals', icon: Icons.monitor_heart_rounded, section: 'Health & Training'),
  NavModuleItem(label: 'Nutrition', route: '/nutrition-recovery', icon: Icons.restaurant_rounded, section: 'Health & Training'),
  NavModuleItem(label: 'Workout Strain', route: '/muscular-strain', icon: Icons.bolt_rounded, section: 'Health & Training'),
  NavModuleItem(label: 'Workout Logger', route: '/workout-logger', icon: Icons.fitness_center_rounded, section: 'Health & Training'),
  NavModuleItem(label: 'Exercises', route: '/exercises', icon: Icons.sports_gymnastics_rounded, section: 'Health & Training'),
  NavModuleItem(label: 'Medications', route: '/meds', icon: Icons.medication_rounded, section: 'Health & Training'),
  NavModuleItem(label: 'Readiness', route: '/readiness', icon: Icons.psychology_rounded, section: 'Health & Training'),
  NavModuleItem(label: 'Analytics', route: '/analytics', icon: Icons.show_chart_rounded, section: 'Data & Analysis'),
  NavModuleItem(label: 'Timeline', route: '/timeline', icon: Icons.timeline_rounded, section: 'Data & Analysis'),
  NavModuleItem(label: 'AI Insights', route: '/insights', icon: Icons.auto_awesome_rounded, section: 'Data & Analysis'),
  NavModuleItem(label: 'Rehab Programs', route: '/programs', icon: Icons.assignment_turned_in_rounded, section: 'Clinical & Community'),
  NavModuleItem(label: 'Clinic OCR', route: '/clinic', icon: Icons.local_hospital_rounded, section: 'Clinical & Community'),
  NavModuleItem(label: 'Clinic Roster', route: '/clinic/roster', icon: Icons.groups_rounded, section: 'Clinical & Community'),
  NavModuleItem(label: 'Benchmark', route: '/leaderboard', icon: Icons.leaderboard_rounded, section: 'Clinical & Community'),
  NavModuleItem(label: 'Community', route: '/community', icon: Icons.forum_rounded, section: 'Clinical & Community'),
  NavModuleItem(label: 'Trophies', route: '/achievements', icon: Icons.emoji_events_rounded, section: 'Clinical & Community'),
  NavModuleItem(label: 'Wiki', route: '/wiki', icon: Icons.menu_book_rounded, section: 'System'),
  NavModuleItem(label: 'Settings', route: '/settings', icon: Icons.settings_rounded, section: 'System'),
];

/// Adaptive application scaffold providing BottomNavigationBar on phones,
/// NavigationRail on wide tablets, and a full module drawer matching Sidebar.tsx.
class AppShell extends ConsumerStatefulWidget {
  final Widget child;
  final String currentLocation;

  const AppShell({
    super.key,
    required this.child,
    required this.currentLocation,
  });

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  final _scaffoldKey = GlobalKey<ScaffoldState>();

  int _primaryIndex(String loc) {
    if (loc.startsWith('/dashboard')) return 0;
    if (loc.startsWith('/twin') || loc.startsWith('/projection')) return 1;
    if (loc.startsWith('/capture')) return 2;
    if (loc.startsWith('/vitals') || loc.startsWith('/nutrition') || loc.startsWith('/muscular') || loc.startsWith('/workout')) return 3;
    return 4;
  }

  @override
  Widget build(BuildContext context) {
    final isWide = MediaQuery.sizeOf(context).width >= 820;

    return Scaffold(
      key: _scaffoldKey,
      drawer: _ModuleDrawer(currentLocation: widget.currentLocation),
      body: SafeArea(
        child: Row(
          children: [
            if (isWide)
              _TabletSidebar(
                currentLocation: widget.currentLocation,
                onOpenAll: () => _scaffoldKey.currentState?.openDrawer(),
              ),
            Expanded(
              child: Stack(
                children: [
                  widget.child,
                  const Positioned(
                    right: 0,
                    bottom: 8,
                    child: OfflineBanner(),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: isWide
          ? null
          : NavigationBar(
              selectedIndex: _primaryIndex(widget.currentLocation),
              onDestinationSelected: (idx) {
                switch (idx) {
                  case 0:
                    context.go('/dashboard');
                    break;
                  case 1:
                    context.go('/twin');
                    break;
                  case 2:
                    context.go('/capture');
                    break;
                  case 3:
                    context.go('/vitals');
                    break;
                  case 4:
                    _scaffoldKey.currentState?.openDrawer();
                    break;
                }
              },
              destinations: const [
                NavigationDestination(icon: Icon(Icons.dashboard_outlined), selectedIcon: Icon(Icons.dashboard_rounded), label: 'Dashboard'),
                NavigationDestination(icon: Icon(Icons.accessibility_new_outlined), selectedIcon: Icon(Icons.accessibility_new_rounded), label: 'Twin'),
                NavigationDestination(icon: Icon(Icons.camera_alt_outlined), selectedIcon: Icon(Icons.camera_alt_rounded), label: 'Capture'),
                NavigationDestination(icon: Icon(Icons.monitor_heart_outlined), selectedIcon: Icon(Icons.monitor_heart_rounded), label: 'Vitals'),
                NavigationDestination(icon: Icon(Icons.grid_view_rounded), label: 'Modules'),
              ],
            ),
    );
  }
}

class _TabletSidebar extends StatelessWidget {
  final String currentLocation;
  final VoidCallback onOpenAll;

  const _TabletSidebar({required this.currentLocation, required this.onOpenAll});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 220,
      decoration: const BoxDecoration(
        color: AppColors.surface,
        border: Border(right: BorderSide(color: AppColors.border)),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: AppColors.primary,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  alignment: Alignment.center,
                  child: const Text('PT', style: TextStyle(fontWeight: FontWeight.w900, color: Colors.white)),
                ),
                const SizedBox(width: 10),
                const Text('PhysioTwin', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              children: kAllAppModules.map((m) {
                final active = currentLocation == m.route;
                return ListTile(
                  dense: true,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  selected: active,
                  selectedTileColor: AppColors.cyan.withValues(alpha: 0.14),
                  leading: Icon(m.icon, size: 19, color: active ? AppColors.cyan : AppColors.textMuted),
                  title: Text(
                    m.label,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                      color: active ? AppColors.cyan : AppColors.textSecondary,
                    ),
                  ),
                  onTap: () => context.go(m.route),
                );
              }).toList(),
            ),
          ),
        ],
      ),
    );
  }
}

class _ModuleDrawer extends ConsumerWidget {
  final String currentLocation;

  const _ModuleDrawer({required this.currentLocation});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sections = <String, List<NavModuleItem>>{};
    for (final m in kAllAppModules) {
      sections.putIfAbsent(m.section, () => []).add(m);
    }

    return Drawer(
      backgroundColor: AppColors.surface,
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 12),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(colors: [AppColors.cyan, AppColors.primary]),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    alignment: Alignment.center,
                    child: const Text('PT', style: TextStyle(fontWeight: FontWeight.w900, color: Colors.white)),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('PhysioTwin', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
                        Text('Native Flutter Twin', style: TextStyle(fontSize: 11, color: AppColors.textMuted)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                children: [
                  for (final entry in sections.entries) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(10, 12, 10, 4),
                      child: Text(
                        entry.key.toUpperCase(),
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w900,
                          color: AppColors.textMuted,
                          letterSpacing: 1.2,
                        ),
                      ),
                    ),
                    for (final m in entry.value)
                      ListTile(
                        dense: true,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        selected: currentLocation == m.route,
                        selectedTileColor: AppColors.cyan.withValues(alpha: 0.14),
                        leading: Icon(m.icon, size: 20, color: currentLocation == m.route ? AppColors.cyan : AppColors.textMuted),
                        title: Text(
                          m.label,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: currentLocation == m.route ? FontWeight.w700 : FontWeight.w500,
                            color: currentLocation == m.route ? AppColors.cyan : AppColors.textPrimary,
                          ),
                        ),
                        onTap: () {
                          Navigator.of(context).pop();
                          context.go(m.route);
                        },
                      ),
                  ],
                ],
              ),
            ),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.logout_rounded, color: AppColors.red),
              title: const Text('Sign Out', style: TextStyle(color: AppColors.red, fontWeight: FontWeight.w700)),
              onTap: () async {
                Navigator.of(context).pop();
                await ref.read(authProvider.notifier).logout();
                if (context.mounted) context.go('/login');
              },
            ),
          ],
        ),
      ),
    );
  }
}
