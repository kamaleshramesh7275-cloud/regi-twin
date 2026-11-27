import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../app/theme.dart';
import '../../core/network/dio_client.dart';
import '../auth/auth_repository.dart';

class SimulatorPanelWidget extends ConsumerStatefulWidget {
  final double currentReserve;
  final double currentRecovery;
  final void Function(double reserve, double recovery)? onSimulate;

  const SimulatorPanelWidget({
    super.key,
    required this.currentReserve,
    required this.currentRecovery,
    this.onSimulate,
  });

  @override
  ConsumerState<SimulatorPanelWidget> createState() => _SimulatorPanelWidgetState();
}

class _SimulatorPanelWidgetState extends ConsumerState<SimulatorPanelWidget> {
  String _activity = 'Running';
  String _intensity = 'Moderate';
  int _duration = 30;
  bool _loading = false;
  Map<String, dynamic>? _result;

  Future<void> _simulate() async {
    setState(() => _loading = true);
    final uid = ref.read(authProvider).user?.uid ?? 'test-user';
    Map<String, dynamic> simResult;
    try {
      simResult = await ref.read(apiClientProvider).simulateActivity(
            uid,
            activityType: _activity,
            durationMins: _duration,
            intensity: _intensity,
          );
    } catch (_) {
      final cost = _duration * (_intensity == 'Hard' ? 1.2 : _intensity == 'Light' ? 0.45 : 0.8);
      simResult = {
        'original': {'reserve': widget.currentReserve, 'recovery': widget.currentRecovery},
        'simulated': {
          'reserve': (widget.currentReserve - cost).clamp(0.0, 100.0),
          'recovery': (widget.currentRecovery - cost * 0.5).clamp(0.0, 100.0),
        },
        'cost': cost,
      };
    }

    if (mounted) {
      setState(() {
        _result = simResult;
        _loading = false;
      });
      final sim = simResult['simulated'] as Map?;
      if (sim != null && widget.onSimulate != null) {
        widget.onSimulate!(
          (sim['reserve'] as num).toDouble(),
          (sim['recovery'] as num).toDouble(),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final sim = _result?['simulated'] as Map?;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('What-If Kinetic Simulator', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: DropdownButtonFormField<String>(
                initialValue: _activity,
                decoration: const InputDecoration(labelText: 'Activity', isDense: true),
                items: const ['Running', 'Weightlifting', 'Yoga', 'Cycling']
                    .map((a) => DropdownMenuItem(value: a, child: Text(a, style: const TextStyle(fontSize: 13))))
                    .toList(),
                onChanged: (v) => setState(() => _activity = v ?? 'Running'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: DropdownButtonFormField<String>(
                initialValue: _intensity,
                decoration: const InputDecoration(labelText: 'Intensity', isDense: true),
                items: const ['Light', 'Moderate', 'Hard']
                    .map((i) => DropdownMenuItem(value: i, child: Text(i, style: const TextStyle(fontSize: 13))))
                    .toList(),
                onChanged: (v) => setState(() => _intensity = v ?? 'Moderate'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('Duration', style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
            Text('$_duration mins', style: const TextStyle(fontWeight: FontWeight.w800)),
          ],
        ),
        Slider(
          value: _duration.toDouble(),
          min: 5,
          max: 120,
          divisions: 23,
          onChanged: (v) => setState(() => _duration = v.round()),
        ),
        ElevatedButton.icon(
          onPressed: _loading ? null : _simulate,
          icon: const Icon(Icons.play_arrow_rounded, size: 18),
          label: Text(_loading ? 'Simulating...' : 'Simulate Impact'),
        ),
        if (sim != null) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.cyan.withValues(alpha: 0.4)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                Column(
                  children: [
                    const Text('Projected Reserve', style: TextStyle(fontSize: 11, color: AppColors.textMuted)),
                    Text('${(sim['reserve'] as num).toStringAsFixed(1)}%', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: AppColors.cyan)),
                  ],
                ),
                Column(
                  children: [
                    const Text('Projected Recovery', style: TextStyle(fontSize: 11, color: AppColors.textMuted)),
                    Text('${(sim['recovery'] as num).toStringAsFixed(1)}%', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: AppColors.emerald)),
                  ],
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
