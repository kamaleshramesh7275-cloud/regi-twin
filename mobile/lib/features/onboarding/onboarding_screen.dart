import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../app/theme.dart';
import '../../core/network/dio_client.dart';
import '../auth/auth_repository.dart';

class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  int _step = 1;
  final _ageCtrl = TextEditingController(text: '28');
  final _heightCtrl = TextEditingController(text: '175');
  final _weightCtrl = TextEditingController(text: '72');
  String _sex = 'Male';
  final Set<String> _goals = {'Athletic Performance'};
  String _twinMode = 'General Human';
  bool _consented = false;
  bool _submitting = false;

  final Map<int, int> _triageAnswers = {1: 2, 2: 2, 3: 2, 4: 2};

  static const _goalsList = [
    'General Tracking',
    'Athletic Performance',
    'Rehab & Recovery',
    'Healthy Aging',
  ];

  static const _modes = [
    ('General Human', 'Everyday health & movement awareness', Icons.person_rounded),
    ('Athlete', 'Performance optimization & peak tracking', Icons.directions_run_rounded),
    ('Elder', 'Fall prevention & mobility preservation', Icons.spa_rounded),
    ('Caregiver/Professional', 'Multi-patient monitoring & reporting', Icons.medical_services_rounded),
  ];

  static const _triageQuestions = [
    (1, 'I am afraid that I might injure myself if I exercise.'),
    (2, 'My pain would be worse if I did physical activity.'),
    (3, "It's not really safe for a person with my condition to be physically active."),
    (4, 'My body is telling me I have something seriously wrong.'),
  ];

  @override
  void initState() {
    super.initState();
    _prefillExistingProfile();
  }

  Future<void> _prefillExistingProfile() async {
    final uid = ref.read(authProvider).user?.uid ?? 'test-user';
    final profile = await ref.read(apiClientProvider).getUser(uid);
    if (!mounted || profile == null) return;
    setState(() {
      if (profile['age'] != null) _ageCtrl.text = '${profile['age']}';
      if (profile['height'] != null) _heightCtrl.text = '${(profile['height'] as num).round()}';
      if (profile['weight'] != null) _weightCtrl.text = '${(profile['weight'] as num).round()}';
      if (profile['sex'] != null) _sex = profile['sex'].toString();
      if (profile['mode'] != null) _twinMode = profile['mode'].toString();
      if (profile['goals'] != null && profile['goals'].toString().isNotEmpty) {
        _goals
          ..clear()
          ..addAll(profile['goals'].toString().split(',').map((e) => e.trim()).where((e) => e.isNotEmpty));
      }
      _consented = profile['consent'] == true || _consented;
    });
  }

  @override
  void dispose() {
    _ageCtrl.dispose();
    _heightCtrl.dispose();
    _weightCtrl.dispose();
    super.dispose();
  }

  Future<void> _finish() async {
    setState(() => _submitting = true);
    final user = ref.read(authProvider).user;
    final uid = user?.uid ?? 'test-user';
    final email = user?.email ?? 'athlete@physiotwin.app';
    final api = ref.read(apiClientProvider);

    final profilePayload = {
      'user_id': uid,
      'email': email,
      'age': int.tryParse(_ageCtrl.text) ?? 28,
      'sex': _sex,
      'height': double.tryParse(_heightCtrl.text) ?? 175.0,
      'weight': double.tryParse(_weightCtrl.text) ?? 72.0,
      'mode': _twinMode,
      'goals': _goals.join(','),
      'consent': _consented,
    };

    await ref.read(authProvider.notifier).completeOnboarding(profilePayload);

    try {
      final rawTotal = _triageAnswers.values.fold<int>(0, (a, b) => a + b);
      final scaledScore = (rawTotal * 2.75).round().clamp(11, 44);
      await api.submitTriage(uid, scaledScore, jsonEncode(_triageAnswers.map((k, v) => MapEntry('$k', v))));
    } catch (_) {}

    if (mounted) {
      setState(() => _submitting = false);
      context.go('/dashboard');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('Initialize Twin · Step $_step of 6')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LinearProgressIndicator(
                  value: _step / 6,
                  backgroundColor: AppColors.card,
                  color: AppColors.cyan,
                  borderRadius: BorderRadius.circular(8),
                  minHeight: 7,
                ),
                const SizedBox(height: 24),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: _buildStepBody(),
                  ),
                ),
                const SizedBox(height: 20),
                Row(
                  children: [
                    if (_step > 1)
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => setState(() => _step--),
                          child: const Text('Back'),
                        ),
                      ),
                    if (_step > 1) const SizedBox(width: 12),
                    Expanded(
                      child: ElevatedButton(
                        onPressed: (_step == 5 && !_consented) || _submitting
                            ? null
                            : () {
                                if (_step < 6) {
                                  setState(() => _step++);
                                } else {
                                  _finish();
                                }
                              },
                        child: _submitting
                            ? const SizedBox(height: 18, width: 18, child: CircularProgressIndicator(strokeWidth: 2))
                            : Text(_step == 6 ? 'Boot Digital Twin' : 'Continue'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStepBody() {
    switch (_step) {
      case 1:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Your Physical Baseline', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(child: TextField(controller: _ageCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Age'))),
                const SizedBox(width: 12),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: _sex,
                    decoration: const InputDecoration(labelText: 'Sex'),
                    items: const ['Male', 'Female', 'Other'].map((s) => DropdownMenuItem(value: s, child: Text(s))).toList(),
                    onChanged: (v) => setState(() => _sex = v ?? 'Male'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(child: TextField(controller: _heightCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Height (cm)'))),
                const SizedBox(width: 12),
                Expanded(child: TextField(controller: _weightCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Weight (kg)'))),
              ],
            ),
          ],
        );
      case 2:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Primary Goals', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: _goalsList.map((g) {
                final selected = _goals.contains(g);
                return FilterChip(
                  label: Text(g),
                  selected: selected,
                  selectedColor: AppColors.cyan.withValues(alpha: 0.25),
                  onSelected: (v) => setState(() => v ? _goals.add(g) : _goals.remove(g)),
                );
              }).toList(),
            ),
          ],
        );
      case 3:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Select Twin Operating Mode', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            const SizedBox(height: 12),
            RadioGroup<String>(
              groupValue: _twinMode,
              onChanged: (v) => setState(() => _twinMode = v ?? _twinMode),
              child: Column(
                children: [
                  for (final (mode, desc, icon) in _modes)
                    RadioListTile<String>(
                      value: mode,
                      secondary: Icon(icon, color: AppColors.cyan),
                      title: Text(mode, style: const TextStyle(fontWeight: FontWeight.w700)),
                      subtitle: Text(desc, style: const TextStyle(fontSize: 12)),
                    ),
                ],
              ),
            ),
          ],
        );
      case 4:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('TSK Kinesiophobia Triage', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            const Text('1 = Strongly Disagree, 4 = Strongly Agree', style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
            const SizedBox(height: 14),
            for (final (qId, text) in _triageQuestions) ...[
              Text(text, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              SegmentedButton<int>(
                segments: const [
                  ButtonSegment(value: 1, label: Text('1')),
                  ButtonSegment(value: 2, label: Text('2')),
                  ButtonSegment(value: 3, label: Text('3')),
                  ButtonSegment(value: 4, label: Text('4')),
                ],
                selected: {_triageAnswers[qId] ?? 2},
                onSelectionChanged: (s) => setState(() => _triageAnswers[qId] = s.first),
              ),
              const SizedBox(height: 12),
            ],
          ],
        );
      case 5:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Privacy & Biomechanical Consent', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            const SizedBox(height: 10),
            const Text(
              'All live camera vision runs locally on your device using ML Kit. Raw video frames never leave your phone—only computed joint angles and capability scores are synced.',
              style: TextStyle(color: AppColors.textSecondary, height: 1.5),
            ),
            const SizedBox(height: 14),
            CheckboxListTile(
              value: _consented,
              onChanged: (v) => setState(() => _consented = v ?? false),
              title: const Text('I consent to biomechanical modeling & local telemetry storage'),
            ),
          ],
        );
      default:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.rocket_launch_rounded, color: AppColors.emerald, size: 42),
            const SizedBox(height: 12),
            const Text('Ready to Boot Your Digital Twin', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
            const SizedBox(height: 8),
            Text(
              'Mode: $_twinMode\nGoals: ${_goals.join(', ')}\nHeight: ${_heightCtrl.text} cm · Weight: ${_weightCtrl.text} kg',
              style: const TextStyle(color: AppColors.textSecondary, height: 1.6),
            ),
          ],
        );
    }
  }
}
