import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Environment and user-overridable configuration for the FastAPI backend.
class AppConfig {
  static const String defaultApiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://10.0.2.2:8000',
  );

  static const String _prefApiBaseKey = 'physiotwin_api_base_url';

  static Future<String> loadApiBaseUrl() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_prefApiBaseKey);
    if (saved != null && saved.trim().isNotEmpty) {
      return _normalize(saved);
    }
    return _normalize(defaultApiBaseUrl);
  }

  static Future<void> saveApiBaseUrl(String url) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefApiBaseKey, _normalize(url));
  }

  static String _normalize(String raw) {
    final trimmed = raw.trim();
    return trimmed.endsWith('/') ? trimmed.substring(0, trimmed.length - 1) : trimmed;
  }
}

final initialApiBaseUrlProvider = Provider<String>((ref) => AppConfig.defaultApiBaseUrl);

class ApiBaseUrlNotifier extends StateNotifier<String> {
  ApiBaseUrlNotifier([String? initialUrl]) : super(initialUrl ?? AppConfig.defaultApiBaseUrl) {
    _init();
  }

  Future<void> _init() async {
    final loaded = await AppConfig.loadApiBaseUrl();
    if (mounted && loaded != state) {
      state = loaded;
    }
  }

  Future<void> setUrl(String url) async {
    final clean = url.trim().endsWith('/') ? url.trim().substring(0, url.trim().length - 1) : url.trim();
    if (clean.isEmpty) return;
    await AppConfig.saveApiBaseUrl(clean);
    state = clean;
  }

  Future<void> resetDefault() async {
    await AppConfig.saveApiBaseUrl(AppConfig.defaultApiBaseUrl);
    state = AppConfig.defaultApiBaseUrl;
  }
}

final apiBaseUrlProvider = StateNotifierProvider<ApiBaseUrlNotifier, String>(
  (ref) => ApiBaseUrlNotifier(ref.watch(initialApiBaseUrlProvider)),
);
