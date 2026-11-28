import 'dart:async';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/network/dio_client.dart';
import '../digital_twin/avatar_provider.dart';

class AppUser {
  final String uid;
  final String email;
  final String displayName;
  final bool isDemo;

  const AppUser({
    required this.uid,
    required this.email,
    required this.displayName,
    this.isDemo = false,
  });
}

class AuthState {
  final AppUser? user;
  final String? googleFitToken;
  final bool loading;
  final bool firebaseConfigured;
  final bool needsOnboarding;

  const AuthState({
    this.user,
    this.googleFitToken,
    this.loading = false,
    this.firebaseConfigured = false,
    this.needsOnboarding = false,
  });

  AuthState copyWith({
    AppUser? user,
    bool clearUser = false,
    String? googleFitToken,
    bool clearToken = false,
    bool? loading,
    bool? firebaseConfigured,
    bool? needsOnboarding,
  }) =>
      AuthState(
        user: clearUser ? null : (user ?? this.user),
        googleFitToken: clearToken ? null : (googleFitToken ?? this.googleFitToken),
        loading: loading ?? this.loading,
        firebaseConfigured: firebaseConfigured ?? this.firebaseConfigured,
        needsOnboarding: needsOnboarding ?? this.needsOnboarding,
      );
}

/// Firebase project configuration matching mobile/android/app/google-services.json
/// (Project ID: physiotwin-1ab6f, Android package: in.regitwin).
class PhysioFirebaseConfig {
  static const String webClientId =
      '158804021487-4rcklicpo1s2femmb9h2qj4s4umr1prq.apps.googleusercontent.com';

  static const FirebaseOptions androidFallbackOptions = FirebaseOptions(
    apiKey: 'AIzaSyBnsGqFAxhYVzSYLKhX9S353vldBXd_AQc',
    appId: '1:158804021487:android:5ef02f793418715dec0b1a',
    messagingSenderId: '158804021487',
    projectId: 'physiotwin-1ab6f',
    storageBucket: 'physiotwin-1ab6f.firebasestorage.app',
  );
}

/// Manages Firebase Auth + Google Sign-In alongside Demo/Offline mode.
class AuthNotifier extends StateNotifier<AuthState> {
  final Ref _ref;
  PhysioApiClient get _api => _ref.read(apiClientProvider);

  static const _keyDemoMode = 'physiotwin_demo_mode';
  static const _keyUserEmail = 'physiotwin_user_email';
  static const _keyUserUid = 'physiotwin_user_uid';
  static const _keyGoogleToken = 'googleFitToken';
  static const _secure = FlutterSecureStorage();

  final GoogleSignIn _googleSignIn = GoogleSignIn(
    serverClientId: PhysioFirebaseConfig.webClientId,
    scopes: const [
      'email',
      'profile',
    ],
  );

  AuthNotifier(this._ref) : super(const AuthState(loading: true)) {
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    bool fbReady = false;
    try {
      if (Firebase.apps.isNotEmpty) {
        fbReady = true;
      } else {
        try {
          await Firebase.initializeApp();
          fbReady = true;
        } catch (_) {
          await Firebase.initializeApp(options: PhysioFirebaseConfig.androidFallbackOptions);
          fbReady = true;
        }
      }
    } catch (e) {
      debugPrint('Firebase initialization warning: $e');
      fbReady = false;
    }

    final prefs = await SharedPreferences.getInstance();
    final isDemoMode = prefs.getBool(_keyDemoMode) ?? false;
    final token = await _secure.read(key: _keyGoogleToken);

    if (fbReady && FirebaseAuth.instance.currentUser != null) {
      final fbUser = FirebaseAuth.instance.currentUser!;
      final appUser = AppUser(
        uid: fbUser.uid,
        email: fbUser.email ?? 'athlete@physiotwin.com',
        displayName: fbUser.displayName ?? (fbUser.email?.split('@').first ?? 'PhysioTwin Athlete'),
      );
      final localOnboarded = prefs.getBool('physiotwin_onboarded_${appUser.uid}') ?? false;
      state = AuthState(
        user: appUser,
        googleFitToken: token,
        loading: false,
        firebaseConfigured: true,
        needsOnboarding: !localOnboarded,
      );
      // Reconcile profile & avatar body metrics asynchronously so launch never blocks on network.
      unawaited(_syncUserToBackend(appUser).then((needsOnboard) {
        if (mounted && state.user?.uid == appUser.uid && state.needsOnboarding != needsOnboard) {
          state = state.copyWith(needsOnboarding: needsOnboard);
        }
      }));
      return;
    }

    if (isDemoMode) {
      final storedEmail = prefs.getString(_keyUserEmail) ?? 'demo@physiotwin.app';
      final storedUid = prefs.getString(_keyUserUid) ?? 'test-user';
      final demoUser = AppUser(
        uid: storedUid,
        email: storedEmail,
        displayName: storedEmail.split('@').first,
        isDemo: true,
      );
      unawaited(_syncUserToBackend(demoUser, createIfMissing: false));
      state = AuthState(
        user: demoUser,
        googleFitToken: token,
        loading: false,
        firebaseConfigured: fbReady,
        needsOnboarding: false,
      );
      return;
    }

    state = AuthState(
      user: null,
      googleFitToken: null,
      loading: false,
      firebaseConfigured: fbReady,
      needsOnboarding: false,
    );
  }

  /// Checks backend profile, updates 3D avatar height/weight/sex, and returns whether onboarding is still required.
  Future<bool> _syncUserToBackend(AppUser user, {bool createIfMissing = true}) async {
    final prefs = await SharedPreferences.getInstance();
    final onboardKey = 'physiotwin_onboarded_${user.uid}';
    try {
      final existing = await _api.getUser(user.uid);
      if (existing != null) {
        _ref.read(avatarProvider.notifier).setBodyMetrics(
              heightCm: (existing['height'] as num?)?.toDouble(),
              weightKg: (existing['weight'] as num?)?.toDouble(),
              sex: existing['sex']?.toString(),
            );
        await prefs.setBool(onboardKey, true);
        return false;
      }
      if (!user.isDemo && !(prefs.getBool(onboardKey) ?? false)) {
        return true;
      }
      if (createIfMissing) {
        await _api.createUser({
          'user_id': user.uid,
          'email': user.email,
          'mode': 'General Human',
          'consent': true,
        });
      }
    } catch (_) {
      // Backend offline — honor local onboarding completion marker.
      if (!user.isDemo && !(prefs.getBool(onboardKey) ?? false)) {
        return true;
      }
    }
    return false;
  }

  Future<void> completeOnboarding(Map<String, dynamic> profilePayload) async {
    final user = state.user;
    final uid = user?.uid ?? 'test-user';
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('physiotwin_onboarded_$uid', true);

    _ref.read(avatarProvider.notifier).setBodyMetrics(
          heightCm: (profilePayload['height'] as num?)?.toDouble(),
          weightKg: (profilePayload['weight'] as num?)?.toDouble(),
          sex: profilePayload['sex']?.toString(),
        );

    try {
      await _api.createUser(profilePayload);
    } catch (_) {
      try {
        await _api.patchUser(uid, profilePayload);
      } catch (_) {}
    }

    state = state.copyWith(needsOnboarding: false);
  }

  Future<void> loginWithEmail(String email, String password) async {
    state = state.copyWith(loading: true);
    try {
      if (!state.firebaseConfigured) {
        throw Exception('Firebase not initialized.');
      }
      final cred = await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: email.trim(),
        password: password,
      );
      final u = cred.user!;
      final appUser = AppUser(
        uid: u.uid,
        email: u.email ?? email.trim(),
        displayName: u.displayName ?? email.trim().split('@').first,
      );
      await _persistUser(appUser.uid, appUser.email, demo: false);
      final needsOnboard = await _syncUserToBackend(appUser);
      state = state.copyWith(user: appUser, loading: false, needsOnboarding: needsOnboard);
    } finally {
      if (state.loading) state = state.copyWith(loading: false);
    }
  }

  Future<void> registerWithEmail(String email, String password) async {
    state = state.copyWith(loading: true);
    try {
      if (!state.firebaseConfigured) {
        throw Exception('Firebase not initialized.');
      }
      final cred = await FirebaseAuth.instance.createUserWithEmailAndPassword(
        email: email.trim(),
        password: password,
      );
      final u = cred.user!;
      final appUser = AppUser(
        uid: u.uid,
        email: u.email ?? email.trim(),
        displayName: u.displayName ?? email.trim().split('@').first,
      );
      await _persistUser(appUser.uid, appUser.email, demo: false);
      state = state.copyWith(user: appUser, loading: false, needsOnboarding: true);
    } finally {
      if (state.loading) state = state.copyWith(loading: false);
    }
  }

  Future<void> loginWithGoogle() async {
    state = state.copyWith(loading: true);
    try {
      if (!state.firebaseConfigured) {
        throw Exception('Firebase not initialized.');
      }

      final account = await _googleSignIn.signIn();
      if (account == null) {
        state = state.copyWith(loading: false);
        return;
      }

      final gAuth = await account.authentication;
      if (gAuth.idToken == null && gAuth.accessToken == null) {
        throw Exception('Google authentication did not return an ID or access token.');
      }

      final cred = GoogleAuthProvider.credential(
        accessToken: gAuth.accessToken,
        idToken: gAuth.idToken,
      );
      final res = await FirebaseAuth.instance.signInWithCredential(cred);
      final u = res.user!;

      if (gAuth.accessToken != null) {
        await _secure.write(key: _keyGoogleToken, value: gAuth.accessToken);
      }

      final appUser = AppUser(
        uid: u.uid,
        email: u.email ?? account.email,
        displayName: u.displayName ?? account.displayName ?? 'Google Athlete',
      );
      await _persistUser(appUser.uid, appUser.email, demo: false);
      final needsOnboard = await _syncUserToBackend(appUser);

      state = state.copyWith(
        user: appUser,
        googleFitToken: gAuth.accessToken,
        loading: false,
        needsOnboarding: needsOnboard,
      );
    } finally {
      if (state.loading) state = state.copyWith(loading: false);
    }
  }

  Future<void> enterDemoMode() async {
    await _persistUser('test-user', 'demo@physiotwin.app', demo: true);
    const demoUser = AppUser(
      uid: 'test-user',
      email: 'demo@physiotwin.app',
      displayName: 'Demo Athlete',
      isDemo: true,
    );
    unawaited(_syncUserToBackend(demoUser, createIfMissing: false));
    state = state.copyWith(user: demoUser, needsOnboarding: false);
  }

  Future<void> logout() async {
    if (state.firebaseConfigured) {
      try {
        await _googleSignIn.signOut();
      } catch (_) {}
      try {
        await FirebaseAuth.instance.signOut();
      } catch (_) {}
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyDemoMode, false);
    await prefs.remove(_keyUserEmail);
    await prefs.remove(_keyUserUid);
    await _secure.delete(key: _keyGoogleToken);
    state = state.copyWith(clearUser: true, clearToken: true, needsOnboarding: false);
  }

  Future<void> _persistUser(String uid, String email, {required bool demo}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyDemoMode, demo);
    await prefs.setString(_keyUserUid, uid);
    await prefs.setString(_keyUserEmail, email);
  }
}

final authProvider = StateNotifierProvider<AuthNotifier, AuthState>(
  (ref) => AuthNotifier(ref),
);
