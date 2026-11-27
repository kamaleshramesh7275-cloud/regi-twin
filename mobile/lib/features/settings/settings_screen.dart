import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../app/theme.dart';
import '../../core/config/app_config.dart';
import '../../core/network/dio_client.dart';
import '../../core/sync/sync_manager.dart';
import '../auth/auth_repository.dart';
import '../digital_twin/avatar_provider.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  final _urlCtrl = TextEditingController();
  final _heightCtrl = TextEditingController();
  final _weightCtrl = TextEditingController();
  String _sex = 'Male';
  bool _savingProfile = false;
  bool _weeklyReport = true;
  bool _injuryAlerts = true;
  bool _milestones = false;
  bool _autoRestTimer = true;
  bool _haptics = true;
  bool? _serverHealthy;
  bool _checkingHealth = false;

  @override
  void initState() {
    super.initState();
    _urlCtrl.text = ref.read(apiBaseUrlProvider);
    final av = ref.read(avatarProvider);
    _heightCtrl.text = (av.userHeightCm ?? 175).round().toString();
    _weightCtrl.text = (av.userWeightKg ?? 72).round().toString();
    _sex = av.userSex ?? 'Male';
    _loadPrefs();
  }

  Future<void> _loadPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    final uid = ref.read(authProvider).user?.uid ?? 'test-user';
    final profile = await ref.read(apiClientProvider).getUser(uid);
    if (!mounted) return;
    setState(() {
      _weeklyReport = prefs.getBool('setting_notif_weekly') ?? true;
      _injuryAlerts = prefs.getBool('setting_notif_injury') ?? true;
      _milestones = prefs.getBool('setting_notif_milestones') ?? false;
      _autoRestTimer = prefs.getBool('setting_auto_rest') ?? true;
      _haptics = prefs.getBool('setting_haptics') ?? true;
      if (profile != null) {
        if (profile['height'] != null) _heightCtrl.text = '${(profile['height'] as num).round()}';
        if (profile['weight'] != null) _weightCtrl.text = '${(profile['weight'] as num).round()}';
        if (profile['sex'] != null) _sex = profile['sex'].toString();
      }
    });
  }

  Future<void> _saveAvatarBodyMetrics() async {
    final h = double.tryParse(_heightCtrl.text.trim()) ?? 175.0;
    final w = double.tryParse(_weightCtrl.text.trim()) ?? 72.0;
    setState(() => _savingProfile = true);
    ref.read(avatarProvider.notifier).setBodyMetrics(heightCm: h, weightKg: w, sex: _sex);
    final uid = ref.read(authProvider).user?.uid ?? 'test-user';
    try {
      await ref.read(apiClientProvider).patchUser(uid, {
        'height': h,
        'weight': w,
        'sex': _sex,
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Digital Twin anthropometry saved & calibrated.')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Updated locally; backend will sync when reachable.')),
        );
      }
    } finally {
      if (mounted) setState(() => _savingProfile = false);
    }
  }

  Future<void> _saveToggle(String key, bool val) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(key, val);
  }

  Future<void> _testConnection() async {
    setState(() => _checkingHealth = true);
    await ref.read(apiBaseUrlProvider.notifier).setUrl(_urlCtrl.text);
    final ok = await ref.read(apiClientProvider).checkHealth();
    if (mounted) {
      setState(() {
        _serverHealthy = ok;
        _checkingHealth = false;
      });
    }
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    _heightCtrl.dispose();
    _weightCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(authProvider).user;

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const Text('Settings & Preferences', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w900)),
        const SizedBox(height: 4),
        const Text('Manage your FastAPI server host, native engines, and notification preferences.', style: TextStyle(color: AppColors.textMuted)),
        const SizedBox(height: 20),
        Card(
          child: ListTile(
            leading: const CircleAvatar(backgroundColor: AppColors.primary, child: Icon(Icons.person, color: Colors.white)),
            title: Text(
              user?.email ?? 'athlete@physiotwin.app',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            subtitle: const Text('Native Flutter Plan · Unlimited On-Device Access', style: TextStyle(color: AppColors.emerald, fontSize: 12)),
            trailing: TextButton.icon(
              onPressed: () async {
                await ref.read(authProvider.notifier).logout();
                if (context.mounted) context.go('/login');
              },
              icon: const Icon(Icons.logout_rounded, color: AppColors.red, size: 18),
              label: const Text('Sign Out', style: TextStyle(color: AppColors.red)),
            ),
          ),
        ),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('FastAPI Backend Host', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                const SizedBox(height: 6),
                const Text(
                  'Use http://10.0.2.2:8000 for Android emulator or your machine LAN IP / HTTPS tunnel for a physical device.',
                  style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _urlCtrl,
                  decoration: const InputDecoration(labelText: 'API Base URL', hintText: 'http://192.168.1.50:8000'),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    ElevatedButton.icon(
                      onPressed: _checkingHealth ? null : _testConnection,
                      icon: _checkingHealth
                          ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.wifi_find_rounded, size: 18),
                      label: const Text('Save & Test /api/health'),
                    ),
                    if (_serverHealthy != null)
                      Chip(
                        backgroundColor: (_serverHealthy! ? AppColors.emerald : AppColors.red).withValues(alpha: 0.16),
                        label: Text(
                          _serverHealthy! ? 'Connected' : 'Unreachable',
                          style: TextStyle(color: _serverHealthy! ? AppColors.emerald : AppColors.red, fontWeight: FontWeight.w700),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Card(
          child: Column(
            children: [
              SwitchListTile(
                title: const Text('Weekly AI Capability Letter'),
                value: _weeklyReport,
                onChanged: (v) {
                  setState(() => _weeklyReport = v);
                  _saveToggle('setting_notif_weekly', v);
                },
              ),
              SwitchListTile(
                title: const Text('Clinical & Asymmetry Alerts'),
                value: _injuryAlerts,
                onChanged: (v) {
                  setState(() => _injuryAlerts = v);
                  _saveToggle('setting_notif_injury', v);
                },
              ),
              SwitchListTile(
                title: const Text('Milestone Trophies'),
                value: _milestones,
                onChanged: (v) {
                  setState(() => _milestones = v);
                  _saveToggle('setting_notif_milestones', v);
                },
              ),
              const Divider(height: 1),
              SwitchListTile(
                title: const Text('Auto Rest Timer After Sets'),
                value: _autoRestTimer,
                onChanged: (v) {
                  setState(() => _autoRestTimer = v);
                  _saveToggle('setting_auto_rest', v);
                },
              ),
              SwitchListTile(
                title: const Text('Haptic Feedback'),
                value: _haptics,
                onChanged: (v) {
                  setState(() => _haptics = v);
                  _saveToggle('setting_haptics', v);
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('3D Twin Body Proportions & Triage', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _heightCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: 'Height (cm)'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _weightCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: 'Weight (kg)'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        initialValue: const ['Male', 'Female', 'Other'].contains(_sex) ? _sex : 'Male',
                        decoration: const InputDecoration(labelText: 'Sex'),
                        items: const [
                          DropdownMenuItem(value: 'Male', child: Text('Male')),
                          DropdownMenuItem(value: 'Female', child: Text('Female')),
                          DropdownMenuItem(value: 'Other', child: Text('Other')),
                        ],
                        onChanged: (v) => setState(() => _sex = v ?? 'Male'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    ElevatedButton.icon(
                      onPressed: _savingProfile ? null : _saveAvatarBodyMetrics,
                      icon: const Icon(Icons.accessibility_new_rounded, size: 18),
                      label: Text(_savingProfile ? 'Saving...' : 'Update 3D Twin Metrics'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => context.go('/onboarding'),
                      icon: const Icon(Icons.assignment_ind_rounded, size: 18),
                      label: const Text('Recalibrate Twin & TSK Triage'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Consumer(
          builder: (context, ref, _) {
            final sync = ref.watch(syncManagerProvider);
            return Card(
              child: ListTile(
                leading: Icon(
                  sync.isOnline ? Icons.cloud_done_rounded : Icons.wifi_off_rounded,
                  color: sync.isOnline ? AppColors.emerald : AppColors.amber,
                ),
                title: Text('Offline Sync Queue · ${sync.pendingCount} pending', style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(
                  sync.isSyncing ? 'Flushing queued mutations...' : (sync.isOnline ? 'Connected to server' : 'Queued locally until online'),
                  style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                ),
                trailing: ElevatedButton(
                  onPressed: sync.isSyncing ? null : () => ref.read(syncManagerProvider.notifier).flushQueue(),
                  child: const Text('Sync Now'),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}
