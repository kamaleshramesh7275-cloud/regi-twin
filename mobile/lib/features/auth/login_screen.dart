import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../app/theme.dart';
import 'auth_repository.dart';

class LoginScreen extends ConsumerStatefulWidget {
  final bool initialRegister;

  const LoginScreen({super.key, this.initialRegister = false});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _emailCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  late bool _isRegister;
  bool _submitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _isRegister = widget.initialRegister;
  }

  @override
  void dispose() {
    _emailCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  Future<void> _submitEmail() async {
    final email = _emailCtrl.text.trim();
    final pass = _passCtrl.text;
    if (email.isEmpty || pass.isEmpty) {
      setState(() => _error = 'Enter both email and password.');
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      if (_isRegister) {
        await ref.read(authProvider.notifier).registerWithEmail(email, pass);
        if (mounted) context.go('/onboarding');
      } else {
        await ref.read(authProvider.notifier).loginWithEmail(email, pass);
        if (mounted && ref.read(authProvider).user != null) {
          final needsOnboard = ref.read(authProvider).needsOnboarding;
          context.go(needsOnboard ? '/onboarding' : '/dashboard');
        }
      }
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _submitGoogle() async {
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      await ref.read(authProvider.notifier).loginWithGoogle();
      if (mounted && ref.read(authProvider).user != null) {
        final needsOnboard = ref.read(authProvider).needsOnboarding;
        context.go(needsOnboard ? '/onboarding' : '/dashboard');
      }
    } catch (e) {
      final raw = e.toString();
      if (raw.contains('ApiException: 10') || raw.contains('sign_in_failed')) {
        _error =
            'Google Sign-In configuration error (ApiException 10): add this build\'s SHA-1 fingerprint to Firebase Console under app package "in.regitwin" and re-download google-services.json.';
      } else {
        _error = 'Google sign-in failed: $e';
      }
      if (mounted) setState(() {});
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authProvider);

    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          color: AppColors.emerald,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Icon(Icons.show_chart_rounded, color: Colors.black, size: 24),
                      ),
                      const SizedBox(width: 12),
                      const Text('PhysioTwin', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
                    ],
                  ),
                  const SizedBox(height: 28),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: AppColors.cyan.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(99),
                      border: Border.all(color: AppColors.cyan.withValues(alpha: 0.3)),
                    ),
                    child: const Text(
                      'ELITE BIOMECHANICS · NATIVE MOBILE',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: AppColors.cyan, letterSpacing: 1),
                    ),
                  ),
                  const SizedBox(height: 18),
                  const Text(
                    'The Digital Twin of Your Recovery.',
                    style: TextStyle(fontSize: 32, fontWeight: FontWeight.w900, height: 1.12),
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    'On-device camera motion capture, Android Health Connect sync, 3D joint heatmaps, and AI clinical diagnostics.',
                    style: TextStyle(color: AppColors.textMuted, fontSize: 14, height: 1.5),
                  ),
                  const SizedBox(height: 28),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            _isRegister ? 'Create Your Twin Account' : 'Sign In to PhysioTwin',
                            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            authState.firebaseConfigured
                                ? 'Firebase Auth active'
                                : 'Offline / Demo auth mode ready (configure Firebase keys in build flags for cloud OAuth)',
                            style: const TextStyle(fontSize: 11, color: AppColors.textMuted),
                          ),
                          const SizedBox(height: 16),
                          if (_error != null)
                            Container(
                              margin: const EdgeInsets.only(bottom: 14),
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: AppColors.red.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: AppColors.red.withValues(alpha: 0.4)),
                              ),
                              child: Text(_error!, style: const TextStyle(color: AppColors.red, fontSize: 12)),
                            ),
                          TextField(
                            controller: _emailCtrl,
                            keyboardType: TextInputType.emailAddress,
                            decoration: const InputDecoration(
                              labelText: 'Email',
                              hintText: 'athlete@physiotwin.com',
                              prefixIcon: Icon(Icons.email_outlined),
                            ),
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            controller: _passCtrl,
                            obscureText: true,
                            decoration: const InputDecoration(
                              labelText: 'Password',
                              prefixIcon: Icon(Icons.lock_outline_rounded),
                            ),
                          ),
                          const SizedBox(height: 16),
                          ElevatedButton(
                            onPressed: _submitting ? null : _submitEmail,
                            child: _submitting
                                ? const SizedBox(height: 18, width: 18, child: CircularProgressIndicator(strokeWidth: 2))
                                : Text(_isRegister ? 'Create Account & Onboard' : 'Sign In'),
                          ),
                          const SizedBox(height: 10),
                          OutlinedButton.icon(
                            onPressed: _submitting ? null : _submitGoogle,
                            icon: const Icon(Icons.login_rounded, size: 18),
                            label: const Text('Continue with Google'),
                          ),
                          const SizedBox(height: 10),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              TextButton(
                                onPressed: () => setState(() => _isRegister = !_isRegister),
                                child: Text(_isRegister ? 'Already have an account?' : 'Create new account'),
                              ),
                              TextButton(
                                onPressed: () async {
                                  await ref.read(authProvider.notifier).enterDemoMode();
                                  if (context.mounted) context.go('/dashboard');
                                },
                                child: const Text('Demo Access →'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextButton.icon(
                    onPressed: () => context.go('/settings'),
                    icon: const Icon(Icons.dns_outlined, size: 16),
                    label: const Text('Configure FastAPI Server URL'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
